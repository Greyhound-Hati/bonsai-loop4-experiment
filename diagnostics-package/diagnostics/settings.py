"""One mapping from setup settings to reference collector and retry policy.
Host must map the same settings to resident runtime and other managed writers.
"""
import json, math
from .storage import MiB

def load_settings(path):
    with open(path,encoding='utf-8') as f:d=json.load(f)['diagnostics']
    attempt_options(d);retry_options(d);return d

def number(d,key,minimum=0,integer=False):
    v=d[key]
    if type(v) not in ((int,) if integer else (int,float)) or not math.isfinite(v) or v<minimum:raise ValueError(f'invalid diagnostics setting {key}')
    return v

def attempt_options(d,*,correctness=False):
    level=number(d,'correctness_level' if correctness else 'performance_level',integer=True)
    if level>4:raise ValueError('invalid diagnostics level')
    return {'level':level,'window_s':number(d,'flight_recorder_seconds',.001),'sample_s':number(d,'hardware_sample_interval_seconds',.001),'max_raw_bytes':1024*number(d,'stderr_capture_kib',1,True),'max_stdout_bytes':1024*number(d,'stdout_response_capture_kib',1,True),'max_event_log_bytes':1024*number(d,'optional_event_log_kib',1,True),'max_critical_bytes':1024*number(d,'mandatory_event_journal_kib',1,True),'min_free_bytes':MiB*number(d,'minimum_disk_reserve_mib',0,True),'root_limit_bytes':MiB*number(d,'all_diagnostics_quota_mib',1,True),'run_limit_bytes':MiB*number(d,'campaign_quota_mib',1,True),'vram_reserve_mib':number(d,'vram_reserve_warning_mib',0)}

def retry_options(d):
    if type(d['automatic_escalation']) is not bool:raise ValueError('invalid automatic escalation')
    n=number(d,'maximum_diagnostic_retries',0,True);level=number(d,'escalation_level',0,True)
    if level>4:raise ValueError('invalid escalation level')
    return {'maximum_retries':n if d['automatic_escalation'] else 0,'escalation_level':level,'budget_s':number(d,'diagnostic_budget_seconds',0)}
