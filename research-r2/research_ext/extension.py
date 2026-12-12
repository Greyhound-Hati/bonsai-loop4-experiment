"""Integration helpers: call from the existing scheduler/config compiler, not a second runner.
All configuration and input values are validated before use; no arbitrary argv or env injection.
"""
from __future__ import annotations
import copy
import hashlib
import json
import math
from pathlib import Path
from typing import Any

PIN = 'cefef7c9d1415814ef2d00ca721ee1b8a6984d55'
MODEL_SHA = '929560ec9d37cf3cadd4b00cc87b51c570082a628dd830b4692dc0b2ed18dbbe'
CACHE_TYPES = frozenset({'f16', 'q8_0', 'q5_0', 'q5_1', 'q4_0', 'pq2_0m'})
# Explicit research ranges, not runtime-wide limits. Existing unmodified profiles remain unrestricted.
SAMPLERS = {
    'temperature': (0., 2.), 'top_p': (0., 1.), 'top_k': (0, 100000),
    'min_p': (0., 1.), 'frequency_penalty': (0., 2.), 'presence_penalty': (0., 2.), 'repeat_penalty': (1., 1.3),
    'dry_multiplier': (0., 1.), 'dry_base': (1., 3.), 'dry_allowed_length': (2, 64),
    'dry_penalty_last_n': (0, 4096), 'dynatemp_range': (0., 1.),
    'dynatemp_exponent': (0.1, 4.)}
INT_FIELDS = {'top_k','dry_allowed_length','dry_penalty_last_n'}

class ConfigError(ValueError):
    pass

def require(condition: bool, message: str) -> None:
    if not condition:
        raise ConfigError(message)

def strict_keys(obj: Any, keys: set[str], label: str) -> None:
    require(isinstance(obj, dict), f'{label} must be an object')
    require(not (set(obj) - keys), f'unknown {label} keys: {sorted(set(obj)-keys)}')

def number(value: Any, lo: float, hi: float, label: str, integer: bool=False) -> None:
    require(type(value) in (int,float) and (not integer or type(value) is int), f'{label}: numeric type required')
    require(lo <= value <= hi and math.isfinite(value), f'{label}: out of research range [{lo},{hi}]')

def sha256_file(path: Path) -> str:
    with path.open('rb') as f:
        h=hashlib.sha256()
        for chunk in iter(lambda: f.read(1024*1024), b''):
            h.update(chunk)
    return h.hexdigest()

def load_json(text: str) -> Any:
    def pairs(xs):
        d={}
        for k,v in xs:
            require(k not in d, f'duplicate key: {k}')
            d[k]=v
        return d
    def bad(v):
        raise ConfigError(f'invalid JSON constant: {v}')
    def finite_float(v):
        x=float(v); require(math.isfinite(x),'non-finite JSON number'); return x
    return json.loads(text, object_pairs_hook=pairs, parse_constant=bad, parse_float=finite_float)

def digest(obj: Any) -> str:
    return hashlib.sha256(json.dumps(obj,sort_keys=True,separators=(',',':'),ensure_ascii=False,allow_nan=False).encode()).hexdigest()

def validate_extension(ext: dict) -> dict:
    strict_keys(ext, {'sampling','memory','threads','output','repair','task_policy','schema_version'}, 'research_r2')
    require(type(ext.get('schema_version')) is int and ext['schema_version']==1,'research_r2 schema_version must be 1')
    s=ext.get('sampling',{}); strict_keys(s,set(SAMPLERS),'sampling')
    for key,v in s.items():
        number(v,*SAMPLERS[key],key,key in INT_FIELDS)
    if s.get('dynatemp_range',0)>0:
        require('temperature' in s and s['temperature']>=s['dynatemp_range'] and s['temperature']+s['dynatemp_range']<=2,'dynamic temperature requires explicit bounded base temperature')
    m=ext.get('memory',{}); strict_keys(m,{'rotation','bias_id','prefill_f16_max_cells'},'memory')
    require(m.get('rotation','upstream') in ('upstream','disabled'),'invalid rotation policy')
    if 'prefill_f16_max_cells' in m:
        number(m['prefill_f16_max_cells'],0,262144,'prefill_f16_max_cells',True)
    if 'bias_id' in m:
        b=m['bias_id']; require(isinstance(b,str) and 1<=len(b)<=80 and all(c.isascii() and (c.isalnum() or c in '-_') for c in b),'invalid bias ID')
    t=ext.get('threads',{}); strict_keys(t,{'decode','prefill'},'threads')
    for k,v in t.items(): number(v,1,1024,k,True)
    require(ext.get('output','unchanged') in ('unchanged','schema'),'invalid output mode')
    require(ext.get('repair','off') in ('off','format_once'),'invalid repair mode')
    policy=ext.get('task_policy',{});strict_keys(policy,{'consensus','evidence_order'},'task_policy')
    require(policy.get('evidence_order','original') in ('original','relevant_first','relevant_last'),'invalid evidence order')
    if 'consensus' in policy:
        c=policy['consensus'];strict_keys(c,{'minimum','maximum'},'consensus')
        require(set(c)=={'minimum','maximum'},'consensus limits required')
        number(c['minimum'],2,5,'consensus minimum',True); number(c['maximum'],2,5,'consensus maximum',True)
        require(c['minimum']<=c['maximum'],'consensus minimum exceeds maximum')
        require(ext.get('repair','off')=='off' and ext.get('output','unchanged')=='unchanged','isolate consensus from format changes')
    return copy.deepcopy(ext)

