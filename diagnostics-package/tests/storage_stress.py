"""CPU-only storage stress; uses tiny limits to avoid large disk allocation."""
import tempfile,sys,json
from pathlib import Path
from diagnostics.core import run_attempt
from diagnostics.storage import tree_bytes,StorageError,MiB

def main():
    with tempfile.TemporaryDirectory() as t:
        root=Path(t);attempts=0;limit=6*MiB
        # All of stdout fits; optional stderr exceeds cap. Each attempt keeps bounded evidence.
        for i in range(100):
            try:
                r=run_attempt(root,run_id='STRESS',config_id=f'C{i}',test_id='T',attempt=1,argv=[sys.executable,'-c',"import sys;sys.stderr.write('X'*2000000);print('ok')"],requested_config={'i':i},effective_config={'i':i},validator=lambda p:[],timeout_s=8,min_free_bytes=0,max_raw_bytes=64*1024,max_stdout_bytes=4096,max_event_log_bytes=4096,max_critical_bytes=16*1024,root_limit_bytes=limit,run_limit_bytes=limit)
                assert r['status']=='PASS' and r['trace_truncated'];attempts+=1
            except StorageError as e:
                assert e.code=='DISK_BUDGET_EXCEEDED';break
        assert 10<=attempts<100;actual=tree_bytes(root);assert actual<=limit
        print(json.dumps({'successful_attempts':attempts,'raw_stderr_bytes_generated':attempts*2000000,'retained_managed_bytes':actual,'root_limit_bytes':limit,'stopped_before_next_worker':True},indent=2))
if __name__=='__main__':main()
