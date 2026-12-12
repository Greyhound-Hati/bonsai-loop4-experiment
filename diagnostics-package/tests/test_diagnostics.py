import json,sys,tempfile,unittest
from pathlib import Path
from diagnostics.core import run_attempt,review,retry_allowed,checked_id
from diagnostics.storage import StorageError
WORKER=Path(__file__).resolve().parents[1]/'examples'/'mock_worker.py'
class Tests(unittest.TestCase):
    def setUp(self): self.tmp=tempfile.TemporaryDirectory(); self.root=Path(self.tmp.name)
    def tearDown(self): self.tmp.cleanup()
    def run_case(self,mode='ok',**kw):
        opts=dict(run_id='RUN-1',config_id='CFG-1',test_id='T-1',attempt=1,argv=[sys.executable,str(WORKER),mode],requested_config={'passes':2},effective_config={'passes':2},validator=lambda p:[],timeout_s=4,min_free_bytes=0); opts.update(kw)
        return run_attempt(self.root,**opts)
    def test_pass(self): self.assertEqual(self.run_case()['status'],'PASS')
    def test_unverified(self): self.assertEqual(self.run_case(validator=None)['status'],'UNVERIFIED')
    def test_crash(self): self.assertEqual(self.run_case('crash')['code'],'PROC_EXIT_NONZERO')
    def test_nan(self):
        r=self.run_case('nan'); self.assertEqual(r['code'],'NUM_NON_FINITE'); self.assertTrue(retry_allowed(r,health_ok=True,remaining=1))
        incident=json.loads(next(self.root.rglob('incident.json')).read_text()); self.assertEqual(incident['first_observed_error']['data']['logical_layer'],31)
    def test_stall(self): self.assertEqual(self.run_case('stall',stall_s=.4)['code'],'GEN_STALLED')
    def test_timeout(self): self.assertEqual(self.run_case('stall',timeout_s=.4)['code'],'ATTEMPT_TIMEOUT')
    def test_mismatch(self): self.assertEqual(self.run_case(effective_config={'passes':1})['code'],'CFG_MISMATCH')
    def test_assert(self): self.assertEqual(self.run_case(validator=lambda p:[{'message':'wrong answer'}])['code'],'TEST_ASSERT_FAILED')
    def test_bad_protocol(self): self.assertEqual(self.run_case('bad')['code'],'DIAG_PROTOCOL_ERROR')
    def test_quota(self):
        r=self.run_case('flood',max_stdout_bytes=1000); self.assertEqual(r['code'],'OUTPUT_LIMIT'); self.assertFalse(r['evidence_complete'])
    def test_retry_separate(self):
        first=self.run_case('nan'); second=self.run_case(attempt=2,kind='diagnostic',level=3)
        r=review(self.root,'RUN-1'); self.assertEqual(r['benchmark_counts'],{'FAILED':1}); self.assertEqual(r['diagnostic_counts'],{'PASS':1}); self.assertEqual(first['status'],'FAILED')
    def test_no_overwrite(self):
        self.run_case(); self.assertRaises(FileExistsError,self.run_case)
    def test_incomplete(self):
        p=self.root/'RUN-1'/'tests'/'CFG-1'/'T-1'/'attempt-001';p.mkdir(parents=True)
        self.assertEqual(review(self.root,'RUN-1')['incomplete_count'],1)
    def test_bad_id(self): self.assertRaises(ValueError,checked_id,'../escape')
    def test_missing_exe(self): self.assertEqual(self.run_case(argv=['no-such-bonsai-executable-123'])['code'],'START_FAILED')
    def test_disk_gate(self):
        with self.assertRaises(StorageError) as e:self.run_case(min_free_bytes=10**30)
        self.assertEqual(e.exception.code,'DISK_SPACE_LOW');self.assertFalse(list(self.root.rglob('attempt-*')))
if __name__=='__main__': unittest.main()
