Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$script:VersionRoot = $PSScriptRoot
$script:Root = Split-Path -Parent $PSScriptRoot
$script:Port = 18081
$script:Utf8 = [Text.UTF8Encoding]::new($false)
if (-not ('BonsaiLab.JsonGuard' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'LabSupport.cs') }
Add-Type -AssemblyName System.Net.Http
function Assert-LabPath([string]$Path) {
    $i=Get-Item -LiteralPath $Path -Force
    while ($null -ne $i) {
        if (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Reparse point refused: $($i.FullName)" }
        if ($i -is [IO.FileInfo]) { $i=$i.Directory } else { $i=$i.Parent }
    }
}
function Read-LabJson([string]$Path) {
    Assert-LabPath $Path
    if ((Get-Item -LiteralPath $Path).Length -gt 4MB) { throw 'JSON file exceeds parser envelope (4 MiB)' }
    $raw=[IO.File]::ReadAllText($Path)
    [BonsaiLab.JsonGuard]::Check($raw)
    ConvertFrom-Json -InputObject $raw
}
function Get-LabHash([string]$Text) {
    $h=[Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($h.ComputeHash($script:Utf8.GetBytes($Text)))).Replace('-','').ToLowerInvariant() } finally { $h.Dispose() }
}
function Assert-Keys($Obj,[string[]]$Keys,[string]$Where) {
    if ($Obj -isnot [pscustomobject]) { throw "$Where must be an object" }
    foreach($k in $Keys) { if($null -eq $Obj.PSObject.Properties[$k]) { throw "$Where missing $k" } }
    foreach($k in $Obj.PSObject.Properties.Name) { if($Keys -cnotcontains $k) { throw "$Where unexpected $k" } }
}
function Assert-Int($Value,[long]$Min,[long]$Max,[string]$Name) {
    if (($Value -isnot [int] -and $Value -isnot [long]) -or $Value -lt $Min -or $Value -gt $Max) { throw "$Name must be integer $Min..$Max" }
}
function Assert-Num($Value,[double]$Min,[double]$Max,[string]$Name) {
    if (($Value -isnot [int] -and $Value -isnot [long] -and $Value -isnot [double] -and $Value -isnot [decimal]) -or [double]::IsNaN($Value) -or [double]::IsInfinity($Value) -or $Value -lt $Min -or $Value -gt $Max) { throw "$Name must be finite number $Min..$Max" }
}
function Assert-Choice($Value,[string[]]$Choices,[string]$Name) { if($Value -isnot [string] -or $Choices -cnotcontains $Value){throw "$Name invalid"} }
function Get-LabProfile([string]$Name) {
    if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]*(\.json)?$') { throw 'Use a profile name, not a path' }
    if (-not $Name.EndsWith('.json')) { $Name += '.json' }
    $path=Join-Path (Join-Path $script:Root 'profiles') $Name
    if (-not (Test-Path -LiteralPath $path)) { $path=Join-Path (Join-Path $script:VersionRoot 'profiles') $Name }
    $p=Read-LabJson $path
    $resolved=Resolve-LabProfile $p
    $resolved | Add-Member -NotePropertyName Name -NotePropertyValue $Name
    $resolved
}
function Resolve-LabProfile($p) {
    Assert-Keys $p @('schema_version','binary','loops','runtime','cuda','speculation','reasoning','generation','logging') 'profile'
    Assert-Int $p.schema_version 1 1 'schema_version'; Assert-Choice $p.binary @('baseline','lab') 'binary'
    if ($p.loops -isnot [array]) { throw 'loops must be array' }
    $depth=64; $next=0; $parts=@();$att=16;$rec=48
    foreach($l in @($p.loops | Sort-Object first)) {
        Assert-Keys $l @('first','last','passes','mode','strengths','hidden_contrast') 'loop'
        Assert-Int $l.first 0 63 'first'; Assert-Int $l.last $l.first 63 'last'; Assert-Int $l.passes 2 512 'passes'
        Assert-Choice $l.mode @('residual','euler') 'mode'; Assert-Num $l.hidden_contrast 0 1 'hidden_contrast'
        if ($l.first -lt $next -or $l.strengths -isnot [array] -or $l.strengths.Count -ne $l.passes) { throw 'Overlapping loop or missing strengths' }
        $depth += ($l.last-$l.first+1)*($l.passes-1); if($depth -gt 512){throw 'Logical depth exceeds 512'}
        foreach($v in $l.strengths){Assert-Num $v 0 1 'strength'}
        if($l.mode -eq 'residual' -and $l.strengths[0] -ne 1){throw 'First residual strength must equal 1'}
        for($i=$l.first;$i -le $l.last;$i++){if($i%4 -eq 3){$att+=$l.passes-1}else{$rec+=$l.passes-1}}
        $str=($l.strengths | ForEach-Object {([double]$_).ToString('R',[Globalization.CultureInfo]::InvariantCulture)}) -join ','
        $co=([double]$l.hidden_contrast).ToString('R',[Globalization.CultureInfo]::InvariantCulture)
        $letter=if($l.mode -eq 'residual'){'R'}else{'E'}
        $parts+=('{0}:{1}:{2}:{3}:{4}' -f $l.first,$l.last,$letter,$str,$co);$next=$l.last+1
    }
    if($p.binary -eq 'baseline' -and $parts.Count){throw 'Stock baseline does not support loops'}
    $r=$p.runtime; Assert-Keys $r @('context','batch','ubatch','slots','flash_attention','cache_k','cache_v','ram_cache_mib','checkpoints','checkpoint_min_step','checkpoint_every_tokens') 'runtime'
    Assert-Int $r.context 256 2147483647 'context'; Assert-Int $r.batch 1 $r.context 'batch'; Assert-Int $r.ubatch 1 ([Math]::Min([long]$r.batch,107374182)) 'ubatch'; Assert-Int $r.slots 1 1 'slots'
    Assert-Choice $r.flash_attention @('auto','on','off') 'flash_attention';Assert-Choice $r.cache_k @('f16','q8_0','q4_0') 'cache_k';Assert-Choice $r.cache_v @('f16','q8_0','q4_0') 'cache_v'
    if($r.cache_k -ne $r.cache_v -or ($r.cache_k -ne 'f16' -and $r.flash_attention -ne 'on')) {throw 'Use matched caches and flash attention on for quantised caches'}
    Assert-Int $r.ram_cache_mib 0 2147483647 'ram_cache_mib';Assert-Int $r.checkpoints 0 2147483647 'checkpoints';Assert-Int $r.checkpoint_min_step 0 $r.context 'checkpoint_min_step';Assert-Int $r.checkpoint_every_tokens 0 $r.context 'checkpoint_every_tokens'
    $c=$p.cuda;Assert-Keys $c @('prefill_opt','graph_opt','batch_invariant','gdn_l8p','ptq1_j128','fwht_mmq','fwht_mmq_glu','gdn_fusion','gdn_gather_fusion','fwht_fusion','norm_fwht_fusion') 'cuda'
    if($c.batch_invariant -isnot [bool]){throw 'batch_invariant must be boolean'}
    $envMap=[System.Collections.Generic.Dictionary[string,string]]::new()
    foreach($key in $c.PSObject.Properties.Name){if($key -eq 'batch_invariant'){continue};Assert-Choice $c.$key @('auto','on','off') $key;if($c.$key -ne 'auto'){$envMap['GGML_CUDA_'+$key.ToUpperInvariant()]=if($c.$key -eq 'on'){'1'}else{'0'}}}
    if($c.batch_invariant){$envMap['GGML_CUDA_BATCH_INVARIANT']='1'}
    if($parts.Count){$envMap['BONSAI_LOOP_PLAN']=$parts -join ';'}
    $s=$p.speculation;Assert-Keys $s @('type','match','min_draft','max_draft') 'speculation';Assert-Choice $s.type @('none','ngram-simple','ngram-mod') 'speculation.type'
    Assert-Int $s.match 1 1024 'match';Assert-Int $s.min_draft 1 1024 'min_draft';Assert-Int $s.max_draft $s.min_draft 1024 'max_draft'
    if($parts.Count -and $s.type -ne 'none'){throw 'Speculation with loops is disabled pending rollback validation'}
    $q=$p.reasoning;Assert-Keys $q @('budget','prompt_profile') 'reasoning';Assert-Int $q.budget -1 2147483647 'reasoning.budget';Assert-Choice $q.prompt_profile @('original','evidence-first') 'prompt_profile'
    $g=$p.generation;Assert-Keys $g @('max_tokens','temperature','seed') 'generation';Assert-Int $g.max_tokens 1 ($r.context-1) 'max_tokens';Assert-Num $g.temperature 0 2 'temperature';Assert-Int $g.seed 0 2147483647 'seed';if($q.budget -ge $g.max_tokens){throw 'Reasoning budget must leave final-answer headroom'}
    $log=$p.logging;Assert-Keys $log @('mode','gpu_sample_seconds','transcripts','campaign_budget_mib','diagnostic_budget_mib') 'logging';Assert-Choice $log.mode @('off','metrics','standard','diagnostic') 'logging.mode';Assert-Choice $log.transcripts @('none','failures','benchmark') 'logging.transcripts';Assert-Int $log.gpu_sample_seconds 2 3600 'gpu_sample_seconds';Assert-Int $log.campaign_budget_mib 64 2147483647 'campaign_budget_mib';Assert-Int $log.diagnostic_budget_mib 1 64 'diagnostic_budget_mib'
    $argv=@('-ngl','999','-c',"$($r.context)",'-b',"$($r.batch)",'-ub',"$($r.ubatch)",'-np','1','-n',"$($g.max_tokens)",'--fit','off','--spec-type',$s.type,'--offline','--jinja','--host','127.0.0.1','--port',"$script:Port",'-fa',$r.flash_attention,'-ctk',$r.cache_k,'-ctv',$r.cache_v,'--cache-ram',"$($r.ram_cache_mib)",'--ctx-checkpoints',"$($r.checkpoints)",'--checkpoint-min-step',"$($r.checkpoint_min_step)",'--checkpoint-every-nt',"$($r.checkpoint_every_tokens)",'--reasoning-budget',"$($q.budget)",'--no-context-shift','--metrics','--log-verbosity',$(if($log.mode -eq 'diagnostic'){'4'}else{'3'}))
    if($s.type -eq 'ngram-mod'){$argv+=@('--spec-ngram-mod-n-match',"$($s.match)",'--spec-ngram-mod-n-min',"$($s.min_draft)",'--spec-ngram-mod-n-max',"$($s.max_draft)")}
    if($s.type -eq 'ngram-simple'){$argv+=@('--spec-ngram-simple-size-n',"$($s.match)",'--spec-ngram-simple-size-m',"$($s.max_draft)",'--spec-draft-n-max',"$($s.max_draft)")}
    $canonical=ConvertTo-Json -InputObject $p -Depth 20 -Compress
    [pscustomobject]@{Profile=$p;Hash=(Get-LabHash $canonical);Args=[string[]]$argv;Env=$envMap;Depth=$depth;Attention=$att;Recurrent=$rec}
}
function Assert-LabIdle {
    if (@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue).Count) { throw 'Another llama-server is active. Close it yourself; nothing stopped.' }
    if (@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object Port -eq $script:Port).Count) {throw 'Port occupied'}
}
function Confirm-LabPackage {
    if(([IO.Path]::GetFullPath($script:VersionRoot)).TrimEnd('\') -ne 'F:\Bonsai-Loop4\v0.2.0'){throw 'Extract release into F:\Bonsai-Loop4\v0.2.0'}
    & (Join-Path $script:VersionRoot 'Check-Package.ps1') | Out-Host
    $Root=$script:Root
$Model = Join-Path $Root 'models/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf'
# Check-Package defines its function in script scope; define a local path check for the model.
$i = Get-Item -LiteralPath $Model -Force
while ($null -ne $i) {
    if (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Model path contains a reparse point' }
    if ($i -is [IO.FileInfo]) { $i = $i.Directory } else { $i = $i.Parent }
}
if ((Get-FileHash -LiteralPath $Model -Algorithm SHA256).Hash -ne '929560ec9d37cf3cadd4b00cc87b51c570082a628dd830b4692dc0b2ed18dbbe') { throw 'Model hash mismatch. Use the pinned original non-MTP GGUF.' }
# Verify the CUDA extraction against the verified vendor ZIP before using any DLLs.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$CudaZip = Join-Path $Root 'cudart-llama-bin-win-cuda-13.3-x64.zip'
$CudaDir = Join-Path $Root 'cuda'
if (-not (Test-Path -LiteralPath $CudaDir -PathType Container)) { throw 'Extract the verified CUDA ZIP into the new cuda subfolder first' }
$Archive = [IO.Compression.ZipFile]::OpenRead($CudaZip)
$Expected = @{}
try {
    foreach ($Entry in $Archive.Entries) {
        if ($Entry.Name -notlike '*.dll') { continue }
        $Rel = $Entry.FullName.Replace('\','/')
        if ($Rel -notmatch '^[A-Za-z0-9._/-]+$' -or $Rel.StartsWith('/') -or ($Rel -split '/') -contains '..') { throw 'Unsafe DLL archive entry' }
        $Target = Join-Path $CudaDir $Rel
        $f = Get-Item -LiteralPath $Target -Force
        $j = $f
        while ($null -ne $j) {
            if (($j.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'CUDA path contains a reparse point' }
            if ($j -is [IO.FileInfo]) { $j = $j.Directory } else { $j = $j.Parent }
        }
        $Stream = $Entry.Open()
        $Hasher = [Security.Cryptography.SHA256]::Create()
        try { $Hash = ([BitConverter]::ToString($Hasher.ComputeHash($Stream))).Replace('-','') } finally { $Hasher.Dispose(); $Stream.Dispose() }
        if ((Get-FileHash -LiteralPath $Target -Algorithm SHA256).Hash -ne $Hash) { throw "CUDA DLL hash mismatch: $Rel" }
        $Expected[$f.FullName] = $true
    }
} finally { $Archive.Dispose() }
$Dlls = @(Get-ChildItem -LiteralPath $CudaDir -Recurse -File -Filter '*.dll')
if (-not $Dlls.Count -or $Dlls.Count -ne $Expected.Count) { throw 'Unexpected CUDA DLL count' }
foreach ($f in $Dlls) { if (-not $Expected.ContainsKey($f.FullName)) { throw "Unexpected CUDA DLL: $($f.Name)" } }
$Dirs = @($Dlls | ForEach-Object DirectoryName | Sort-Object -Unique)
if ($Dirs.Count -ne 1 -or -not @($Dlls | Where-Object Name -like 'cudart64*.dll').Count) { throw 'Expected a single directory with CUDA runtime DLLs' }
    [pscustomobject]@{Model=$Model;Cuda=$Dirs[0];ManifestHash=(Get-FileHash -LiteralPath (Join-Path $script:VersionRoot 'SHA256SUMS.json') -Algorithm SHA256).Hash.ToLowerInvariant();ModelHash='929560ec9d37cf3cadd4b00cc87b51c570082a628dd830b4692dc0b2ed18dbbe'}
}
function New-LabHttp {
    $handler=[Net.Http.HttpClientHandler]::new();$handler.UseProxy=$false;$handler.AllowAutoRedirect=$false
    $client=[Net.Http.HttpClient]::new($handler);$client.BaseAddress=[Uri]"http://127.0.0.1:$script:Port/";$client.Timeout=[TimeSpan]::FromMinutes(30);$client.MaxResponseContentBufferSize=16MB
    return ,$client
}
function Start-LabChild($Resolved,$Verified) {
    Assert-LabIdle
    $conflicts=@(Get-ChildItem Env: | Where-Object Name -match '^(LLAMA_|GGML_|CUDA_|CUBLAS_|PRISM_|BONSAI_)');if($conflicts.Count){throw ('Inherited runtime settings refused: '+($conflicts.Name -join ', '))}
    $smi=(Get-Command nvidia-smi.exe -CommandType Application).Source
    $rows=@(& $smi --query-gpu=name,memory.free,temperature.gpu --format=csv,noheader,nounits);if($LASTEXITCODE -ne 0 -or $rows.Count -ne 1){throw 'Expected one readable GPU'}
    $parts=$rows[0] -split ',' | ForEach-Object {$_.Trim()};if($parts.Count -ne 3 -or $parts[0] -ne 'NVIDIA GeForce RTX 3070' -or [int]$parts[1] -lt 7100 -or [int]$parts[2] -ge 80){throw "GPU launch guard refused: $($rows[0])"}
    # Conservative screening approximation: whole GGUF file + KV geometry + recurrent state + guard.
    # Not a measured allocation; actual buffers/alignment must be checked from server log.
    $cacheBytesPerElement=switch($Resolved.Profile.runtime.cache_k){'f16'{2.0};'q8_0'{34.0/32};'q4_0'{18.0/32}}
    $kvMiB=([double]$Resolved.Profile.runtime.context*$Resolved.Attention*2*4*256*$cacheBytesPerElement)/1MB
    $estimate=(Get-Item -LiteralPath $Verified.Model).Length/1MB+$kvMiB+$Resolved.Recurrent*3+400
    if($estimate -gt [int]$parts[1]){throw ('Conservative model/state/guard estimate {0:N0} MiB exceeds free {1} MiB; choose a different explicit profile. No automatic adjustment.' -f $estimate,$parts[1])}
    $os=Get-CimInstance Win32_OperatingSystem
    if(($os.FreePhysicalMemory/1024) -lt ($Resolved.Profile.runtime.ram_cache_mib+2048)){throw 'Insufficient free host RAM for configured RAM-cache ceiling plus 2 GiB reserve'}
    $bin=Join-Path $script:VersionRoot $Resolved.Profile.binary;$exe=Join-Path $bin 'llama-server.exe'
    $scratch=Join-Path $script:VersionRoot 'scratch';if(-not(Test-Path -LiteralPath $scratch)){New-Item -ItemType Directory -Path $scratch | Out-Null};Assert-LabPath $scratch
    $envMap=[System.Collections.Generic.Dictionary[string,string]]::new();foreach($k in $Resolved.Env.Keys){$envMap[$k]=$Resolved.Env[$k]}
    $envMap['PATH']="$bin;$($Verified.Cuda);$env:SystemRoot\System32;$env:SystemRoot"
    if($Resolved.Profile.logging.mode -eq 'diagnostic'){$envMap['BONSAI_DIAG_LEVEL']='3'}
    foreach($k in @('LLAMA_CACHE','CUDA_CACHE_PATH','TEMP','TMP')){$envMap[$k]=$scratch}
    $empty=[System.Collections.Generic.Dictionary[string,string]]::new();$gpu=$null;$server=$null;$client=$null
    try {
        $gpu=[BonsaiLab.Child]::new($smi,[string[]]@('--query-gpu=timestamp,memory.used,memory.free,temperature.gpu,utilization.gpu,power.draw,clocks.sm,clocks.mem','--format=csv,noheader,nounits','-l','2'),$scratch,$empty,65536,$true)
        $deadline=[DateTime]::UtcNow.AddSeconds(15);while($null -eq $gpu.Latest){if($gpu.Exited -or [DateTime]::UtcNow -gt $deadline){throw 'GPU sampler unavailable'};Start-Sleep -Milliseconds 100}
        if($gpu.Latest.free -lt 7100 -or $gpu.Latest.temp -ge 80){throw 'GPU launch guard changed during startup'}
        $args2=[string[]](@('-m',$Verified.Model)+$Resolved.Args)
        $server=[BonsaiLab.Child]::new($exe,$args2,$bin,$envMap,([int]$Resolved.Profile.logging.diagnostic_budget_mib*1MB),$false)
        $client=New-LabHttp
        [pscustomobject]@{Server=$server;Gpu=$gpu;Client=$client;Args=$args2;Env=$Resolved.Env;Verified=$Verified;Os=$os;ExeHash=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()}
    } catch {if($client){$client.Dispose()};if($server){$server.Dispose()};if($gpu){$gpu.Dispose()};throw}
}
function Assert-LabSafety($Session) {
    if($Session.Server.Exited){throw "Server exited $($Session.Server.ExitCode)"}
    $g=$Session.Gpu;if($g.Exited -or $null -eq $g.Latest -or ([DateTime]::UtcNow - [DateTime]::Parse($g.Latest.utc).ToUniversalTime()).TotalSeconds -gt 10){throw 'GPU telemetry lost'}
    if($g.Violation){throw $g.Violation}
}
function Wait-LabTask($Session,$Task,[int]$TimeoutSeconds,[scriptblock]$Tick={}) {
    $sw=[Diagnostics.Stopwatch]::StartNew();while(-not $Task.IsCompleted){Assert-LabSafety $Session;& $Tick;if($sw.Elapsed.TotalSeconds -gt $TimeoutSeconds){throw 'HTTP task timeout'};try{[void]$Task.Wait(100)}catch{if(-not $Task.IsCompleted){throw}}};Assert-LabSafety $Session
    $Task.GetAwaiter().GetResult()
}
function Wait-LabReady($Session,[scriptblock]$Tick={}) {
    $deadline=[DateTime]::UtcNow.AddMinutes(10)
    while([DateTime]::UtcNow -lt $deadline){Assert-LabSafety $Session;& $Tick;$resp=$null;$task=$null
        try{$task=$Session.Client.GetAsync('health');$resp=Wait-LabTask $Session $task 10 $Tick;if($resp.IsSuccessStatusCode){return}}catch{Assert-LabSafety $Session;if($null -eq $task -or -not $task.IsFaulted){throw}}finally{if($resp){$resp.Dispose()}}
        Start-Sleep -Milliseconds 500
    };throw 'Server readiness timeout'
}
function Stop-LabChild($Session) {
    if($null -eq $Session){return};try{$Session.Client.Dispose()}finally{try{$Session.Server.Dispose()}finally{$Session.Gpu.Dispose()}}
}
Export-ModuleMember -Function *-Lab*,Assert-Keys,Assert-Int,Assert-Num,Assert-Choice,Resolve-LabProfile
