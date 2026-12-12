import tempfile,unittest,zipfile,json
from pathlib import Path
from diagnostics.export import export_attempt
class ExportTests(unittest.TestCase):
    def test_explicit_raw(self):
        with tempfile.TemporaryDirectory() as t:
            p=Path(t)/'attempt';p.mkdir()
            for f in ('manifest.json','result.json','stderr.log','crash.dmp','secret.txt'): (p/f).write_text('{}')
            z=export_attempt(p,Path(t)/'safe.zip')
            with zipfile.ZipFile(z) as f: self.assertEqual(set(f.namelist()),{'manifest.json','result.json','export-manifest.json'})
            z=export_attempt(p,Path(t)/'raw.zip',include_raw=True)
            with zipfile.ZipFile(z) as f: self.assertIn('stderr.log',f.namelist());self.assertNotIn('crash.dmp',f.namelist())
