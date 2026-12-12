import json,sys,time

def event(code,severity='INFO',**data):
    print('BONSAI_DIAG_V1 '+json.dumps({'schema_version':1,'component':'mock','code':code,'severity':severity,'data':data}),file=sys.stderr,flush=True)
mode=sys.argv[1]
event('STAGE',stage='decode')
if mode=='crash': sys.exit(7)
if mode=='nan': event('NUM_NON_FINITE','ERROR',logical_layer=31,loop_pass=3); sys.exit(2)
if mode=='stall': time.sleep(20)
if mode=='bad': print('BONSAI_DIAG_V1 {not-json}',file=sys.stderr,flush=True)
if mode=='flood': print('X'*100000,flush=True)
if mode=='retry': event('NUM_NON_FINITE','ERROR'); sys.exit(2)
print('answer',flush=True)
event('PROGRESS',stage='decode',tokens=1)
