import json, os, sys, tempfile, time, unittest, zipfile
from pathlib import Path
from unittest.mock import patch
from diagnostics.core import run_attempt,review,Recorder,retry_allowed,strict_json,checked_id,atomic_json,EvidenceError
from diagnostics.storage import HeadTail,RootLock,Budget,StorageError,tree_bytes,MiB
from diagnostics.campaign import diagnostic_followup,checkpoint_review
from diagnostics.errors import CATALOG,exit_description,signature
from diagnostics.export import export_attempt
from diagnostics.validation import check_execution
PREFIX='BONSAI_DIAG_V1 '
def ev(code,severity='INFO',**data):return PREFIX+json.dumps({'schema_version':1,'component':'mock','code':code,'severity':severity,'data':data})
def send(line):return f'print({line!r},file=sys.stderr,flush=True)\n'
class Hardening(unittest.TestCase):
    def setUp(self):self.tmp=tempfile.TemporaryDirectory();self.root=Path(self.tmp.name)
    def tearDown(self):self.tmp.cleanup()
    def run_code(self,code,**kw):
        args=dict(run_id='R1',config_id='C1',test_id='T1',attempt=1,argv=[sys.executable,'-c','import sys,time,os\n'+code],requested_config={'passes':2},effective_config={'passes':2},validator=lambda p:[],timeout_s=2,min_free_bytes=0);args.update(kw);return run_attempt(self.root,**args)
    def get(self,name):return next(self.root.rglob(name))
    def incident(self):return json.loads(self.get('incident.json').read_text())
    def test_stderr_flood_keeps_error(self):
        r=self.run_code("sys.stderr.write('x'*2000000+'\\n');sys.stderr.flush()\n"+send(ev('NUM_NON_FINITE','ERROR',logical_layer=31,loop_pass=2)),max_raw_bytes=2048)
        self.assertEqual(r['code'],'NUM_NON_FINITE');self.assertTrue(r['evidence_complete']);self.assertTrue(r['trace_truncated']);self.assertLessEqual(self.get('stderr.log').stat().st_size+self.get('stderr.log.tail').stat().st_size,2048)
        self.assertEqual(self.incident()['first_observed_error']['data']['logical_layer'],31)
    def test_stderr_flood_success(self):
        r=self.run_code("sys.stderr.write('x'*2000000);print('answer')",max_raw_bytes=2048)
        self.assertEqual(r['status'],'PASS');self.assertTrue(r['trace_truncated']);self.assertTrue(r['evidence_complete'])
    def test_stdout_truncation_not_validated(self):
        r=self.run_code("print('x'*50000)",max_stdout_bytes=128,validator=lambda p:self.fail('truncated output must not be validated'))
        self.assertEqual(r['code'],'OUTPUT_LIMIT');self.assertFalse(r['evidence_complete']);self.assertFalse(r['stop_campaign'])
    def test_optional_event_flood(self):
        r=self.run_code(f"for i in range(2500): print({ev('TRACE','DEBUG',layer=31)!r},file=sys.stderr)\n"+send(ev('CACHE_INCONSISTENT','ERROR',operation='rollback',logical_layer=35)),max_event_log_bytes=2048,max_raw_bytes=2048)
        self.assertEqual(r['code'],'CACHE_INCONSISTENT');self.assertTrue(r['evidence_complete']);self.assertLessEqual(self.get('events.jsonl').stat().st_size,2048);self.assertGreater(self.incident()['capture']['optional_events_omitted'],0)
        self.assertIn('rollback',self.get('incident.txt').read_text())
    def test_critical_quota(self):
        r=self.run_code(f"for i in range(100):print({ev('EXECUTION_SUMMARY',feature='loop')!r},file=sys.stderr)\n",max_critical_bytes=1500)
        self.assertEqual(r['code'],'DIAG_CRITICAL_LIMIT');self.assertTrue(r['stop_campaign']);self.assertFalse(r['evidence_complete']);self.assertLessEqual(self.get('critical.jsonl').stat().st_size,1500)
    def test_stage_repeated_progress_not_alive(self):
        r=self.run_code(send(ev('STAGE',stage='decode'))+f"for i in range(100):\n print({ev('PROGRESS',stage='decode',tokens=1)!r},file=sys.stderr,flush=True);time.sleep(.03)\n",stall_s=.2)
        self.assertEqual(r['code'],'GEN_STALLED')
    def test_real_progress(self):
        r=self.run_code(send(ev('STAGE',stage='decode'))+"for i in range(7):\n print('BONSAI_DIAG_V1 '+__import__('json').dumps({'schema_version':1,'component':'mock','code':'PROGRESS','severity':'INFO','data':{'stage':'decode','tokens':i}}),file=sys.stderr,flush=True);time.sleep(.07)\n",stall_s=.3)
        self.assertEqual(r['status'],'PASS')
    def test_stage_deadline(self):
        r=self.run_code(send(ev('STAGE',stage='model_load'))+'time.sleep(4)',stage_timeouts={'model_load':.15})
        self.assertEqual(r['code'],'ATTEMPT_TIMEOUT');self.assertEqual(self.incident()['first_observed_error']['data']['scope'],'stage')
    def test_native_oom_hint(self):
        r=self.run_code(send('CUDA error: out of memory')+'sys.exit(1)')
        self.assertEqual(r['code'],'MEM_VRAM_OOM');self.assertEqual(self.incident()['native_last_hint']['confidence'],'suspected_from_native_text')
    def test_generic_alloc_not_gpu(self):
        r=self.run_code(send('std::bad_alloc')+'sys.exit(1)');self.assertEqual(r['code'],'MEM_RAM_OOM')
    def test_secondary_device_loss_blocks_retry(self):
        r=self.run_code(send(ev('NUM_NON_FINITE','ERROR',logical_layer=31))+send(ev('GPU_DEVICE_LOST','FATAL')))
        self.assertEqual(r['code'],'NUM_NON_FINITE');self.assertTrue(r['stop_campaign']);self.assertFalse(retry_allowed(r,health_ok=True,remaining=1))
    def test_invalid_utf8_native(self):
        r=self.run_code("sys.stderr.buffer.write(b'BONSAI_DIAG_V1 \\xff\\n');sys.stderr.flush()")
        self.assertEqual(r['code'],'DIAG_PROTOCOL_ERROR')
    def test_duplicate_keys(self):
        self.assertRaises(ValueError,strict_json,'{"a":1,"a":2}')
        r=self.run_code(send(PREFIX+'{"schema_version":1,"schema_version":1,"code":"STAGE"}'));self.assertEqual(r['code'],'DIAG_PROTOCOL_ERROR')
    def test_failure_severity_mismatch(self):
        r=self.run_code(send(ev('NUM_NON_FINITE','INFO')));self.assertEqual(r['code'],'DIAG_PROTOCOL_ERROR')
    def test_unknown_fatal_no_retry(self):
        r=self.run_code(send(ev('FUTURE_UNKNOWN','FATAL')));self.assertEqual(r['code'],'FUTURE_UNKNOWN');self.assertFalse(retry_allowed(r,health_ok=True,remaining=1))
    def test_effective_config_observed_after_crash(self):
        r=self.run_code(send(ev('EFFECTIVE_CONFIG',configuration={'passes':1}))+send(ev('NUM_NON_FINITE','ERROR',logical_layer=31)))
        self.assertEqual(r['code'],'NUM_NON_FINITE');self.assertEqual(json.loads(self.get('effective-config.json').read_text()),{'passes':1});self.assertFalse(retry_allowed(r,health_ok=True,remaining=1));self.assertIn('CFG_MISMATCH',self.get('critical.jsonl').read_text())
    def test_diff_field_values(self):
        r=self.run_code("print('answer')",effective_config={'passes':3});self.assertEqual(r['code'],'CFG_MISMATCH');self.assertEqual(self.incident()['first_observed_error']['data']['differences'][0]['field'],'/passes')
    def test_validator_failure_separate(self):
        def broken(p):raise RuntimeError('invalid fixture')
        r=self.run_code("print('answer')",validator=broken);self.assertEqual(r['code'],'TEST_VALIDATOR_FAILED')
    def test_unsupported(self):
        r=self.run_code(send(ev('CFG_UNSUPPORTED','ERROR')));self.assertEqual(r['status'],'UNSUPPORTED')
    def test_root_admission_no_worker(self):
        with self.assertRaises(StorageError):self.run_code("open('should-not-start','w').close()",root_limit_bytes=128)
        self.assertFalse(list(self.root.rglob('attempt-*')))
    def test_campaign_admission(self):
        with self.assertRaises(StorageError):self.run_code("print('no')",run_limit_bytes=128)
    def test_root_lock(self):
        with RootLock(self.root):
            with self.assertRaises(StorageError):
                with RootLock(self.root):pass
    def test_head_tail_exact_fit(self):
        h=HeadTail(self.root/'raw',8);h.write(b'123');h.write(b'45678');h.close();self.assertEqual((self.root/'raw').read_bytes(),b'12345678');self.assertEqual(h.stats()['omitted_bytes'],0);self.assertFalse((self.root/'raw.tail').exists())
    def test_head_tail_overflow(self):
        h=HeadTail(self.root/'raw',8);h.write(b'0123456789');h.write(b'ABC');h.close();self.assertEqual((self.root/'raw').read_bytes(),b'0123');self.assertEqual((self.root/'raw.tail').read_bytes(),b'9ABC');self.assertEqual(h.stats()['omitted_bytes'],5)
    def test_ring_bounded_and_checkpoint(self):
        r=Recorder(self.root,{},ring_bytes=2048,max_log_bytes=1024)
        try:
            for i in range(100):r.emit('mock','TRACE',i=i,data='x'*100)
            r.checkpoint();self.assertLessEqual(r.ring_size,2048);self.assertLessEqual(r.bytes,1024);self.assertGreater(r.ring_evicted,0);self.assertTrue((self.root/'flight-checkpoint.json').exists())
        finally:r.close()
    def test_disk_scan_link(self):
        try:(self.root/'bad').symlink_to(self.root/'missing')
        except OSError:self.skipTest('symlink not available')
        with self.assertRaises(StorageError):tree_bytes(self.root)
    def test_windows_reserved_ids(self):
        for s in ('CON','Lpt2','nul'):
            with self.assertRaises(ValueError):checked_id(s)
    def test_windows_status(self):self.assertEqual(exit_description(-1073741819,True)['ntstatus_hex'],'0xC0000005')
    def test_no_same_code_false_repro(self):
        a={'status':'FAILED','code':'NUM_NON_FINITE','evidence_complete':True,'attempt':1,'config_hash':'a','attempt_kind':'benchmark','signature':signature({'component':'n','data':{'logical_layer':1}},'NUM_NON_FINITE')}
        b={**a,'attempt':2,'attempt_kind':'diagnostic','signature':signature({'component':'n','data':{'logical_layer':2}},'NUM_NON_FINITE')}
        r=diagnostic_followup(a,run_diagnostic=lambda **k:b,health_check=lambda:True,budget_s=1);self.assertEqual(r['reproduction'],'same_code_unconfirmed')
    def test_same_signature(self):
        a={'status':'FAILED','code':'NUM_NON_FINITE','evidence_complete':True,'attempt':1,'config_hash':'a','attempt_kind':'benchmark','signature':signature({'component':'n','data':{'logical_layer':1}},'NUM_NON_FINITE')}
        r=diagnostic_followup(a,run_diagnostic=lambda **k:{**a,'attempt':2,'attempt_kind':'diagnostic'},health_check=lambda:True,budget_s=1);self.assertEqual(r['reproduction'],'matching_signature')
    def test_export_budget(self):
        self.run_code(send(ev('NUM_NON_FINITE','ERROR',logical_layer=1)));path=self.get('incident.json').parent;dest=self.root/'test.zip'
        with self.assertRaises(StorageError):export_attempt(path,dest,max_input_bytes=1,min_free_bytes=0)
        self.assertFalse(dest.exists())
        export_attempt(path,dest,min_free_bytes=0)
        with zipfile.ZipFile(dest) as z:self.assertIn('critical.jsonl',z.namelist());self.assertIn('incident.txt',z.namelist());self.assertNotIn('stderr.log',z.namelist())
    def test_metadata_limit(self):
        with self.assertRaises(EvidenceError):atomic_json(self.root/'x.json',{'text':'x'*500},limit=50)
        self.assertFalse((self.root/'x.json').exists())
    def test_checkpoint_compact(self):
        self.run_code("print('ok')");checkpoint_review(self.root,'R1');s=json.loads((self.root/'R1'/'summary.json').read_text());self.assertEqual(s['result_count'],1);self.assertNotIn('results',s)
    def test_missing_execution_not_pass(self):
        expected={'visits':{'expected':3,'code':'LOOP_COUNT_MISMATCH'}};self.assertEqual(check_execution(expected,{'visits':{'source':'graph_build','value':3}})[0]['code'],'FEATURE_NOT_EXECUTED')
    def test_execution_mismatch(self):
        expected={'visits':{'expected':3,'code':'LOOP_COUNT_MISMATCH'}};self.assertEqual(check_execution(expected,{'visits':{'source':'backend_execution','value':2}})[0]['code'],'LOOP_COUNT_MISMATCH')
        self.assertEqual(check_execution(expected,{'visits':{'source':'backend_execution','value':3}}),[])
    def test_monitor_missing_sensor(self):
        with patch('diagnostics.core.gpu_sample',return_value={'available':False,'reason':'simulated'}):r=self.run_code('time.sleep(.2)',monitor=True,sample_s=.05)
        self.assertEqual(r['status'],'PASS');self.assertGreaterEqual(r['warning_count'],1)
    def test_os_signal_crash(self):
        if os.name=='nt':self.skipTest('POSIX signal test')
        r=self.run_code('os.kill(os.getpid(),9)');self.assertEqual(r['code'],'PROC_CRASH');self.assertEqual(r['exit_code'],-9)
    def test_settings_map(self):
        from diagnostics.settings import load_settings,attempt_options,retry_options
        d=load_settings(Path(__file__).resolve().parents[1]/'examples'/'diagnostics-settings.json');o=attempt_options(d)
        self.assertEqual(o['max_raw_bytes'],256*1024);self.assertEqual(o['root_limit_bytes'],1024*MiB);self.assertEqual(retry_options(d)['maximum_retries'],1)
    def test_non_retry_never_calls_health(self):
        a={'status':'FAILED','code':'GPU_DEVICE_LOST','evidence_complete':True,'attempt':1,'config_hash':'a','attempt_kind':'benchmark'}
        r=diagnostic_followup(a,run_diagnostic=lambda **k:self.fail(),health_check=lambda:self.fail('unsafe health probe'),budget_s=1);self.assertEqual(r['reproduction'],'not_attempted')
    def test_failed_health_check_preserves_original(self):
        a={'status':'FAILED','code':'NUM_NON_FINITE','evidence_complete':True,'attempt':1,'config_hash':'a','attempt_kind':'benchmark'}
        def health():raise RuntimeError('health unavailable')
        r=diagnostic_followup(a,run_diagnostic=lambda **k:self.fail(),health_check=health,budget_s=1);self.assertEqual(r['original'],a);self.assertEqual(r['followup_error']['code'],'HEALTH_CHECK_FAILED')
if __name__=='__main__':unittest.main()
