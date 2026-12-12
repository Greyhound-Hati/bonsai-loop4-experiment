# Local-only append-only evidence recorder. No inference or background compression.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$script:Utf8=[Text.UTF8Encoding]::new($false)
function Write-RecordJson([string]$Path,$Object) {
    $text=ConvertTo-Json -InputObject $Object -Depth 30 -Compress
    [IO.File]::AppendAllText($Path,$text+"`n",$script:Utf8)
}
function Save-RecordJson([string]$Path,$Object) {
    $tmp=$Path+'.tmp';$text=ConvertTo-Json -InputObject $Object -Depth 30
    [IO.File]::WriteAllText($tmp,$text,$script:Utf8)
    if([IO.File]::Exists($Path)){[IO.File]::Replace($tmp,$Path,[NullString]::Value)}else{[IO.File]::Move($tmp,$Path)}
}
function New-RecordId([string]$Prefix) { $Prefix+'-'+[DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8) }
function Get-RecordValue($Object,[string]$Name){if($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name]){$Object.$Name}}
function Get-RecordBytes([string]$Folder){
    # Windows PowerShell 5.1 returns no Measure-Object property result for an empty pipeline.
    [long]$bytes=0
    Assert-LabPath $Folder
    foreach($f in Get-ChildItem -LiteralPath $Folder -File -Recurse -Force){ $bytes += [long]$f.Length }
    return $bytes
}
function Assert-RecordQuota($Recorder,[long]$Reserve=0) {
    # Account for raw+archive temporary coexistence. No automatic deletion.
    $used=Get-RecordBytes $Recorder.Campaign
    $free=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($Recorder.Campaign)).AvailableFreeSpace
    if($used+$Reserve -gt $Recorder.Budget -or $free-$Reserve -lt 2GB){throw "Logging quota/free-space guard: used $used, reserve $Reserve, limit $($Recorder.Budget), free $free"}
}
function New-Recorder([string]$Campaign,[string]$ProfileName,$Resolved,$Manifest,[long]$Budget) {
    $id=New-RecordId 'run';$path=Join-Path $Campaign $id
    New-Item -ItemType Directory -Path $path | Out-Null
    $r=[pscustomobject]@{Campaign=$Campaign;Path=$path;Id=$id;Budget=$Budget;Manifest=$Manifest;Mode=$Resolved.Profile.logging.mode;TranscriptPolicy=$Resolved.Profile.logging.transcripts;DiagnosticBytes=([long]$Resolved.Profile.logging.diagnostic_budget_mib*1MB);Interval=$Resolved.Profile.logging.gpu_sample_seconds;LastSample=[DateTime]::MinValue;LastFlush=[DateTime]::UtcNow;GpuRows=[Collections.Generic.List[string]]::new();GpuCount=0;GpuDropped=0;PeakUsed=$null;MinFree=$null;PeakTemp=$null;Completed=0;Failed=0;Expected=0;OffDecode=[Collections.Generic.List[double]]::new();OffPrompt=[Collections.Generic.List[double]]::new();OffWall=[Collections.Generic.List[double]]::new()}
    $Manifest.run_id=$id;$Manifest.status='running';$Manifest.started_utc=[DateTime]::UtcNow.ToString('o');$Manifest.ended_utc=$null
    Assert-RecordQuota $r (1MB+$r.DiagnosticBytes);Save-RecordJson (Join-Path $path 'manifest.json') $Manifest
    Write-RecordJson (Join-Path $Campaign 'index.jsonl') ([ordered]@{run_id=$id;profile=$ProfileName;status='running';utc=$Manifest.started_utc})
    if($r.Mode -ne 'off'){[IO.File]::WriteAllText((Join-Path $path 'gpu.csv'),"sample_utc,device_timestamp,memory_used_mib,memory_free_mib,temperature_c,gpu_util_percent,power_w,clock_sm_mhz,clock_mem_mhz`n",$script:Utf8)}
    $r
}
function Flush-RecordGpu($Recorder) {
    if($Recorder.GpuRows.Count -eq 0){return}
    $text=($Recorder.GpuRows -join "`n")+"`n"
    # Reserve bounded diagnostics; exact bytes written are checked.
    Assert-RecordQuota $Recorder ($Recorder.DiagnosticBytes+$script:Utf8.GetByteCount($text)+64KB)
    [IO.File]::AppendAllText((Join-Path $Recorder.Path 'gpu.csv'),$text,$script:Utf8)
    $Recorder.GpuRows.Clear();$Recorder.LastFlush=[DateTime]::UtcNow
}
function Collect-RecordGpu($Recorder,$Session) {
    $samples=$Session.Gpu.Drain();$Recorder.GpuDropped=$Session.Gpu.SampleDrops
    foreach($s in $samples){
        if($null -eq $Recorder.PeakUsed -or $s.used -gt $Recorder.PeakUsed){$Recorder.PeakUsed=$s.used};if($null -eq $Recorder.MinFree -or $s.free -lt $Recorder.MinFree){$Recorder.MinFree=$s.free};if($null -eq $Recorder.PeakTemp -or $s.temp -gt $Recorder.PeakTemp){$Recorder.PeakTemp=$s.temp}
        $stamp=[DateTime]::Parse($s.utc).ToUniversalTime()
        if($Recorder.Mode -ne 'off' -and ($stamp-$Recorder.LastSample).TotalSeconds -ge ($Recorder.Interval-0.1)){$Recorder.GpuRows.Add($s.utc+','+$s.line);$Recorder.GpuCount++;$Recorder.LastSample=$stamp}
    }
    if($Recorder.GpuRows.Count -ge 5 -or ([DateTime]::UtcNow-$Recorder.LastFlush).TotalSeconds -ge 10){Flush-RecordGpu $Recorder}
}
function Save-RecordRequest($Recorder,$Row,[string]$RawResponse) {
    if($Recorder.Mode -eq 'off'){if($Row.status -eq 'ok'){$Recorder.Completed++;if($Row.phase -eq 'measured'){if($null -ne $Row.decode_tps){$Recorder.OffDecode.Add([double]$Row.decode_tps)};if($null -ne $Row.prompt_tps){$Recorder.OffPrompt.Add([double]$Row.prompt_tps)};if($null -ne $Row.duration_ms){$Recorder.OffWall.Add([double]$Row.duration_ms)}}}else{$Recorder.Failed++};return}
    $wantText=($Recorder.Mode -in @('standard','diagnostic')) -and ($Recorder.TranscriptPolicy -eq 'benchmark' -or ($Recorder.TranscriptPolicy -eq 'failures' -and ($Row.status -ne 'ok' -or $Row.correct -eq $false)))
    $Row.transcript_ref=$null
    $rawPath=Join-Path $Recorder.Path 'transcripts.jsonl.partial'
    if($wantText -and $RawResponse){
        $rec=[ordered]@{schema_version=1;request_id=$Row.request_id;test_id=$Row.test_id;response_json=$RawResponse;output_sha256=$Row.output_sha256}
        $line=ConvertTo-Json -InputObject $rec -Depth 10 -Compress
        $existing=if(Test-Path -LiteralPath $rawPath){(Get-Item -LiteralPath $rawPath).Length}else{0}
        # Reserve archive headroom for incompressible data too.
        $bytes=$script:Utf8.GetByteCount($line)+1
        Assert-RecordQuota $Recorder (2*$bytes+$existing+($existing+$bytes)/100+1MB+$Recorder.DiagnosticBytes)
        Write-RecordJson $rawPath $rec
        $Row.transcript_ref='transcripts.jsonl.gz#'+$Row.request_id
    }
    $encoded=ConvertTo-Json -InputObject $Row -Depth 20 -Compress
    Assert-RecordQuota $Recorder ($script:Utf8.GetByteCount($encoded)+$Recorder.DiagnosticBytes+64KB)
    Write-RecordJson (Join-Path $Recorder.Path 'requests.jsonl') $Row
    if($Row.status -eq 'ok'){$Recorder.Completed++}else{$Recorder.Failed++}
}
function Compress-RecordFile([string]$Raw,[string]$Final) {
    if(-not(Test-Path -LiteralPath $Raw)){return}
    $temp=$Final+'.tmp';if(Test-Path -LiteralPath $temp){throw 'Compression temporary file already exists'}
    $src=[IO.File]::OpenRead($Raw);$dst=$null;$gz=$null
    try{$dst=[IO.File]::Open($temp,[IO.FileMode]::CreateNew);$gz=[IO.Compression.GZipStream]::new($dst,[IO.Compression.CompressionLevel]::Fastest);$src.CopyTo($gz)}finally{if($gz){$gz.Dispose()};if($dst){$dst.Dispose()};$src.Dispose()}
    $f=[IO.File]::OpenRead($temp);$dec=$null;$hash=[Security.Cryptography.SHA256]::Create()
    try{$dec=[IO.Compression.GZipStream]::new($f,[IO.Compression.CompressionMode]::Decompress);$decoded=([BitConverter]::ToString($hash.ComputeHash($dec))).Replace('-','')}finally{if($dec){$dec.Dispose()};$f.Dispose();$hash.Dispose()}
    if($decoded -ne (Get-FileHash -LiteralPath $Raw -Algorithm SHA256).Hash){throw 'Compression verification failed; original preserved'}
    [IO.File]::Move($temp,$Final);[IO.File]::Delete($Raw)
}
function Get-RecordMedian($Values){$a=@($Values|Sort-Object);if($a.Count){$i=[int][Math]::Floor($a.Count/2);if($a.Count%2){[double]$a[$i]}else{([double]$a[$i-1]+[double]$a[$i])/2}}}
function Complete-Recorder($Recorder,[string]$Status,[string]$ErrorText,[string]$Diagnostics) {
    # Keep raw partial data on failures, never remove unverified evidence.
    try{
        Flush-RecordGpu $Recorder
        if($Recorder.Mode -in @('standard','diagnostic') -or $Status -ne 'complete'){
            Assert-RecordQuota $Recorder ($script:Utf8.GetByteCount($Diagnostics)+64KB)
            [IO.File]::WriteAllText((Join-Path $Recorder.Path 'diagnostics.log'),$Diagnostics,$script:Utf8)
        }
        if($Status -eq 'complete'){
            $diag=Join-Path $Recorder.Path 'diagnostics.log';if(Test-Path -LiteralPath $diag){$dl=(Get-Item -LiteralPath $diag).Length;Assert-RecordQuota $Recorder ($dl+64KB);Compress-RecordFile $diag (Join-Path $Recorder.Path 'diagnostics.log.gz')}
            $raw=Join-Path $Recorder.Path 'transcripts.jsonl.partial'
            if(Test-Path -LiteralPath $raw){$len=(Get-Item -LiteralPath $raw).Length;Assert-RecordQuota $Recorder ($len+[long]($len/100)+64KB);Compress-RecordFile $raw (Join-Path $Recorder.Path 'transcripts.jsonl.gz')}
        }
    }catch{$Status='incomplete';$ErrorText+='; recorder finalization: '+$_.Exception.Message}
    $summary=[ordered]@{schema_version=1;run_id=$Recorder.Id;status=$Status;expected=$Recorder.Expected;successful=$Recorder.Completed;failed=$Recorder.Failed;gpu_samples=$Recorder.GpuCount;gpu_samples_dropped=$Recorder.GpuDropped;sampled_peak_vram_mib=$Recorder.PeakUsed;sampled_min_free_mib=$Recorder.MinFree;sampled_peak_temperature_c=$Recorder.PeakTemp;error=$ErrorText;off_median_decode_tps=(Get-RecordMedian $Recorder.OffDecode);off_median_prompt_tps=(Get-RecordMedian $Recorder.OffPrompt);off_median_duration_ms=(Get-RecordMedian $Recorder.OffWall);bytes=(Get-RecordBytes $Recorder.Path)}
    try{Write-RecordJson (Join-Path $Recorder.Path 'events.jsonl') ([ordered]@{event='run_finished';status=$Status;error=$ErrorText;utc=[DateTime]::UtcNow.ToString('o')})}catch{Write-Warning ('Could not save final event: '+$_.Exception.Message);$Status='incomplete';$summary.status=$Status}
    $Recorder.Manifest.status=$Status;$Recorder.Manifest.ended_utc=[DateTime]::UtcNow.ToString('o')
    try{Save-RecordJson (Join-Path $Recorder.Path 'summary.json') $summary;Save-RecordJson (Join-Path $Recorder.Path 'manifest.json') $Recorder.Manifest;Write-RecordJson (Join-Path $Recorder.Campaign 'index.jsonl') ([ordered]@{run_id=$Recorder.Id;status=$Status;utc=$Recorder.Manifest.ended_utc})}catch{Write-Warning ('Could not finalize recorder: '+$_.Exception.Message);throw}
    if($Status -ne 'complete'){throw "Incomplete run $($Recorder.Id): $ErrorText"}
    $summary
}
Export-ModuleMember -Function *-Record*,New-Recorder,Complete-Recorder
