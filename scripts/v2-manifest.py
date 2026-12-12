"""Generate checkout-independent bundled benchmark checksums."""
from pathlib import Path
import argparse, hashlib, json
ROOT=Path(__file__).resolve().parents[1]
LAB=ROOT/'benchmark-lab'
REQUIRED=('BenchmarkJson.cs','Campaign-Core.psm1','Campaign-Engine.psm1','CampaignGuard.cs',
          'Diagnostics-Bridge.psm1','LocalHttp.cs','Run-Campaign.ps1','Research-Policy.psm1','Runtime-Bridge.ps1',
          'Start-BenchmarkLab.ps1','bank/diagnostic-v1.json','web/app.js','web/index.html','web/style.css',
          '../diagnostics-package/examples/diagnostics-settings.json','../research-r2/research_ext/candidates.json')
names=sorted(set(REQUIRED)|{'../profiles/'+p.name for p in (ROOT/'profiles').glob('*.json')})
records=[{'path':name,'sha256':hashlib.sha256((LAB/name).read_bytes()).hexdigest()} for name in names]
p=argparse.ArgumentParser()
p.add_argument('--check', action='store_true')
args=p.parse_args()
manifest=LAB/'SHA256SUMS.json'
if args.check:
    saved={r['path']:r['sha256'] for r in json.loads(manifest.read_text(encoding='utf-8'))}
    bad=[r for r in records if r['sha256']!=saved.get(r['path'])]
    if bad:
        for record in bad: print(record['path'], 'expected', saved.get(record['path']), 'actual',record['sha256'])
        raise SystemExit(1)
    if len(saved)!=len(records): raise SystemExit('Manifest contains unexpected entries')
    print(f'Verified {len(records)} manifest inputs from checkout bytes')
else:
    manifest.write_text(json.dumps(records,indent=2)+'\n',encoding='utf-8')
