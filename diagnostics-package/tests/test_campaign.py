import tempfile,unittest
from diagnostics.campaign import lock_campaign,diagnostic_followup
class CampaignTests(unittest.TestCase):
    def test_manifest(self):
        with tempfile.TemporaryDirectory() as t:
            a=lock_campaign(t,'RUN-1',{'tests':[1]}); self.assertEqual(a,lock_campaign(t,'RUN-1',{'tests':[1]}))
            with self.assertRaises(ValueError):lock_campaign(t,'RUN-1',{'tests':[2]})
    def test_followup(self):
        first={'status':'FAILED','code':'NUM_NON_FINITE','evidence_complete':True,'attempt':1,'config_hash':'a','attempt_kind':'benchmark'}
        r=diagnostic_followup(first,run_diagnostic=lambda **k:{**first,'attempt':2,'attempt_kind':'diagnostic','status':'PASS','code':None},health_check=lambda:True,budget_s=1)
        self.assertEqual(r['reproduction'],'not_reproduced');self.assertEqual(first['status'],'FAILED')
    def test_no_retry_unhealthy(self):
        first={'status':'FAILED','code':'PROC_CRASH','evidence_complete':True,'attempt':1,'config_hash':'a','attempt_kind':'benchmark'}
        r=diagnostic_followup(first,run_diagnostic=lambda **k:self.fail(),health_check=lambda:False,budget_s=1)
        self.assertEqual(r['reproduction'],'not_attempted')
