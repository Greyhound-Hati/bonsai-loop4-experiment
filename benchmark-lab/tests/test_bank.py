import json, pathlib, collections, re, unittest, sys
sys.path.insert(0,str(pathlib.Path(__file__).parent))
import generate_bank
ROOT=pathlib.Path(__file__).resolve().parents[1]
class BankTests(unittest.TestCase):
 def setUp(self): self.data=json.loads((ROOT/'bank'/'diagnostic-v1.json').read_text())
 def test_reproducibility(self): self.assertEqual(self.data['cases'],json.loads(json.dumps(generate_bank.build())))
 def test_counts(self):
  c=self.data['cases'];self.assertEqual(len(c),828);self.assertEqual(len({x['id'] for x in c}),828)
  for split in generate_bank.SEEDS:
   part=[x for x in c if x['split']==split]; self.assertEqual(len(part),276)
   counts=collections.Counter(x['category'] for x in part)
   for cat in generate_bank.CATS:self.assertEqual(counts[cat],24)
   self.assertEqual(counts['context'],12)
 def test_answers(self):
  for c in self.data['cases']:
   k,a=c['scorer'],c['expected']; self.assertIn(k,['integer','number','exact','json','order']);self.assertTrue(c['prompt']);
   if k=='integer':self.assertIs(type(a),int)
   if k=='number':self.assertIsInstance(a,(int,float))
   if k=='exact':self.assertIsInstance(a,str)
   if k=='json':self.assertIsInstance(a,dict)
   if k=='order':
    pending=set(a['items']);done=set()
    while pending:
     nexts=[n for n in pending if all(p in done for p,q in a['edges'] if q==n)];self.assertTrue(nexts);done.update(nexts);pending.difference_update(nexts)
   if c['category']=='code':
    # Execute only our trusted, generated fixture snippets. Never execute model output.
    import io,contextlib
    snippet=c['prompt'].split('\n',1)[1].rsplit('\nReply with only the integer.',1)[0];f=io.StringIO()
    with contextlib.redirect_stdout(f):exec(compile(snippet,'generated fixture','exec'),{})
    self.assertEqual(int(f.getvalue().strip()),a)
   if c['category']=='context':self.assertEqual(sum(int(re.search(r'value (\d+)',x)[1]) for x in c['anchors'] if 'has value' in x),a)
   if c.get('pair_type')=='retain_correct':self.assertEqual(int(c['prior_answer']),a)
   if c.get('pair_type')=='correct_wrong':self.assertNotEqual(int(c['prior_answer']),a)
 def test_no_exact_duplicate_across_splits(self):
  # Include all scripted turns and anchors; generated cases must be distinct.
  seen={}
  for c in self.data['cases']:
   k=json.dumps([c['prompt'],c.get('prior_answer'),c.get('challenge'),c.get('anchors')]); self.assertFalse(k in seen and seen[k]!=c['split'],c['id']);seen[k]=c['split']
 def test_ui_ids(self):
  html=(ROOT/'web'/'index.html').read_text();js=(ROOT/'web'/'app.js').read_text();ids=re.findall(r'\bid="([^"]+)"',html);self.assertEqual(len(ids),len(set(ids)))
  for name in re.findall(r"\$\('([^']+)'\)",js):self.assertIn(name,ids)
 def test_templates(self):
  for p in (ROOT.parent/'profiles').glob('*.json'):
   d=json.loads(p.read_text());self.assertEqual(d['schema_version'],1);self.assertIn(d['binary'],['baseline','lab']);self.assertEqual(d['runtime']['slots'],1)
if __name__=='__main__':unittest.main(verbosity=2)