def request_overlay(body: dict, ext: dict, *, schema: dict|None=None, schema_capable: bool=False, sampling_capabilities: set[str]|None=None) -> dict:
    """Returns a new API body. Do not silently drop fields or mutate original test fixtures.
    Caller must verify effective settings through the pinned runtime response/diagnostics.
    """
    ext=validate_extension(ext); out=copy.deepcopy(body)
    # Policies are handled by the existing case dispatcher; request overlay alone does not execute them.
    s=ext.get('sampling',{})
    require(not s or (sampling_capabilities is not None and set(s)<=sampling_capabilities),'sampling fields not verified for endpoint')
    out.update(s)
    if ext.get('output','unchanged')=='schema':
        require(schema_capable and isinstance(schema,dict) and schema.get('type')=='object','schema experiment requires capability and fixture object schema')
        require(not any(k in out for k in ('tools','tool_choice','grammar','json_schema','response_format')),'schema and tool/grammar controls must be isolated')
        out['response_format']={'type':'json_schema','json_schema':{'name':'fixture_output','schema':copy.deepcopy(schema)}}
    return out

def kv_bytes(context:int, attention_visits:int, k:str, v:str, heads:int=4, head_dim:int=256) -> int:
    """Theoretical unpadded dense K+V bytes ONLY; not allocator or VRAM prediction."""
    for name,val in [('context',context),('attention_visits',attention_visits),('heads',heads),('head_dim',head_dim)]:
        require(type(val) is int and val>0,f'{name} must be positive integer')
    sizes={'f16':(1,2),'q8_0':(32,34),'q5_0':(32,22),'q5_1':(32,24),'q4_0':(32,18),'pq2_0m':(128,36)}
    require(k in sizes and v in sizes,'unsupported theoretical cache format')
    def row(q):
        block,bytes_=sizes[q]; require(head_dim%block==0,'head dimension not block aligned')
        return head_dim//block*bytes_
    return context*attention_visits*heads*(row(k)+row(v))

def make_bias_manifest(*, model_sha:str, build_sha:str, corpus_sha:str, bias_sha:str, tool_sha:str, rotation:str, effective_rotation:bool, context:int, chunks:int, attention_layers:int) -> dict:
    require(model_sha==MODEL_SHA,'wrong model for this stage')
    for s in (build_sha,corpus_sha,bias_sha,tool_sha): require(isinstance(s,str) and len(s)==64 and all(c in '0123456789abcdef' for c in s),'invalid SHA-256')
    require(rotation in ('upstream','disabled') and type(effective_rotation) is bool,'bad rotation')
    require(rotation!='disabled' or not effective_rotation,'rotation mismatch')
    require(attention_layers==16,'expected 16 full-attention layers in unlooped model')
    number(context,512,8192,'calibration context',True); number(chunks,1,100000,'actual chunks',True)
    return {'version':1,'pin':PIN,'model_sha256':model_sha,'build_sha256':build_sha,'corpus_sha256':corpus_sha,'bias_sha256':bias_sha,'tool_sha256':tool_sha,'rotation':rotation,'effective_rotation':effective_rotation,'context':context,'chunks':chunks,'attention_layers':attention_layers,'cache_k':'q4_0','loops':[]}

