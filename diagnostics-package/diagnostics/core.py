"""Bounded external finite-worker collector. Python 3.10+, standard library.
Resident-server adapter must share the same protocol and budget policy.
"""
import collections, datetime as dt, hashlib, json, os, re, shutil, subprocess, threading, time, uuid, signal, math
from pathlib import Path
from .storage import Budget, StorageError, HeadTail, RootLock, MiB
from .errors import CATALOG, native_hint, exit_description, signature
from .telemetry import host_sample
from .report import write_incident_text
PREFIX='BONSAI_DIAG_V1 '
SEVERITIES={'DEBUG','INFO','WARNING','ERROR','FATAL'}
ID=re.compile(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,95}$')
META_LIMIT=256*1024
STAGES={'startup','model_load','model_loading','context_init','graph_build','prefill','decode','generation','validation','shutdown','cleanup','cache_reset','request','warmup','idle'}
CRITICAL={'STAGE','EFFECTIVE_CONFIG','ATTEMPT_END','EXECUTION_SUMMARY','REQUEST_START','REQUEST_END','TERMINATION','RECOVERY'}
FAIL_CODES={c for c,x in CATALOG.items() if x['category']!='warning'}
NO_RETRY={c for c,x in CATALOG.items() if not x['retry_candidate']}|{'OUTPUT_LIMIT','START_FAILED','PROC_EXIT_NONZERO','UNKNOWN_FAILURE'}
class EvidenceError(RuntimeError):pass

def utc():return dt.datetime.now(dt.timezone.utc).isoformat(timespec='milliseconds')
def canonical(obj):return json.dumps(obj,sort_keys=True,separators=(',',':'),ensure_ascii=False,allow_nan=False).encode('utf-8')
def digest(obj):return hashlib.sha256(canonical(obj)).hexdigest()
def atomic_json(path,obj,limit=META_LIMIT):
    path=Path(path); data=canonical(obj)+b'\n'
    if len(data)>limit:raise EvidenceError(f'Metadata exceeds {limit} bytes: {path.name}')
    tmp=path.with_name(path.name+'.'+uuid.uuid4().hex+'.tmp')
    try:
        with tmp.open('xb') as f:f.write(data);f.flush();os.fsync(f.fileno())
        os.replace(tmp,path)
    finally:tmp.unlink(missing_ok=True)
def checked_id(x):
    if not isinstance(x,str) or not ID.fullmatch(x):raise ValueError(f'Invalid identifier: {x!r}')
    # Windows device basenames are not safe file/directory names.
    if re.fullmatch(r'CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]',x,re.I):raise ValueError('reserved Windows identifier')
    return x

def strict_json(s):
    def pairs(xs):
        d={}
        for k,v in xs:
            if k in d:raise ValueError('duplicate JSON key')
            d[k]=v
        return d
    return json.loads(s,object_pairs_hook=pairs,parse_constant=lambda x:(_ for _ in ()).throw(ValueError('non-finite JSON constant')))

def differences(expected,observed,limit=32):
    out=[]
    def walk(a,b,p):
        if len(out)>=limit:return
        if isinstance(a,dict) and isinstance(b,dict):
            for k in sorted(a.keys()|b.keys()):
                if len(out)>=limit:break
                if k not in a:out.append({'field':p+'/'+k,'kind':'unexpected','observed':b[k]})
                elif k not in b:out.append({'field':p+'/'+k,'kind':'missing','expected':a[k]})
                else:walk(a[k],b[k],p+'/'+k)
        elif type(a)!=type(b) or a!=b:out.append({'field':p or '/','kind':'different','expected':a,'observed':b})
    walk(expected,observed,'');return out

