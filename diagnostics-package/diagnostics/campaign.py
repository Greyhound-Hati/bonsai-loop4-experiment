"""Small integration helpers, not a replacement for the existing scheduler."""
import hashlib,json,time
from pathlib import Path
from .core import atomic_json,checked_id,retry_allowed,review,digest
from .storage import RootLock,Budget,MiB

def sha256_file(path):
    h=hashlib.sha256()
    with Path(path).open('rb') as f:
        for chunk in iter(lambda:f.read(1024*1024),b''): h.update(chunk)
    return h.hexdigest()

def lock_campaign(root,run_id,manifest,*,storage_options=None):
    """Immutable campaign manifest. Host must separately hold its exclusive run lock."""
    with RootLock(root):return _lock_campaign(root,run_id,manifest,storage_options)

def _lock_campaign(root,run_id,manifest,storage_options):
    path=Path(root)/checked_id(run_id);Budget(root,path,attempt_allowance=MiB,**(storage_options or {})).check(admission=True);path.mkdir(parents=True,exist_ok=True)
    m=path/'manifest.json'; value={'schema_version':1,'run_id':run_id,'definition':manifest,'definition_hash':digest(manifest)}
    if m.exists():
        if json.loads(m.read_text(encoding='utf-8'))!=value: raise ValueError('Campaign definition changed; create a new run')
    else: atomic_json(m,value)
    return value

def diagnostic_followup(first, *, run_diagnostic, health_check, budget_s, maximum_retries=1, escalation_level=3):
    """Existing scheduler supplies callback to allocate a fresh attempt and enforce remaining deadline.
    No retries for correctness assertions, lost GPU, malformed config or missing evidence.
    Original benchmark is never mutated. Health check must not allocate large model buffers.
    """
    if type(maximum_retries) is not int or maximum_retries<0 or type(budget_s) not in (int,float) or not 0<=budget_s<float('inf'):raise ValueError('invalid diagnostic budget')
    attempts=[];followup_error=None; deadline=time.monotonic()+max(0,budget_s)
    while len(attempts)<maximum_retries and time.monotonic()<deadline:
        previous=attempts[-1] if attempts else first
        if not retry_allowed(previous,health_ok=True,remaining=maximum_retries-len(attempts)):break
        try:healthy=health_check()
        except Exception as e:followup_error={'code':'HEALTH_CHECK_FAILED','message':str(e)[:512]};break
        if healthy is not True:break
        left=deadline-time.monotonic()
        if left<=0:break
        r=run_diagnostic(level=escalation_level,timeout_s=left)
        if r.get('attempt_kind')!='diagnostic' or r.get('attempt')<=previous.get('attempt',0): raise ValueError('Diagnostic callback must allocate fresh diagnostic attempt')
        if r.get('config_hash')!=first.get('config_hash'): raise ValueError('Diagnostic changed requested configuration')
        attempts.append(r)
    sig=first.get('signature') or {}
    matched=any(r['status']=='FAILED' and sig.get('specific') and (r.get('signature') or {}).get('id')==sig.get('id') for r in attempts)
    broad=any(r['status']=='FAILED' and r['code']==first['code'] for r in attempts)
    return {'original':first,'diagnostic_attempts':attempts,'followup_error':followup_error,'reproduction':('matching_signature' if matched else 'same_code_unconfirmed' if broad else 'not_reproduced' if attempts and all(r['status']=='PASS' for r in attempts) else 'inconclusive' if attempts else 'not_attempted')}

def checkpoint_review(root,run_id,*,storage_options=None):
    with RootLock(root):
        data=review(root,run_id);run=Path(root)/checked_id(run_id);Budget(root,run,attempt_allowance=MiB,**(storage_options or {})).check(admission=True)
        # Index is rebuildable. Never duplicate every attempt in a disk snapshot.
        atomic_json(run/'summary.json',{k:v for k,v in data.items() if k!='results'}|{'result_count':len(data['results'])});return data
