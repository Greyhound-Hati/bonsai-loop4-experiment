[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Campaign,[string]$Baseline='reference',[switch]$Export)
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
Import-Module (Join-Path $PSScriptRoot 'Benchmark-Recorder.psm1') -Force
if($Campaign -notmatch '^campaign-[0-9TZ]+-[0-9a-f]{8}$'){throw 'Supply campaign identifier, not arbitrary path'}
$root=Join-Path (Split-Path -Parent $PSScriptRoot) 'results';$path=Join-Path $root $Campaign
if(-not(Test-Path -LiteralPath $path -PathType Container)){throw 'Campaign not found'}
function CheckPath([string]$p){$i=Get-Item -LiteralPath $p -Force;while($i){if($i.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reparse path refused'};if($i -is [IO.FileInfo]){$i=$i.Directory}else{$i=$i.Parent}}}
CheckPath $path
function Median($a){$v=@($a|Where-Object {$null -ne $_}|Sort-Object);if($v.Count){if($v.Count%2){[double]$v[[int][Math]::Floor($v.Count/2)]}else{([double]$v[$v.Count/2-1]+[double]$v[$v.Count/2])/2}}}
$all=@();$pairRows=@();$issues=@()
foreach($d in Get-ChildItem -LiteralPath $path -Directory | Where-Object Name -like 'run-*'){
    CheckPath $d.FullName;$mp=Join-Path $d.FullName 'manifest.json';$rp=Join-Path $d.FullName 'requests.jsonl';$sp=Join-Path $d.FullName 'summary.json'
    if(-not(Test-Path -LiteralPath $mp)){$issues+="$($d.Name): missing manifest";continue};CheckPath $mp
    $m=Get-Content -LiteralPath $mp -Raw|ConvertFrom-Json
    $complete=$m.status -eq 'complete';$rows=@();$seen=@{};$bad=$false
    if(Test-Path -LiteralPath $rp){CheckPath $rp;$lines=[IO.File]::ReadAllLines($rp);for($i=0;$i -lt $lines.Length;$i++){try{$r=ConvertFrom-Json -InputObject $lines[$i];if($r.schema_version -ne 1 -or $r.run_id -ne $m.run_id -or $r.profile_sha256 -ne $m.profile_sha256 -or $seen.ContainsKey($r.request_id)){throw 'Schema/ID mismatch'};$seen[$r.request_id]=$true;if($r.phase -eq 'measured'){$rows+=$r}}catch{$bad=$true;$issues+="$($d.Name): malformed record $($i+1)";break}}}else{$issues+="$($d.Name): no request metrics (off or interrupted)"}
    $good=@($rows|Where-Object status -eq 'ok');$scored=@($good|Where-Object {$null -ne $_.correct});$correct=@($scored|Where-Object correct -eq $true).Count
    $sum=$null;if(Test-Path -LiteralPath $sp){CheckPath $sp;$sum=Get-Content -LiteralPath $sp -Raw|ConvertFrom-Json}
    if($null -eq $sum -or $sum.status -ne 'complete' -or $sum.expected -ne $sum.successful -or $sum.failed -gt 0){$complete=$false}
    if($good.Count -ne $rows.Count -or $bad -or -not $rows.Count){$complete=$false}
    $spec=$m.profile.speculation.type;$score=if($scored.Count){$correct/$scored.Count}else{$null}
    $obj=[pscustomobject]@{run_id=$m.run_id;profile=$m.profile_name;profile_hash=$m.profile_sha256;model_hash=$m.model_sha256;build_hash=$m.binary_sha256;suite=$m.suite;fixture_hash=$m.fixture_sha256;cache=$m.cache_state_requested;speculation=$spec;status=$(if($complete){'complete'}else{'not_rankable'});requests=$good.Count;errors=$rows.Count-$good.Count;scored=$scored.Count;accuracy=$score;median_decode_tps=(Median @($good|ForEach-Object{$_.decode_tps}));median_prompt_tps=(Median @($good|ForEach-Object{$_.prompt_tps}));median_duration_ms=(Median @($good|ForEach-Object{$_.duration_ms}));median_reasoning_chars=(Median @($good|ForEach-Object{$_.reasoning_chars}));peak_vram_mib=(Get-RecordValue $sum 'sampled_peak_vram_mib');gpu_samples=(Get-RecordValue $sum 'gpu_samples');off_median_decode_tps=(Get-RecordValue $sum 'off_median_decode_tps');off_median_prompt_tps=(Get-RecordValue $sum 'off_median_prompt_tps');off_median_duration_ms=(Get-RecordValue $sum 'off_median_duration_ms');bytes=(Get-RecordBytes $d.FullName)}
    $all+=$obj
    if($complete){foreach($r in $good){$pairRows+=[pscustomobject]@{run=$m.run_id;profile=$m.profile_name;group=($m.model_sha256+'|'+$m.fixture_sha256+'|'+$m.cache_state_requested+'|'+$m.profile.runtime.context+'|'+$m.profile.generation.max_tokens+'|'+$m.profile.generation.temperature+'|'+$r.test_id+'|'+$r.seed+'|'+$r.repeat);test=$r.test_id;seed=$r.seed;repeat=$r.repeat;correct=$r.correct;duration_ms=$r.duration_ms;decode_tps=$r.decode_tps}}}
}
$all|Format-Table profile,status,requests,accuracy,median_decode_tps,median_prompt_tps,median_duration_ms,median_reasoning_chars,peak_vram_mib -AutoSize
Write-Host "Campaign bytes: $(Get-RecordBytes $path)";foreach($issue in $issues){Write-Warning $issue}
if($Export){
    # New export files only, no overwrite of evidence. CSVs are derived, not raw records.
    $id=New-RecordId 'comparison';$all|Export-Csv -LiteralPath (Join-Path $path "$id.csv") -NoTypeInformation -Encoding UTF8
    $pairs=@();$baseRows=@($pairRows|Where-Object {$_.profile -eq $Baseline -or $_.profile -eq ($Baseline+'.json')})
    foreach($row in @($pairRows|Where-Object {$_.profile -ne $Baseline -and $_.profile -ne ($Baseline+'.json')})){
        $b=@($baseRows|Where-Object group -eq $row.group);if(-not $b.Count){continue};$bd=Median @($b.duration_ms);$bt=Median @($b.decode_tps)
        $pairs+=[pscustomobject]@{profile=$row.profile;run=$row.run;test=$row.test;repeat=$row.repeat;seed=$row.seed;baseline_samples=$b.Count;baseline_correct_count=@($b|Where-Object correct -eq $true).Count;correct=$row.correct;baseline_duration_ms=$bd;duration_ms=$row.duration_ms;duration_change_pct=$(if($bd -gt 0){100*($row.duration_ms/$bd-1)}else{$null});baseline_decode_tps=$bt;decode_tps=$row.decode_tps}
    }
    if($pairs.Count){$pairs|Export-Csv -LiteralPath (Join-Path $path "$id-pairs.csv") -NoTypeInformation -Encoding UTF8}
    $md=@('# Benchmark comparison','',"Campaign: $Campaign","Reference profile: $Baseline","Total bytes: $(Get-RecordBytes $path)",'','Raw per-run rows and matched case rows are in the adjacent CSVs. Throughput on speculative runs is effective delivered throughput. No significance or winner inferred. Incomplete runs are not rankable.','', '## Run summary','', '| Profile | Status | Requests | Accuracy | Median decode t/s | Median wall ms |','|---|---|---:|---:|---:|---:|')
    foreach($r in $all){$md+="| $($r.profile) | $($r.status) | $($r.requests) | $($r.accuracy) | $($r.median_decode_tps) | $($r.median_duration_ms) |"}
    $md+=@('','## Issues')+@($issues|ForEach-Object{'- '+$_});[IO.File]::WriteAllLines((Join-Path $path "$id.md"),[string[]]$md,[Text.UTF8Encoding]::new($false))
}
