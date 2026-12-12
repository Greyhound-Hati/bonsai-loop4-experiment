$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$root=Split-Path -Parent $PSScriptRoot
function Check($condition,[string]$name){if(!$condition){throw "FAIL: $name"};Write-Host "PASS: $name"}
foreach($file in @(Get-ChildItem -LiteralPath $root -File|Where-Object Extension -In '.ps1','.psm1')){
    $tokens=$null;$errors=$null;[void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors);if($errors.Count){throw ($file.Name+': '+($errors -join '; '))}
}
. (Join-Path $root 'Runtime-Bridge.ps1');Import-BdbRuntime '' -Preview
Import-Module (Join-Path $root 'Campaign-Core.psm1') -Global -Force
Import-Module (Join-Path $root 'Diagnostics-Bridge.psm1') -Global -Force
Import-Module (Join-Path $root 'Campaign-Engine.psm1') -Global -Force
Add-Type -Path (Join-Path $root 'CampaignGuard.cs');Add-Type -Path (Join-Path $root 'LocalHttp.cs')
Confirm-BdbKit;Write-Host 'PASS: required source manifest checks'
$catalog=Get-BdbCatalog
Check ($catalog.research_candidates.Count -eq 30) 'All R2 candidates visible with source provenance'
Check (@($catalog.research_candidates|Where-Object available).Count -eq 0) 'No unverified candidates enabled'
$journal=Join-Path ([IO.Path]::GetTempPath()) ('bonsai-journal-'+[Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $journal)
try{
    $limits=Get-BdbDiagnosticLimits
    Check ($limits.CampaignDefault -eq 256MB -and $limits.RootLimit -eq 1GB) 'D1 campaign and aggregate limits'
    Write-BdbCriticalEvent $journal (Get-BdbFailureCode 'HTTP task timeout') 'measured' 'Synthetic smoke failure' 'q0001' 'run-test' 'req-test'
    $stdout='2000-01-01T00:00:00Z stdout BONSAI_DIAG_V1 {"schema_version":1,"code":"TENSOR_ALIAS_INVALID","severity":"ERROR","data":{"logical_layer":31}}'
    Check ($null -eq (Get-BdbNativeFailure $stdout)) 'Do not interpret stdout as native diagnostics'
    $native=Get-BdbNativeFailure ($stdout.Replace('stdout','stderr'))
    Check ($native.code -eq 'TENSOR_ALIAS_INVALID' -and $native.data.logical_layer -eq 31) 'Read bounded structured native alias failure'
    $row=(Read-BdbRows (Join-Path $journal 'critical.jsonl'))
    Check ($row.code -eq 'HTTP_TIMEOUT' -and $row.request_id -eq 'req-test' -and $row.cause_status -eq 'unverified') 'D1 durable bounded failure journal and request correlation'
}finally{Remove-Item -LiteralPath $journal -Recurse -Force}

$base=Read-BdbJson (Join-Path $root 'base-profile.json')
$s=[pscustomobject][ordered]@{schema_version=1;title='Host test';strategy='layer_sweep';base=$base;profiles=@();ranges=@([pscustomobject]@{first=0;last=63});passes=@(2);strengths=@(0.125);modes=@('residual');contrasts=@(0);decay=$false;variations=@();max_configurations=64;suites=@('screening');split='screen';variants=1;repeats=1;seed=42;max_tokens=256;thinking='default';context_targets=@(2048);max_hours=8;timeout_seconds=180;cooldown_seconds=10;logging='standard';storage_mib=1024;keep_awake=$false;retain=8;baseline_drift=$true}
$p=New-BdbPlan $s;Check ($p.candidate_count -eq 64) '64 individual layers';Check ($p.queue.Count -eq 67) 'reference, disabled, 64 candidates, drift';Check ($p.cases.Count -eq 32) '32-case screen';Check ($p.planned_requests -eq 2144) 'expected requests';Check ($p.profiles[0].profile.binary -eq 'baseline') 'stock reference first';Check (@($p.profiles|Where-Object {$_.role -eq 'candidate' -and $_.depth -ne 65}).Count -eq 0) 'single additional visit';$p2=New-BdbPlan $s;Check ((Convert-BdbJson $p.queue) -ceq (Convert-BdbJson $p2.queue)) 'reproducible queue';Check ((Convert-BdbJson $p.cases) -ceq (Convert-BdbJson $p2.cases)) 'reproducible fixtures'
$s.strategy='adaptive';$s.max_configurations=3;$p3=New-BdbPlan $s;Check ($p3.candidate_count -eq 3 -and @($p3.profiles|Where-Object {$_.role -eq 'candidate' -and $_.depth -ne 65}).Count -eq 0) 'Adaptive single-layer preset honors populated ranges and candidate cap';Check ($p3.screen_cases.Count -eq 8 -and $p3.cases.Count -eq 32) 'adaptive screen and diagnostic';Check (@($p3.cases|Where-Object {$_.case.split -ne 'diagnostic'}).Count -eq 0) 'diagnostic split separate'
$s.strategy='performance';$s.suites=@('speed','cache','speculation');$s.variations=@([pscustomobject]@{name='prefill-on';overrides=[pscustomobject]@{cuda=[pscustomobject]@{prefill_opt='on'}}});$p4=New-BdbPlan $s;Check ($p4.cases.Count -eq 11) 'six speed, two cache, three speculation cases';Check ($p4.cases[-2].kind -eq 'cache-cold' -and $p4.cases[-1].kind -eq 'cache-warm') 'cache pair contiguous'
$bank=Read-BdbJson (Join-Path $root 'bank/diagnostic-v1.json');foreach($c in $bank.cases){$a=if($c.scorer -eq 'order'){$remaining=@($c.expected.items);$ordered=@();while($remaining.Count){$eligible=@($remaining|Where-Object{$n=$_;!@($c.expected.edges|Where-Object{$_[1] -eq $n -and $_[0] -notin $ordered}).Count});if(!$eligible.Count){throw 'Invalid fixture DAG'};$ordered+=$eligible[0];$remaining=@($remaining|Where-Object{$_ -ne $eligible[0]})};Convert-BdbJson $ordered}elseif($c.scorer -eq 'json'){Convert-BdbJson $c.expected}elseif($c.scorer -eq 'number'){([double]$c.expected).ToString('G',[Globalization.CultureInfo]::InvariantCulture)}else{[string]$c.expected};if(!(Test-BdbAnswer $c $a).correct){throw ('Failed expected answer '+$c.id)}};Write-Host 'PASS: 828 expected answers including JSON and valid topological orders'
$emptyArgs=@($bank.cases|Where-Object id -CEQ 'screen-tools-03')[0]
Check ((Test-BdbAnswer $emptyArgs '{"name":"list_tables","arguments":{}}').correct) 'Treat empty JSON object as a valid empty arguments object'
Check (!(Test-BdbAnswer $emptyArgs '{"name":"list_tables","arguments":[]}').correct) 'Do not accept an empty array in place of empty arguments object'
$c=@($bank.cases|Where-Object scorer -EQ 'integer')[0];Check (!(Test-BdbAnswer $c 'not a number').correct) 'reject wrong answer'
$c=@($bank.cases|Where-Object scorer -EQ 'json')[0];Check (!(Test-BdbAnswer $c '{"extra":1}').correct) 'reject invalid shape'
$c=[pscustomobject]@{scorer='json';expected=[pscustomobject]@{active=$true;count=1}};Check (!(Test-BdbAnswer $c '{"active":1,"count":1}').correct) 'reject bool/int substitution';Check (!(Test-BdbAnswer $c '{"active":true,"active":true,"count":1}').correct) 'reject duplicate JSON keys'
function Row([string]$id,[bool]$correct,[double]$speed,[int]$tokens){[pscustomobject]@{phase='measured';status='ok';correct=$correct;pair_key=$id;category='math';pair_type=$null;duration_ms=1000;predicted_n=$tokens;prompt_n=30;cache_n=0;decode_tps=$speed;prompt_tps=100;reasoning_chars=20;finish_reason='stop';spec_proposed=$null;spec_accepted=$null}}
$ref=@((Row a $false 40 100),(Row b $true 40 100));$cand=@((Row a $true 45 80),(Row b $true 45 80));$sum=Get-BdbSummary $cand $ref;Check ($sum.all.paired -eq 2 -and $sum.all.wins -eq 1 -and $sum.all.losses -eq 0 -and $sum.all.paired_delta -eq .5) 'paired quality comparison';Check ([Math]::Abs($sum.all.both_correct_token_delta+.2) -lt .00001) 'paired token reduction on both-correct subset';$empty=Get-BdbSummary @() @();Check ($empty.all.scored -eq 0 -and $null -eq $empty.all.accuracy) 'empty run is not zero accuracy'
$c=@($bank.cases|Where-Object scorer -EQ 'integer')[0];$wrapped=Test-BdbAnswer $c ('Answer: '+$c.expected);Check (!$wrapped.correct -and $wrapped.semantic_correct -and $wrapped.format_only) 'format-only not counted as primary correctness'
$expected=@([pscustomobject]@{id='a';category='math';kind='quality';case=$null;target=0},[pscustomobject]@{id='b';category='math';kind='quality';case=$null;target=0});$partial=Get-BdbSummary @($cand[0]) $ref $expected 1;Check ($partial.all.planned -eq 2 -and $partial.all.recorded -eq 1 -and $partial.all.missing -eq 1 -and $partial.all.planned_scored -eq 2) 'partial coverage cannot become complete'
$tool=@($bank.cases|Where-Object category -eq 'tools'|Group-Object family);Check ($tool.Count -eq 4 -and @($tool|Where-Object Count -ne 18).Count -eq 0) 'balanced tool families'
$folder=Join-Path ([IO.Path]::GetTempPath()) ('bdb-host-'+[guid]::NewGuid().ToString('N'));[void](New-Item -ItemType Directory -Path $folder)
try{$id=Initialize-BdbCampaign $folder $p3;$d=Get-BdbCampaignPath $folder $id;$stored=Read-BdbPlan $d;Check ($stored.candidate_count -eq 3) 'campaign snapshot';$state=Read-BdbJson (Join-Path $d 'state.json');$state.message='updated';Save-BdbState $d $state;Check ((Read-BdbJson (Join-Path $d 'state.json')).message -eq 'updated') 'atomic state update';$raw=Join-Path $d 'test.jsonl.partial';[IO.File]::WriteAllText($raw,'test');$dest=Join-Path $d 'test.jsonl.gz';Compress-RecordFile $raw $dest;Check ((Test-Path $dest) -and !(Test-Path $raw)) 'verified gzip compression';try{[void](Get-BdbCampaignPath $folder '..\outside');throw 'Traversal accepted'}catch{Check ($_.Exception.Message -like '*Invalid campaign ID*') 'path traversal rejected'}
}finally{Remove-Item -LiteralPath $folder -Recurse -Force}
Write-Host 'Host tests passed. No GPU workload was launched.'
