import unittest, tempfile, pathlib, copy
from research_ext.extension import *
from research_ext.catalog import load_catalog,resolve
from research_ext.policies import *

class Tests(unittest.TestCase):
    def setUp(self):
        self.p={'loops':[],'runtime':{'cache_k':'q4_0','cache_v':'q4_0','flash_attention':'on'},'generation':{'temperature':0,'seed':42}}
        self.empty={'schema_version':1}
    def test_strict(self):
        for e in ({'schema_version':True},{'schema_version':1,'oops':2},{'schema_version':1,'sampling':{'temperature':True}},{'schema_version':1,'sampling':{'temperature':float('nan')}},{'schema_version':1,'sampling':{'top_k':1.2}},{'schema_version':1,'memory':{'bias_id':'../bad'}},{'schema_version':1,'sampling':{'dynatemp_range':.5}}):
            with self.subTest(e=e),self.assertRaises(ConfigError):validate_extension(e)
    def test_json(self):
        for text in ['{"x":1,"x":2}','{"x":NaN}','{"x":1e999}']:
            with self.assertRaises(ConfigError):load_json(text)
    def test_catalog(self):
        for id,row in load_catalog().items():
            with self.subTest(id=id):
                p=resolve(self.p,id,set(row.get('requires',[])));self.assertNotIn('research_r2',self.p);validate_extension(p['research_r2'])
        self.assertEqual(resolve(self.p,'R2-S09',set())['research_r2']['sampling']['temperature'],.8)
    def test_missing_cap(self):
        with self.assertRaises(ConfigError):resolve(self.p,'R2-K04',set())
    def test_request(self):
        body={'messages':[],'temperature':0,'seed':42,'max_tokens':128}; e=resolve(self.p,'R2-S03',set())['research_r2']
        with self.assertRaises(ConfigError):request_overlay(body,e)
        r=request_overlay(body,e,sampling_capabilities=set(SAMPLERS));self.assertEqual(r['min_p'],.02);self.assertEqual(body['temperature'],0);self.assertEqual(r['seed'],42)
    def test_schema(self):
        e={'schema_version':1,'output':'schema'};s={'type':'object'}
        self.assertEqual(request_overlay({},e,schema=s,schema_capable=True)['response_format']['json_schema']['schema'],s)
        with self.assertRaises(ConfigError):request_overlay({'tools':[]},e,schema=s,schema_capable=True)
    def test_memory_math(self):
        self.assertEqual(kv_bytes(65536,16,'q4_0','q4_0')//2**20,1152)
        self.assertEqual(kv_bytes(65536,16,'q8_0','q4_0')//2**20,1664)
        self.assertEqual(kv_bytes(65536,16,'q5_0','q5_0')//2**20,1408)
    def test_pq2_and_build(self):
        self.assertEqual(kv_bytes(65536,16,'pq2_0m','pq2_0m')//2**20,576)
        self.assertEqual(kv_bytes(65536,16,'q4_0','pq2_0m')//2**20,864)
        self.assertIn('q4_0-pq2_0m',cmake_fa_arg())
        self.assertIn('q8_0-q4_0',cmake_fa_arg())
        p=resolve(self.p,'R2-K11',{'prefill_f16','kv:pq2_0m:pq2_0m:cuda'})
        a,env,u=startup_additions(p,p['research_r2'],capabilities={'prefill_f16','kv:pq2_0m:pq2_0m:cuda'},logical_loops=False,model_sha=MODEL_SHA,build_sha='a'*64)
        self.assertEqual(env['GGML_CUDA_FA_PREFILL_F16'],'4096')
    def test_effective(self):
        self.assertEqual(verify_effective({'temp':.1},{'temp':.10000001}),[])
        self.assertEqual(len(verify_effective({'temp':.1,'applied':True},{'temp':.2,'applied':1})),2)
        self.assertEqual(len(verify_effective({'temp':.1},{})),1)
    def test_startup(self):
        e={'schema_version':1,'memory':{'rotation':'disabled'},'threads':{'decode':4}}
        a,env,u=startup_additions(self.p,e,capabilities={'rotation_control','threads'},logical_loops=False,model_sha=MODEL_SHA,build_sha='a'*64,logical_cpu_count=8)
        self.assertEqual(env,{'LLAMA_ATTN_ROT_DISABLE':'1'});self.assertEqual(a,['--threads','4'])
    def test_asymmetric(self):
        p=resolve(self.p,'R2-K04',{'kv:q8_0:q4_0:cuda'})
        with self.assertRaises(ConfigError):startup_additions(p,p['research_r2'],capabilities=set(),logical_loops=False,model_sha=MODEL_SHA,build_sha='a'*64)
    def test_bias(self):
        with tempfile.TemporaryDirectory() as d:
            p=pathlib.Path(d)/'bias.gguf';p.write_bytes(b'fake fixture')
            m=make_bias_manifest(model_sha=MODEL_SHA,build_sha='a'*64,corpus_sha='b'*64,bias_sha=sha256_file(p),tool_sha='c'*64,rotation='upstream',effective_rotation=True,context=512,chunks=32,attention_layers=16)
            e={'schema_version':1,'memory':{'bias_id':'bias'}}
            kwargs=dict(capabilities={'kv_mean_center'},logical_loops=False,model_sha=MODEL_SHA,build_sha='a'*64,bias=(p,m),verified_bias_root=pathlib.Path(d))
            self.assertEqual(startup_additions(self.p,e,**kwargs)[0][0],'--kv-mean-center')
            with self.assertRaises(ConfigError):startup_additions(self.p,e,**(kwargs|{'logical_loops':True}))
            p.write_bytes(b'changed')
            with self.assertRaises(ConfigError):startup_additions(self.p,e,**kwargs)
    def test_format_repair(self):
        s={'type':'object','properties':{'n':{'type':'integer'}},'required':['n'],'additionalProperties':False}
        for txt in ['{"n":true}','{"n":1,"n":2}','{"n":1,"x":2}']:self.assertFalse(check_format(txt,s).valid)
        self.assertTrue(check_format('{"n":1}',s).valid)
        self.assertEqual(check_format('{}',{'type':'object','properties':{'x':{'type':'string','pattern':'a'}}}).code,'unsupported_schema')
        b={'messages':[],'max_tokens':100}; c=check_format('bad',s)
        out=repair_body(b,'bad',c,attempts=1,remaining_tokens=50,context_fits=True);self.assertEqual(out['max_tokens'],50);self.assertEqual(b['messages'],[])
        self.assertIsNone(repair_body(b,'bad',c,attempts=2,remaining_tokens=50,context_fits=True))
    def test_evidence(self):
        b=[{'id':'a'},{'id':'b'}];self.assertEqual(order_evidence(b,['b','a'])[0]['id'],'b')
        with self.assertRaises(ConfigError):order_evidence(b,['a','a'])
    def test_consensus(self):
        self.assertEqual(choose_consensus(['a','a']),'a');self.assertIsNone(choose_consensus(['a','b']));self.assertIsNone(choose_consensus(['a','b','']));self.assertEqual(choose_consensus(['a','b','a']),'a')
    def test_calibration(self):
        with tempfile.TemporaryDirectory() as d:
            p=pathlib.Path(d);a=[p/x for x in ('tool','model','corpus')]
            for f in a:f.touch()
            self.assertIn('q4_0',calibration_argv(tool=a[0],model=a[1],corpus=a[2],output=p/'out'))
            with self.assertRaises(ConfigError):calibration_argv(tool=a[0],model=a[1],corpus=a[2],output=a[0])

class BiasTests(unittest.TestCase):
    def test_bias_reader(self):
        from research_ext.bias import inspect_bias
        import struct
        def s(x):
            x=x.encode(); return struct.pack('<Q',len(x))+x
        layers=list(range(3,64,4)); header=b'GGUF'+struct.pack('<IQQ',3,16,2)
        header+=s('general.type')+struct.pack('<I',8)+s('kv-mean-center')
        header+=s('kv_mean_center.k_rot')+struct.pack('<I?',7,True)
        for n,i in enumerate(layers):header+=s(f'kv_bar.blk.{i}.k')+struct.pack('<IQIQ',1,1024,0,n*4096)
        header+=b'\0'*((-len(header))%32)
        payload=struct.pack('<f',.1)*(16*1024)
        with tempfile.TemporaryDirectory() as d:
            p=pathlib.Path(d)/'bias.gguf';p.write_bytes(header+payload)
            self.assertEqual(inspect_bias(p,layer_ids=layers,effective_rotation=True)['tensor_count'],16)
            with self.assertRaises(ConfigError):inspect_bias(p,layer_ids=layers,effective_rotation=False)
            p.write_bytes(header+payload[:-1]);self.assertRaises(ConfigError,inspect_bias,p,layer_ids=layers,effective_rotation=True)

class CorpusTests(unittest.TestCase):
    def test_corpus(self):
        from research_ext.corpus import assemble_corpus
        with tempfile.TemporaryDirectory() as d:
            r=pathlib.Path(d);a=r/'one.txt';b=r/'two.txt';a.write_text('alpha '*1000);b.write_text('beta '*1000)
            with self.assertRaises(ConfigError):assemble_corpus([a,b],approved_root=r,excluded_sha256={sha256_file(a)},output=r/'out.txt')
            m=assemble_corpus([a,b],approved_root=r,excluded_sha256=set(),output=r/'out.txt')
            self.assertEqual(m['sha256'],sha256_file(r/'out.txt'));self.assertEqual(len(m['sources']),2)
            with self.assertRaises(ConfigError):assemble_corpus([a,a],approved_root=r,excluded_sha256=set(),output=r/'out2.txt')
if __name__=='__main__':unittest.main()
