$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$Root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $Root 'windows/Lab.psm1') -Force
Import-Module (Join-Path $Root 'windows/Benchmark-Recorder.psm1') -Force
function Check($b,[string]$m){if(-not $b){throw $m}}
function Reject([scriptblock]$sb){$failed=$false;try{& $sb|Out-Null}catch{$failed=$true};if(-not $failed){throw 'Expected rejection'}}
foreach($f in Get-ChildItem (Join-Path $Root 'profiles') -Filter '*.json'){$x=Resolve-LabProfile (Read-LabJson $f.FullName);Check ($x.Hash.Length -eq 64) 'Profile hash'}
$x=Resolve-LabProfile (Read-LabJson (Join-Path $Root 'profiles/loop4.json'))
Check ($x.Depth -eq 68 -and $x.Attention -eq 17 -and $x.Recurrent -eq 51) 'Loop4 mapping';Check ($x.Env['BONSAI_LOOP_PLAN'] -eq '28:31:R:1,0.125:0') 'Wire format'
Check (-not $x.Env.ContainsKey('GGML_CUDA_BATCH_INVARIANT')) 'Presence-only flag unset'
Reject {[BonsaiLab.JsonGuard]::Check('{"a":1,"\u0061":2}')};Reject {[BonsaiLab.JsonGuard]::Check('{"a":1,}')};Reject {[BonsaiLab.JsonGuard]::Check('{"a":01}')}
$p=Read-LabJson (Join-Path $Root 'profiles/loop4.json');$p.loops[0].strengths[0]=0;Reject {Resolve-LabProfile $p}
$p=Read-LabJson (Join-Path $Root 'profiles/loop4.json');$p.speculation.type='ngram-mod';Reject {Resolve-LabProfile $p}
$p=Read-LabJson (Join-Path $Root 'profiles/loop4.json');$p.cuda.batch_invariant=$true;Check ((Resolve-LabProfile $p).Env['GGML_CUDA_BATCH_INVARIANT'] -eq '1') 'Presence-only flag on'
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('bonsai-test-'+[Guid]::NewGuid().ToString('N'));New-Item -ItemType Directory $tmp|Out-Null
try{
    Check ((Get-RecordBytes $tmp) -eq 0) 'Empty directory quota base case'
    $p=Read-LabJson (Join-Path $Root 'profiles/disabled.json');$p.logging.diagnostic_budget_mib=1;$r=Resolve-LabProfile $p
    $m=[ordered]@{run_id=$null;status=$null;started_utc=$null;ended_utc=$null};$rec=New-Recorder $tmp 'mock' $r $m 64MB;$rec.Expected=1000
    for($i=0;$i -lt 1000;$i++){
        $raw='{"choices":[{"message":{"content":"caf\u00e9","reasoning_content":"verified 7+5=12"}}]}'
        $row=[ordered]@{request_id="req-$i";test_id='mock';status='ok';correct=$true;output_sha256=(Get-LabHash $raw);transcript_ref=$null}
        Save-RecordRequest $rec $row $raw
    }
    $sum=Complete-Recorder $rec 'complete' '' 'synthetic diagnostics'
    Check ($sum.successful -eq 1000) 'Recorder count';Check (Test-Path (Join-Path $rec.Path 'transcripts.jsonl.gz')) 'Gzip missing';Check (-not(Test-Path (Join-Path $rec.Path 'transcripts.jsonl.partial'))) 'Duplicate raw transcript'
    $f=[IO.File]::OpenRead((Join-Path $rec.Path 'transcripts.jsonl.gz'));$g=[IO.Compression.GZipStream]::new($f,[IO.Compression.CompressionMode]::Decompress);$reader=[IO.StreamReader]::new($g,[Text.Encoding]::UTF8);$seen=@{};$count=0
    try{while($null -ne ($line=$reader.ReadLine())){$o=ConvertFrom-Json -InputObject $line;Check ((Get-LabHash $o.response_json) -eq $o.output_sha256) 'Response hash';Check (-not $seen.ContainsKey($o.request_id)) 'Duplicate transcript';$seen[$o.request_id]=$true;$count++}}finally{$reader.Dispose();$g.Dispose();$f.Dispose()}
    Check ($count -eq 1000) 'Transcript count';Check (([IO.File]::ReadAllLines((Join-Path $rec.Path 'requests.jsonl'))).Length -eq 1000) 'Metrics count'
    Reject {Assert-RecordQuota $rec 128MB}
    Write-Host "Mock 1000-request evidence: $(Get-RecordBytes $rec.Path) bytes"
}finally{Remove-Item -LiteralPath $tmp -Recurse -Force}
Write-Host 'Windows host-only tests passed (no inference)'
