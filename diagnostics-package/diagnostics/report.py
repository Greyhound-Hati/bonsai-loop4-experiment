"""Compact human-readable incident, alongside machine-readable evidence."""
import json, os, uuid
from pathlib import Path

def incident_text(incident,manifest):
    e=incident.get('first_observed_error') or {};d=e.get('data',{});sig=incident.get('signature') or {}
    def short(v,n=1200):
        if v is None or v=='' or v==-1:return 'not observed'
        s=v if isinstance(v,str) else json.dumps(v,ensure_ascii=False,sort_keys=True)
        return s[:n]+(' … [see JSON]' if len(s)>n else '')
    lines=[f"{incident['code']} — {incident['category']}",f"Run {incident['run_id']} / {incident['configuration_id']} / {incident['test_id']} / attempt {incident['attempt']} ({incident['attempt_kind']})",f"First observed: {e.get('timestamp_utc','not recorded')} | +{e.get('elapsed_ms','?')} ms | {e.get('component','unknown')}",f"Stage: {d.get('stage',incident['last_stage'])} | Feature: {short(d.get('feature'))} | Operation: {short(d.get('operation'))}",f"Location: logical layer {short(d.get('logical_layer'))}, physical layer {short(d.get('physical_layer'))}, pass {short(d.get('loop_pass'))}, token {short(d.get('token_index'))}",f"Native code: {short(d.get('native_code'))} | Backend: {short(d.get('backend'))} | Source: {short(d.get('source'))}",f"Message: {short(d.get('message'))}",f"Expected: {short(d.get('expected',d.get('expected_seconds')))}",f"Observed: {short(d.get('observed',d.get('observed_seconds')))}",f"First error data: {short(d,3000)}",f"Exit: {short(incident.get('exit_status'))}",f"Last meaningful progress: {short(incident.get('last_progress'))}",f"Last hardware sample: {short(incident.get('last_telemetry'),2000)}",f"Configuration hash: {manifest['config_hash']}",f"Effective configuration hash: {short(incident.get('effective_config_hash'))}",f"Build/model provenance: {short(manifest.get('provenance'),1500)}",f"Failure signature: {sig.get('id','not available')}",f"Root cause: {incident['cause_status']} (first symptom is not necessarily the cause)",f"Recommended next action: {incident['recommended_action']}",f"Retry blockers: {short(incident.get('retry_blockers'))}",f"Evidence complete (mandatory): {incident.get('evidence_complete')}",f"Optional trace omitted: {incident['capture']['optional_events_omitted']} events",f"Raw stream capture: {short(incident['capture']['streams'],2000)}",f"Collector errors: {short(incident.get('errors'))}","\nOpen incident.json for full retained details; critical.jsonl for mandatory events; events.jsonl for optional events; capture.json for head/tail omissions. Sort by sequence for the collector's receive order."]
    return '\n'.join(lines)+'\n'

def write_incident_text(path,incident,manifest):
    path=Path(path);tmp=path.with_name(path.name+'.'+uuid.uuid4().hex+'.tmp')
    try:
        data=incident_text(incident,manifest).encode('utf-8');
        if len(data)>32*1024:raise ValueError('incident text exceeds limit')
        with tmp.open('xb') as f:f.write(data);f.flush();os.fsync(f.fileno())
        os.replace(tmp,path)
    finally:tmp.unlink(missing_ok=True)
