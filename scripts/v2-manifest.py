"""Generate checkout-independent bundled benchmark checksums."""
from pathlib import Path
import hashlib, json
ROOT=Path(__file__).resolve().parents[1]
LAB=ROOT/'benchmark-lab'
REQUIRED=('BenchmarkJson.cs','Campaign-Core.psm1','Campaign-Engine.psm1','CampaignGuard.cs',
          'Diagnostics-Bridge.psm1','LocalHttp.cs','Run-Campaign.ps1','Runtime-Bridge.ps1',
          'Start-BenchmarkLab.ps1','bank/diagnostic-v1.json','web/app.js','web/index.html','web/style.css',
          '../diagnostics-package/examples/diagnostics-settings.json','../research-r2/research_ext/candidates.json')
names=sorted(set(REQUIRED)|{'../profiles/'+p.name for p in (ROOT/'profiles').glob('*.json')})
records=[{'path':name,'sha256':hashlib.sha256((LAB/name).read_bytes()).hexdigest()} for name in names]
(LAB/'SHA256SUMS.json').write_text(json.dumps(records,indent=2)+'\n',encoding='utf-8')
