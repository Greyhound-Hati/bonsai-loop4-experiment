# Dot-source in the dedicated worker or UI. UI/test import is pure resolver only.
function Import-BdbRuntime([string]$RuntimeRoot,[switch]$Preview){
    if($Preview){
        $repository=Split-Path -Parent $PSScriptRoot
        # Both preview and worker use the canonical resolver (never the old test fixture).
        if(Test-Path -LiteralPath (Join-Path $repository 'windows/Lab.psm1')){
            Import-Module (Join-Path $repository 'windows/Lab.psm1') -Global -Force
            Import-Module (Join-Path $repository 'windows/Benchmark-Recorder.psm1') -Global -Force
            return
        }
        $RuntimeRoot=$repository
    }
    if(([IO.Path]::GetFullPath($RuntimeRoot)).TrimEnd('\') -ne 'F:\Bonsai-Loop4\v0.2.0'){throw 'Only the isolated v0.2.0 runtime is supported'}
    function CheckPath([string]$p){$i=Get-Item -LiteralPath $p -Force;while($null -ne $i){if($i.Attributes -band [IO.FileAttributes]::ReparsePoint){throw "Reparse point refused: $p"};if($i -is [IO.FileInfo]){$i=$i.Directory}else{$i=$i.Parent}}}
    $mp=Join-Path $RuntimeRoot 'SHA256SUMS.json';CheckPath $mp;$manifest=Get-Content -LiteralPath $mp -Raw|ConvertFrom-Json
    foreach($name in @('Lab.psm1','LabSupport.cs','Benchmark-Recorder.psm1','Check-Package.ps1')){
        $f=Join-Path $RuntimeRoot $name;CheckPath $f;$entries=@($manifest|Where-Object{$_.path -ceq $name});if($entries.Count -ne 1 -or (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ne $entries[0].sha256){throw "Unverified runtime module: $name"}
    }
    Import-Module (Join-Path $RuntimeRoot 'Lab.psm1') -Global -Force
    Import-Module (Join-Path $RuntimeRoot 'Benchmark-Recorder.psm1') -Global -Force
}
