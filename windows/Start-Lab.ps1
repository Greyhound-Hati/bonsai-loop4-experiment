[CmdletBinding()]
param([string]$Profile='disabled',[switch]$DryRun)
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
Import-Module (Join-Path $PSScriptRoot 'Lab.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Benchmark-Recorder.psm1') -Force
$p=Get-LabProfile $Profile
if($DryRun){$p|ConvertTo-Json -Depth 20;return}
$v=Confirm-LabPackage;$session=$null
try{
    $session=Start-LabChild $p $v
    Wait-LabReady $session
    Write-Host "Profile $($p.Name) ready: http://127.0.0.1:18081 ; Ctrl+C to stop. Local safety monitor active."
    while($true){Assert-LabSafety $session;foreach($s in $session.Gpu.Drain()){Write-Host "GPU $($s.temp) C; free $($s.free) MiB"};Start-Sleep -Milliseconds 500}
}finally{
    if($session){$diag=$session.Server.Diagnostics();Stop-LabChild $session;Write-Host $diag}
}
