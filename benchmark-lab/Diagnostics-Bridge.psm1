# D1 storage/journal integration in the single resident campaign worker.
# The Python reference collector is separately tested; never spawn it as another worker.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$settings=(Get-Content -LiteralPath (Join-Path $root 'diagnostics-package/examples/diagnostics-settings.json') -Raw | ConvertFrom-Json).diagnostics
$script:Limits=@{
  CampaignDefault=[long]$settings.campaign_quota_mib*1MB
  RootLimit=[long]$settings.all_diagnostics_quota_mib*1MB
  FreeReserve=[long]$settings.minimum_disk_reserve_mib*1MB
  Journal=[long]$settings.mandatory_event_journal_kib*1KB
  Event=[long]$settings.maximum_event_kib*1KB
}
function Get-BdbDiagnosticLimits { $script:Limits.Clone() }
function Get-BdbFailureCode([string]$Message) {
    switch -Regex ($Message) {
      'missing dependency|0xC0000135' {return 'BUILD_INCOMPATIBLE'}
      'cudaErrorDeviceLost|device (has been )?lost' {return 'GPU_DEVICE_LOST'}
      'illegal memory access|cudaErrorIllegalAddress' {return 'GPU_ILLEGAL_ACCESS'}
      'driver (has )?reset|DXGI_ERROR_DEVICE_REMOVED' {return 'GPU_DRIVER_RESET'}
      'CUDA error:\s*out of memory' {return 'MEM_VRAM_OOM'}
      'HTTP task timeout' {return 'HTTP_TIMEOUT'}
      'BDB_DIAG_EVIDENCE' {return 'LOG_WRITE_FAILED'}
      'process cleanup failed' {return 'PROCESS_CLEANUP_FAILED'}
      'free space' {return 'DISK_SPACE_LOW'}
      'BDB_QUOTA' {return 'DISK_BUDGET_EXCEEDED'}
      'BDB_STOP_REQUESTED|BDB_DEADLINE' {return 'INTERRUPTED'}
      default {return 'UNKNOWN_FAILURE'}
    }
}
function Get-BdbNativeFailure([AllowEmptyString()][string]$Text){
    # Child.Diagnostics labels streams separately. Only the structured stderr
    # diagnostic is accepted; graph markers and model output cannot become failure evidence.
    foreach($line in $Text.Split("`n")){
        $match=[regex]::Match($line.TrimEnd("`r"),'^\S+ stderr BONSAI_DIAG_V1 (\{.{1,14000}\})$')
        if(!$match.Success){continue}
        try{
            $payload=$match.Groups[1].Value
            [BonsaiBenchmark.JsonGuard]::Check($payload)
            $v=ConvertFrom-Json -InputObject $payload
            if($v.schema_version -ne 1 -or $v.severity -cnotin @('ERROR','FATAL') -or $v.code -cnotin @('TENSOR_ALIAS_INVALID','GRAPH_EXEC_FAILED','GPU_DEVICE_LOST')){continue}
            if($v.data -isnot [pscustomobject]){continue}
            return $v
        } catch {continue}
    }
}
function Write-BdbCriticalEvent([string]$Directory,[string]$Code,[string]$Stage,[AllowEmptyString()][string]$Message,[string]$Queue,[string]$Run,[string]$Request='',[AllowNull()]$Native=$null) {
    try {
        $messageLimit=[Math]::Min(1200,$Message.Length)
        $data=[ordered]@{schema_version=1;utc=[DateTime]::UtcNow.ToString('o');code=$Code;phase=$Stage;queue_id=$Queue;run_id=$Run;request_id=$Request;message=$Message.Substring(0,$messageLimit);observed_native=$Native;cause_status='unverified'}
        $bytes=[Text.UTF8Encoding]::new($false).GetBytes((ConvertTo-Json -InputObject $data -Depth 12 -Compress)+"`n")
        if($bytes.Length -gt $script:Limits.Event){throw 'Event envelope exhausted'}
        $path=Join-Path $Directory 'critical.jsonl'
        Assert-LabPath $Directory
        if(Test-Path -LiteralPath $path){Assert-LabPath $path}
        $f=[IO.File]::Open($path,[IO.FileMode]::Append,[IO.FileAccess]::Write,[IO.FileShare]::Read)
        try {
            if($f.Length+$bytes.Length -gt $script:Limits.Journal){throw 'Mandatory journal full'}
            $f.Write($bytes,0,$bytes.Length)
            $f.Flush($true)
        } finally { $f.Dispose() }
    } catch {throw ('BDB_DIAG_EVIDENCE: '+$_.Exception.Message)}
}
Export-ModuleMember -Function Get-BdbDiagnosticLimits,Get-BdbFailureCode,Get-BdbNativeFailure,Write-BdbCriticalEvent