def startup_additions(profile:dict, ext:dict, *, capabilities:set[str], logical_loops:bool, model_sha:str, build_sha:str, bias:tuple[Path,dict]|None=None, verified_bias_root:Path|None=None, logical_cpu_count:int|None=None):
    """Return extra argv, env SET and env UNSET; existing compiler owns -ctk/-ctv etc.
    Invoke once after artifact verification, not per request. No IO except bias hash check.
    """
    ext=validate_extension(ext); m=ext.get('memory',{}); t=ext.get('threads',{}); argv=[]; env={}; unset=set()
    runtime=profile['runtime']; k=runtime['cache_k']; v=runtime['cache_v']
    if k!=v or k not in {'f16','q8_0','q4_0'} or v not in {'f16','q8_0','q4_0'}:
        require(k in CACHE_TYPES and v in CACHE_TYPES,'cache combination not in R2 allowlist')
        require(f'kv:{k}:{v}:cuda' in capabilities,'requested cache pair not verified on CUDA')
        require(runtime.get('flash_attention')=='on','experimental cache pair requires explicit FA on')
    rotation=m.get('rotation','upstream')
    if 'rotation' in m:
        require('rotation_control' in capabilities,'rotation control not verified')
        if rotation=='disabled': env['LLAMA_ATTN_ROT_DISABLE']='1'
        else: unset.add('LLAMA_ATTN_ROT_DISABLE')
    if 'prefill_f16_max_cells' in m:
        require('prefill_f16' in capabilities and k==v and k!='f16' and k in CACHE_TYPES and runtime.get('flash_attention')=='on','FP16 prefill requires verified matching quantized K/V and CUDA FA')
        cells=m['prefill_f16_max_cells']
        if cells: env['GGML_CUDA_FA_PREFILL_F16']=str(cells)
        else: unset.add('GGML_CUDA_FA_PREFILL_F16')
    if 'bias_id' in m:
        require('kv_mean_center' in capabilities,'mean-centering unavailable')
        require(not logical_loops and model_sha==MODEL_SHA and k=='q4_0' and runtime.get('flash_attention')=='on','bias requires original unlooped model, q4_0 K and FA on')
        require(bias is not None and verified_bias_root is not None,'bias not resolved through approved registry')
        path,manifest=bias
        root=verified_bias_root.resolve(strict=True); resolved=path.resolve(strict=True)
        require(resolved.is_relative_to(root) and resolved.is_file() and not path.is_symlink(),'bias path invalid')
        # Reject reparse points (including junctions on Windows), rather than follow them.
        for part in (path, *path.parents):
            st=part.lstat()
            require(not part.is_symlink() and not (getattr(st,'st_file_attributes',0)&0x400),'bias path contains symlink/reparse point')
        require(path.name==m['bias_id']+'.gguf','bias ID/path mismatch')
        expected={'version':1,'pin':PIN,'model_sha256':model_sha,'build_sha256':build_sha,'cache_k':'q4_0','loops':[],'rotation':rotation,'attention_layers':16}
        require(all(manifest.get(a)==b for a,b in expected.items()),'bias provenance mismatch')
        require(manifest.get('bias_sha256')==sha256_file(resolved),'bias hash mismatch')
        require(type(manifest.get('effective_rotation')) is bool and (rotation!='disabled' or not manifest['effective_rotation']),'bias rotation mismatch')
        # Windows parent reparse-point checks and build/tool manifest verification are owned by existing launcher.
        argv+=['--kv-mean-center',str(resolved)]
    for key,flag in [('decode','--threads'),('prefill','--threads-batch')]:
        if key in t:
            require('threads' in capabilities and logical_cpu_count is not None and t[key]<=logical_cpu_count,'thread value exceeds verified capability')
            argv += [flag,str(t[key])]
    return argv,env,unset

def calibration_argv(*, tool:Path, model:Path, corpus:Path, output:Path, ctx:int=512, chunks:int=32) -> list[str]:
    """The managed supervisor must supply approved absolute paths and verified artifacts.
    Use one process, GPU guard, time/disk quotas, process-local DLL env, no server concurrently.
    Output must be a new temporary path under the approved calibration root.
    """
    require(all(p.is_absolute() for p in (tool,model,corpus,output)),'absolute paths required')
    require(tool.is_file() and model.is_file() and corpus.is_file() and not output.exists(),'missing input or output already exists')
    require(output.parent.is_dir(),'output parent missing')
    number(ctx,512,8192,'context',True); number(chunks,1,100000,'chunks',True)
    return [str(tool),'-m',str(model),'-f',str(corpus),'-o',str(output),'-ctk','q4_0','-ctv','f16','-fa','on','-c',str(ctx),'-b','64','-ub','64','-ngl','999','--chunks',str(chunks),'--offline','--fit','off']

# Default pairs verified in pinned ggml/CMakeLists.txt; preserve them, add only selected research pairs.
DEFAULT_FA_PAIRS = ('q4_0-q4_0','q8_0-q8_0','f16-f16','bf16-bf16','q4_0-pq2_0m','pq2_0m-pq2_0m')
EXTRA_FA_PAIRS = ('q8_0-q4_0','q4_0-q8_0','q5_0-q5_0','q8_0-q5_0')

def cmake_fa_arg(extra:tuple[str,...]=EXTRA_FA_PAIRS)->str:
    require(set(extra)<=set(EXTRA_FA_PAIRS),'unexpected additional CUDA FA pair')
    return '-DGGML_CUDA_FA_QUANTS='+';'.join(dict.fromkeys(DEFAULT_FA_PAIRS+extra))

def verify_effective(expected:dict, observed:dict, *, float_tolerance:float=1e-6)->list[str]:
    """List missing/mismatched evidence. Call separately for startup and each request.
    Observed values must be actual effective instrumentation, not echo of request.
    """
    issues=[]
    for k,v in expected.items():
        if k not in observed: issues.append(f'{k}: missing effective evidence'); continue
        o=observed[k]
        if type(v) is float:
            ok=type(o) in (float,int) and math.isfinite(o) and math.isclose(v,o,rel_tol=float_tolerance,abs_tol=float_tolerance)
        else: ok=type(o) is type(v) and o==v
        if not ok: issues.append(f'{k}: expected {v!r}, observed {o!r}')
    return issues