def compact(value,limit=4096):
    raw=canonical(value)
    if len(raw)<=limit:return value
    return {'omitted':True,'original_bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest(),'preview':raw[:min(1000,limit//2)].decode('utf-8','replace')}

class Recorder:
    def __init__(self,path,ids,window_s=60,max_events=4000,max_event_bytes=16*1024,max_log_bytes=MiB,critical_bytes=512*1024,ring_bytes=256*1024):
        self.path=Path(path);self.ids=dict(ids);self.seq=0;self.lock=threading.RLock();self.start=time.monotonic()
        self.ring=collections.deque();self.ring_size=0;self.max_events=max_events;self.window_s=window_s;self.ring_bytes=ring_bytes
        self.max_event_bytes=max_event_bytes;self.max_log_bytes=max_log_bytes;self.critical_bytes=critical_bytes;self.bytes=0;self.critical_used=0;self.dropped=0;self.ring_evicted=0;self.warning_count=0;self.error_count=0;self.first_error=None;self.last_error=None;self.last_progress=self.start;self.stage='startup';self.stage_start=self.start;self.progress={};self.last_progress_data={};self.broken=None;self.last_hint=None;self.observed_config=None;self.config_observed=False;self.critical_exhausted=False;self.unsafe_error_codes=set();self.first_hint=None;self.last_checkpoint=0
        self.file=(self.path/'events.jsonl').open('xb',buffering=0)
        try:self.critical=(self.path/'critical.jsonl').open('xb',buffering=0)
        except BaseException:self.file.close();raise
    def emit(self,component,code,severity='INFO',**data):
        with self.lock:
            if self.broken:raise EvidenceError(str(self.broken))
            if severity not in SEVERITIES:raise ValueError('invalid severity')
            now=time.monotonic();self.seq+=1
            row={'schema_version':1,**self.ids,'sequence':self.seq,'event_id':uuid.uuid4().hex,'timestamp_utc':utc(),'elapsed_ms':round((now-self.start)*1000),'component':component,'code':code,'severity':severity,'data':data}
            line=canonical(row)+b'\n'
            if len(line)>self.max_event_bytes:
                # Critical oversized record is a protocol failure, not silently clipped.
                if severity in ('ERROR','FATAL') or code in CRITICAL:
                    if severity in ('ERROR','FATAL') and self.first_error is None:
                        self.first_error={**row,'data':compact(data,4096)}
                    self.critical_exhausted=True;raise EvidenceError('Mandatory event exceeds event size limit')
                self.dropped+=1;return None
            mandatory=severity in ('ERROR','FATAL') or code in CRITICAL
            if severity in ('ERROR','FATAL'):
                self.error_count+=1;self.last_error=row
                if self.first_error is None:self.first_error=row
                if code in NO_RETRY or code not in CATALOG:self.unsafe_error_codes.add(code)
                if severity=='FATAL' and code not in CATALOG:self.unsafe_error_codes.add('UNKNOWN_FAILURE')
            try:
                if mandatory:
                    if self.critical_used+len(line)>self.critical_bytes:
                        self.critical_exhausted=True;raise EvidenceError('Mandatory event journal quota exceeded')
                    self.critical.write(line);self.critical_used+=len(line);os.fsync(self.critical.fileno())
                elif self.bytes+len(line)<=self.max_log_bytes:
                    self.file.write(line);self.bytes+=len(line)
                else:self.dropped+=1
            except (OSError,EvidenceError) as e:self.broken=e;raise EvidenceError(str(e)) from e
            self.ring.append((now,row,len(line)));self.ring_size+=len(line)
            while self.ring and (now-self.ring[0][0]>self.window_s or len(self.ring)>self.max_events or self.ring_size>self.ring_bytes):
                self.ring_size-=self.ring.popleft()[2];self.ring_evicted+=1
            if severity=='WARNING':self.warning_count+=1
            if code=='STAGE' and isinstance(data.get('stage'),str) and data['stage']!=self.stage:
                self.stage=data['stage'];self.stage_start=now;self.last_progress=now
            if code=='PROGRESS':
                # A heartbeat, duplicate or regressing counter is not progress.
                stage=data.get('stage'); counter=data.get('completed_units',data.get('tokens',data.get('token_index')))
                if stage==self.stage and type(counter) is int and counter>=0 and counter>self.progress.get(stage,-1):
                    self.progress[stage]=counter;self.last_progress=now;self.last_progress_data=data
            if code=='EFFECTIVE_CONFIG':self.observed_config=data.get('configuration');self.config_observed=True
            return row
    def native(self,line):
        if not line.startswith(PREFIX):
            hint=native_hint(line)
            if hint:
                if self.first_hint is None:self.first_hint=hint
                # Preserve dangerous device errors even if a generic CUDA message follows.
                if not self.last_hint or self.last_hint['code'] not in ('GPU_DEVICE_LOST','GPU_DRIVER_RESET','GPU_ILLEGAL_ACCESS'):self.last_hint=hint
            return False
        try:
            if len(line.encode('utf-8'))>self.max_event_bytes:raise ValueError('oversize native event')
            event=strict_json(line[len(PREFIX):]);
            if not isinstance(event,dict) or type(event.get('schema_version')) is not int or event['schema_version']!=1:raise ValueError('bad schema')
            code=event['code'];severity=event['severity'];component=event['component'];data=event.get('data',{})
            if not all(isinstance(s,str) and ID.fullmatch(s) for s in (code,component)) or not isinstance(severity,str) or severity not in SEVERITIES or not isinstance(data,dict):raise ValueError('bad fields')
            if code in FAIL_CODES and severity not in ('ERROR','FATAL'):raise ValueError('failure code with non-error severity')
            if code=='EFFECTIVE_CONFIG' and not isinstance(data.get('configuration'),dict):raise ValueError('invalid effective configuration')
            if code in ('STAGE','PROGRESS') and (not isinstance(data.get('stage'),str) or data['stage'] not in STAGES):raise ValueError('unknown/missing stage')
            if code=='PROGRESS':
                count=data.get('completed_units',data.get('tokens',data.get('token_index')))
                if type(count) is not int or count<0:raise ValueError('invalid progress counter')
            # Nested data is not allowed to overwrite envelope fields or Python kwargs.
            if any(k in data for k in ('component','code','severity')):raise ValueError('reserved native data key')
            self.emit(component,code,severity,**data)
        except (ValueError,TypeError,KeyError,RecursionError) as e:self.emit('collector','DIAG_PROTOCOL_ERROR','ERROR',message=str(e)[:1000],excerpt=line[:512])
        return True
    def snapshot(self):
        with self.lock:
            now=time.monotonic()
            return [r for t,r,_ in self.ring if now-t<=self.window_s]
    def checkpoint(self):
        # Independent collector crash: last periodic bounded recorder is on disk.
        if self.last_checkpoint==self.seq:return
        self.last_checkpoint=self.seq
        atomic_json(self.path/'flight-checkpoint.json',{'events':self.snapshot(),'last_stage':self.stage,'last_progress':compact(self.last_progress_data),'optional_events_omitted':self.dropped},limit=512*1024)
    def close(self):
        with self.lock:self.file.close();self.critical.close()


def gpu_sample():
    exe=shutil.which('nvidia-smi')
    if not exe:return {'available':False,'reason':'nvidia-smi not found'}
    fields='index,memory.total,memory.used,memory.free,utilization.gpu,temperature.gpu,clocks.sm,power.draw,driver_version'
    try:
        p=subprocess.run([exe,'--query-gpu='+fields,'--format=csv,noheader,nounits'],capture_output=True,text=True,timeout=4,check=True)
        gpus=[]
        for row in p.stdout.splitlines():
            values=[v.strip() for v in row.split(',')]
            if len(values)!=len(fields.split(',')):continue
            g=dict(zip(fields.split(','),values))
            for k in list(g):
                if k=='driver_version':continue
                try:g[k]=float(g[k]);g[k]=g[k] if math.isfinite(g[k]) else None
                except ValueError:g[k]=None
            gpus.append(g)
        return {'available':bool(gpus),'gpus':gpus,'scope':'device-wide','units':{'memory':'MiB','utilization.gpu':'percent','temperature.gpu':'C','clocks.sm':'MHz','power.draw':'W'}}
    except (OSError,subprocess.SubprocessError) as e:return {'available':False,'reason':str(e)[:512]}

def stop_owned(p):
    # Windows production adapter MUST provide a Job Object supervisor, including
    # descendants assigned before they run. This standalone worker owns only p.
    if os.name!='nt':
        try:os.killpg(p.pid,signal.SIGTERM)
        except ProcessLookupError:pass
    elif p.poll() is None:p.terminate()
    try:p.wait(timeout=3)
    except subprocess.TimeoutExpired:
        if os.name!='nt':
            try:os.killpg(p.pid,signal.SIGKILL)
            except ProcessLookupError:pass
        else:p.kill()
        p.wait(timeout=3)
    # A descendant may ignore SIGTERM after the direct child has exited.
    if os.name!='nt':
        try:os.killpg(p.pid,signal.SIGKILL)
        except ProcessLookupError:pass


def run_attempt(root,**kwargs):
    # All managed attempt writers cooperate through the root lock. Host scheduler
    # must also serialize manifest/index/export writes and account for other files.
    with RootLock(root):return _run_attempt(root,**kwargs)


def _run_attempt(root,*,run_id,config_id,test_id,attempt,argv,requested_config,effective_config=None,kind='benchmark',level=1,timeout_s=300,stall_s=None,stage_timeouts=None,window_s=60,max_raw_bytes=256*1024,max_stdout_bytes=MiB,max_event_log_bytes=256*1024,max_critical_bytes=512*1024,monitor=False,sample_s=1,env=None,validator=None,min_free_bytes=1024*MiB,root_limit_bytes=1024*MiB,run_limit_bytes=256*MiB,provenance=None,vram_reserve_mib=350):
    if kind not in ('benchmark','diagnostic') or type(attempt) is not int or attempt<1 or type(level) is not int or not 0<=level<=4:raise ValueError('invalid attempt')
    if not isinstance(argv,list) or not argv or not all(isinstance(a,str) for a in argv):raise ValueError('argv must be string list')
    for x in [timeout_s,sample_s,window_s]+([] if stall_s is None else [stall_s])+list((stage_timeouts or {}).values()):
        if type(x) not in (int,float) or not math.isfinite(x) or x<=0:raise ValueError('invalid time limit')
    if any(type(x) is not int or x<2 for x in (max_raw_bytes,max_stdout_bytes,max_event_log_bytes,max_critical_bytes)):raise ValueError('invalid stream limit')
    ids={'run_id':checked_id(run_id),'configuration_id':checked_id(config_id),'test_id':checked_id(test_id),'attempt':attempt,'attempt_kind':kind}
    root=Path(root);run=root/run_id;path=run/'tests'/config_id/test_id/f'attempt-{attempt:03d}'
    manifest={**ids,'schema_version':1,'started_utc':utc(),'argv':argv,'requested_config':requested_config,'config_hash':digest(requested_config),'level':level,'timeout_s':timeout_s,'stall_s':stall_s,'stage_timeouts':stage_timeouts or {},'provenance':provenance or {}}
    if len(canonical(manifest))+1>META_LIMIT:raise ValueError('manifest exceeds metadata limit')
    # Conservative headroom includes temp copies, incident, raw tails, result, state,
    # collector journals and bounded telemetry embedded in events. No worker-created files.
    allowance=2*(max_raw_bytes+max_stdout_bytes+max_event_log_bytes+max_critical_bytes)+4*MiB
    budget=Budget(root,run,root_limit=root_limit_bytes,run_limit=run_limit_bytes,reserve=min_free_bytes,attempt_allowance=allowance)
    budget.check(admission=True) # raises StorageError BEFORE creating an attempt or launching worker
    path.mkdir(parents=True,exist_ok=False)
    atomic_json(path/'manifest.json',manifest);atomic_json(path/'state.json',{'status':'RUNNING','started_utc':utc()})
    rec=Recorder(path,ids,window_s=window_s,max_log_bytes=max_event_log_bytes,critical_bytes=max_critical_bytes)
    stop=threading.Event();fault=threading.Event();errors=collections.deque(maxlen=16);threads=[];p=None;rc=None;streams={};last_telemetry=None;resource_extrema={};storage_status=None;cleanup_failed=False;started=False
    def faulted(message):errors.append(str(message)[:1024]);fault.set()
    def emit(*a,**kw):
        try:return rec.emit(*a,**kw)
        except Exception as e:faulted(e);return None
    def native_line(raw):
        try:line=raw.decode('utf-8' if raw.startswith(PREFIX.encode()) else 'utf-8','strict' if raw.startswith(PREFIX.encode()) else 'replace').rstrip('\r')
        except UnicodeDecodeError:
            emit('collector','DIAG_PROTOCOL_ERROR','ERROR',message='invalid UTF-8 native event');return
        rec.native(line)
    def drain(pipe,name):
        pending=b'';skip=False;limit=max_stdout_bytes if name=='stdout' else max_raw_bytes;capture=None
        try:
            capture=HeadTail(path/(name+'.log'),limit);streams[name]=capture
            while True:
                chunk=os.read(pipe.fileno(),8192)
                if not chunk:break
                capture.write(chunk)
                if name!='stderr':continue
                for i,part in enumerate(chunk.split(b'\n')):
                    if i:
                        if not skip:native_line(pending)
                        pending=b'';skip=False
                    if not skip:
                        pending+=part
                        if len(pending)>rec.max_event_bytes:
                            if pending.startswith(PREFIX.encode()):emit('collector','DIAG_PROTOCOL_ERROR','ERROR',message='oversize native line')
                            pending=b'';skip=True
            if pending and not skip and name=='stderr':native_line(pending)
        except Exception as e:faulted(e)
        finally:
            try:
                if capture:capture.close()
            except Exception as e:faulted(e)
            pipe.close()
    def telemetry():
        nonlocal last_telemetry
        warned=False;vram_warned=False
        while not stop.is_set():
            try:
                row=gpu_sample();row['host']=host_sample(p.pid);last_telemetry=row
                values={k:v for k,v in row['host'].items() if v is not None};
                for g in row.get('gpus',[]):
                    for k,v in g.items():
                        if k!='index' and isinstance(v,(int,float)):values[f"gpu_{g['index']}_{k}"]=v
                for k,v in values.items():
                    x=resource_extrema.setdefault(k,{'min':v,'max':v});x['min']=min(x['min'],v);x['max']=max(x['max'],v)
                free=[g['memory.free'] for g in row.get('gpus',[]) if g.get('memory.free') is not None]
                low=bool(free and min(free)<vram_reserve_mib)
                if low and not vram_warned:emit('monitor','VRAM_RESERVE_LOW','WARNING',observed_mib=min(free),warning_threshold_mib=vram_reserve_mib)
                vram_warned=low
                emit('monitor','TELEMETRY',**row)
                if not row.get('available') and not warned:emit('monitor','TELEMETRY_UNAVAILABLE','WARNING',reason=row.get('reason','no valid sensors'));warned=True
                if row.get('available'):warned=False
            except Exception as e:emit('monitor','TELEMETRY_UNAVAILABLE','WARNING',reason=str(e)[:512])
            stop.wait(sample_s)
    try:
        childenv=os.environ.copy();childenv.update(env or {});childenv['BONSAI_DIAG_LEVEL']=str(level)
        rec.emit('runner','STAGE',stage='startup')
        p=subprocess.Popen(argv,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=childenv,shell=False,start_new_session=os.name!='nt');started=True
        for name in ('stdout','stderr'):
            t=threading.Thread(target=drain,args=(getattr(p,name),name),daemon=True);t.start();threads.append(t)
        if monitor:
            t=threading.Thread(target=telemetry,daemon=True);t.start();threads.append(t)
        next_check=0;next_scan=0
        while p.poll() is None:
            if fault.is_set() or rec.first_error:break
            now=time.monotonic()
            if now-rec.start>timeout_s:
                emit('runner','ATTEMPT_TIMEOUT','ERROR',stage=rec.stage,expected_seconds=timeout_s,observed_seconds=round(now-rec.start,3));break
            stage_limit=(stage_timeouts or {}).get(rec.stage)
            if stage_limit is not None and now-rec.stage_start>stage_limit:
                emit('runner','ATTEMPT_TIMEOUT','ERROR',stage=rec.stage,expected_seconds=stage_limit,observed_seconds=round(now-rec.stage_start,3),scope='stage');break
            if stall_s is not None and rec.stage in ('prefill','decode','generation') and now-rec.last_progress>stall_s:
                emit('runner','GEN_STALLED','ERROR',stage=rec.stage,expected_seconds=stall_s,observed_seconds=round(now-rec.last_progress,3),last_progress=compact(rec.last_progress_data));break
            if now>=next_check:
                next_check=now+1
                try:
                    if now>=next_scan:
                        storage_status=budget.check();next_scan=now+10
                    elif shutil.disk_usage(root).free<min_free_bytes:raise StorageError('disk reserve crossed','DISK_SPACE_LOW')
                    rec.checkpoint()
                except StorageError as e:emit('collector',e.code,'ERROR',message=str(e));break
            time.sleep(.025)
    except KeyboardInterrupt:emit('runner','INTERRUPTED','ERROR')
    except OSError as e:emit('runner','START_FAILED' if not started else 'UNKNOWN_FAILURE','ERROR',message=str(e),errno=e.errno,winerror=getattr(e,'winerror',None))
    except Exception as e:faulted(e)
    finally:
        if p is not None:
            try:stop_owned(p);rc=p.returncode
            except Exception as e:cleanup_failed=True;faulted(e)
        stop.set()
        for t in threads:t.join(timeout=6)
        if any(t.is_alive() for t in threads):cleanup_failed=True;faulted('Collector thread did not terminate')
    execution_elapsed_ms=round((time.monotonic()-rec.start)*1000)
    try:
        stream_stats={k:v.stats() for k,v in streams.items()}
        try:storage_status=budget.check()
        except StorageError as e:emit('collector',e.code,'ERROR',message=str(e))
        except OSError as e:faulted(e)
        if not rec.first_error and not fault.is_set() and rc!=0:
            # Classification from raw upstream logs is suspected, never confirmed.
            hint=rec.last_hint
            emit('runner',hint['code'] if hint else ('PROC_CRASH' if rc is None or rc<0 or (os.name=='nt' and (rc&0xffffffff)>=0xc0000000) else 'PROC_EXIT_NONZERO'),'ERROR',exit_status=exit_description(rc,os.name=='nt'),native_hint=hint,stage=rec.stage)
        if rec.last_hint and rec.last_hint['code'] in ('GPU_DEVICE_LOST','GPU_DRIVER_RESET','GPU_ILLEGAL_ACCESS') and (rc!=0 or rec.first_error):
            rec.unsafe_error_codes.add(rec.last_hint['code'])
        if stream_stats.get('stdout',{}).get('omitted_bytes',0):emit('collector','OUTPUT_LIMIT','ERROR',message='Response stdout truncated; cannot validate complete answer',stream='stdout',**stream_stats['stdout'])
        # Preserve observed settings even after runtime failure. No echo treated as observed in production.
        observed=None
        try:
            observed=rec.observed_config if rec.config_observed else (effective_config(path) if callable(effective_config) else effective_config)
            if observed is not None:
                atomic_json(path/'effective-config.json',observed)
                if digest(observed)!=manifest['config_hash']:
                    emit('runner','CFG_MISMATCH','ERROR',expected_hash=manifest['config_hash'],observed_hash=digest(observed),differences=compact(differences(requested_config,observed),8192))
        except Exception as e:emit('collector','DIAG_PROTOCOL_ERROR','ERROR',message=str(e)[:1000],operation='read_effective_config')
        validated=False
        if not fault.is_set() and not rec.first_error and validator is not None:
            try:
                assertions=validator(path)
                if not isinstance(assertions,list) or any(not isinstance(a,dict) for a in assertions):raise ValueError('validator must return list of dictionaries')
                if assertions:
                    assertion_code=assertions[0].get('code','TEST_ASSERT_FAILED')
                    if assertion_code not in FAIL_CODES:assertion_code='TEST_ASSERT_FAILED'
                    emit('test',assertion_code,'ERROR',assertion=compact(assertions[0]),total_failed=len(assertions),additional=compact(assertions[1:5]))
                validated=not assertions
            except Exception as e:emit('test','TEST_VALIDATOR_FAILED','ERROR',message=str(e)[:1000],exception_type=type(e).__name__)
        if cleanup_failed:code='PROCESS_CLEANUP_FAILED'
        elif rec.critical_exhausted:code='DIAG_CRITICAL_LIMIT'
        elif fault.is_set() or rec.broken:code='LOG_WRITE_FAILED'
        elif rec.first_error:code=rec.first_error['code']
        else:code=None
        status=('INTERRUPTED' if code=='INTERRUPTED' else 'UNSUPPORTED' if code in ('TEST_UNSUPPORTED','CFG_UNSUPPORTED') else 'FAILED') if code else 'PASS' if validated and observed is not None and rc==0 else 'UNVERIFIED'
        complete=not fault.is_set() and not rec.broken and not stream_stats.get('stdout',{}).get('omitted_bytes',0)
        emit('runner','ATTEMPT_END',status=status,exit_code=rc)
        if fault.is_set():status='FAILED';code='PROCESS_CLEANUP_FAILED' if cleanup_failed else 'DIAG_CRITICAL_LIMIT' if rec.critical_exhausted else 'LOG_WRITE_FAILED';complete=False
        stats={'streams':stream_stats,'optional_events_omitted':rec.dropped,'ring_evicted':rec.ring_evicted,'warning_count':rec.warning_count,'error_count':rec.error_count,'critical_bytes':rec.critical_used,'optional_event_bytes':rec.bytes}
        sig=signature(rec.first_error,code) if code else None
        result={**ids,'status':status,'code':code,'exit_code':rc,'elapsed_ms':execution_elapsed_ms,'timing_scope':'supervised process including startup/cleanup; not inference throughput','config_hash':manifest['config_hash'],'diagnostics_level':level,'evidence_complete':complete,'warning_count':rec.warning_count,'stop_campaign':bool(code=='INTERRUPTED' or cleanup_failed or fault.is_set() or rec.broken or code in ('DISK_BUDGET_EXCEEDED','DISK_SPACE_LOW','GPU_DEVICE_LOST','GPU_DRIVER_RESET','GPU_ILLEGAL_ACCESS','DIAG_PROTOCOL_ERROR','DIAG_CRITICAL_LIMIT') or (rec.first_error and rec.first_error['severity']=='FATAL' and rec.first_error['code'] not in CATALOG) or rec.unsafe_error_codes.intersection({'DISK_BUDGET_EXCEEDED','DISK_SPACE_LOW','GPU_DEVICE_LOST','GPU_DRIVER_RESET','GPU_ILLEGAL_ACCESS','UNKNOWN_FAILURE','LOG_WRITE_FAILED','PROCESS_CLEANUP_FAILED','DIAG_PROTOCOL_ERROR'})),'retry_blockers':sorted(rec.unsafe_error_codes),'trace_truncated':bool(rec.dropped or any(s['omitted_bytes'] for s in stream_stats.values())),'signature':sig,'finished_utc':utc()}
        if status in ('FAILED','INTERRUPTED','UNSUPPORTED'):
            entry=CATALOG.get(code,CATALOG['UNKNOWN_FAILURE']);snap=rec.snapshot();
            incident={**ids,'schema_version':1,'code':code,'category':entry['category'],'recommended_action':entry['action'],'signature':sig,'first_observed_error':rec.first_error,'last_observed_error':rec.last_error,'cause_status':'unconfirmed','errors':list(errors),'exit_status':exit_description(rc,os.name=='nt'),'last_stage':rec.stage,'last_progress':compact(rec.last_progress_data),'last_telemetry':compact(last_telemetry),'resource_extrema':resource_extrema,'native_first_hint':rec.first_hint,'native_last_hint':rec.last_hint,'retry_blockers':sorted(rec.unsafe_error_codes),'storage':storage_status,'capture':stats,'requested_config_hash':manifest['config_hash'],'effective_config_hash':digest(observed) if observed is not None else None,'evidence_complete':complete,'evidence_files':['manifest.json','critical.jsonl','events.jsonl','stdout.log','stderr.log'],'flight_recorder':snap}
            # Keep full first/last mandatory events; trim oldest optional incident context only.
            while len(canonical(incident))+128>META_LIMIT and snap:snap.pop(0)
            incident['flight_recorder_omitted']=len(rec.snapshot())-len(snap)
            atomic_json(path/'incident.json',incident);write_incident_text(path/'incident.txt',incident,manifest)
        atomic_json(path/'capture.json',stats);atomic_json(path/'resources.json',{'last_sample':last_telemetry,'extrema':resource_extrema});atomic_json(path/'result.json',result);atomic_json(path/'state.json',{'status':status,'finished_utc':utc()})
        (path/'flight-checkpoint.json').unlink(missing_ok=True)
        return result
    except (OSError,EvidenceError) as e:raise EvidenceError('Cannot persist final result; stop campaign') from e
    finally:rec.close()


def retry_allowed(result,*,health_ok,remaining):
    return result['status']=='FAILED' and result['code'] in CATALOG and result['code'] not in NO_RETRY and result['evidence_complete'] and not result.get('retry_blockers') and not result.get('stop_campaign') and health_ok is True and remaining>0

def review(root,run_id):
    base=Path(root)/checked_id(run_id)/'tests';results=[]
    for path in sorted(base.glob('*/*/attempt-*')):
        try:
            r=strict_json((path/'result.json').read_text(encoding='utf-8'))
            if not isinstance(r,dict) or r.get('status') not in ('PASS','FAILED','UNVERIFIED','UNSUPPORTED','INTERRUPTED'):raise ValueError('invalid result')
        except (OSError,ValueError,TypeError):
            r={'configuration_id':path.parent.parent.name,'test_id':path.parent.name,'attempt':path.name,'status':'INTERRUPTED_OR_INCOMPLETE','code':'UNKNOWN_FAILURE','attempt_kind':'unknown','evidence_complete':False}
        r['relative_path']=path.relative_to(base.parent).as_posix();results.append(r)
    return {'schema_version':1,'run_id':run_id,'results':results,'benchmark_counts':dict(collections.Counter(r['status'] for r in results if r.get('attempt_kind')=='benchmark')),'diagnostic_counts':dict(collections.Counter(r['status'] for r in results if r.get('attempt_kind')=='diagnostic')),'incomplete_count':sum(r['status']=='INTERRUPTED_OR_INCOMPLETE' for r in results)}
