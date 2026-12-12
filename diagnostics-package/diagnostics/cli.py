"""Local CLI for smoke tests and review. Never launches a shell."""
import argparse,json,sys
from pathlib import Path
from .core import run_attempt,review,atomic_json

def main():
    p=argparse.ArgumentParser(); sub=p.add_subparsers(dest='cmd',required=True)
    r=sub.add_parser('review');r.add_argument('root',type=Path);r.add_argument('run_id');r.add_argument('--output',type=Path)
    d=sub.add_parser('demo');d.add_argument('root',type=Path);d.add_argument('--mode',choices=['ok','nan','crash','stall','bad'],default='nan');d.add_argument('--run-id',default='RUN-DEMO')
    a=p.parse_args()
    if a.cmd=='review':
        data=review(a.root,a.run_id)
        if a.output: atomic_json(a.output,data)
    else:
        worker=Path(__file__).resolve().parents[1]/'examples'/'mock_worker.py'
        data=run_attempt(a.root,run_id=a.run_id,config_id='CFG-DEMO',test_id='MOCK',attempt=1,argv=[sys.executable,str(worker),a.mode],requested_config={'mock':True},effective_config={'mock':True},validator=lambda p:[],stall_s=2,timeout_s=8,monitor=False)
    print(json.dumps(data,indent=2)); return 0
if __name__=='__main__': raise SystemExit(main())
