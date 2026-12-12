# Deterministic campaign planning and scoring. No model launch here.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$script:HomeDir=$PSScriptRoot
if(-not ('BonsaiBenchmark.JsonGuard' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot 'BenchmarkJson.cs')}
$script:Utf8=[Text.UTF8Encoding]::new($false)
$script:Categories=@('math','logic','evidence','uncertainty','correction','convergence','code','instructions','tools','data','planning','context')
$script:Suites=@('micro','screening','math','logic','evidence','uncertainty','correction','convergence','code','instructions','tools','data','planning','context','speed','speculation','cache')
function Get-BdbValue($Object,[string]$Name){if($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name]){return $Object.$Name}}
function Copy-BdbJson($Object){ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $Object -Depth 40 -Compress)}
function Convert-BdbJson($Object){ConvertTo-Json -InputObject $Object -Depth 40 -Compress}
function Save-BdbJson([string]$Path,$Object){
    $tmp=$Path+'.tmp-'+[guid]::NewGuid().ToString('N');$bytes=$script:Utf8.GetBytes((ConvertTo-Json -InputObject $Object -Depth 40))
    $f=[IO.File]::Open($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
    # Windows readers may briefly hold the file; preserve the old checkpoint on failure.
    for($attempt=0;$attempt -lt 6;$attempt++){
        try{if([IO.File]::Exists($Path)){[IO.File]::Replace($tmp,$Path,[NullString]::Value)}else{[IO.File]::Move($tmp,$Path)};return}
        catch [IO.IOException]{if($attempt -eq 5){throw};Start-Sleep -Milliseconds (50*($attempt+1))}
    }
}
function Read-BdbText([string]$Path,[long]$MaxBytes=32MB){
    Assert-LabPath $Path
    $f=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete));$reader=$null
    try{if($f.Length -gt $MaxBytes){throw "File exceeds limit: $Path"};$reader=[IO.StreamReader]::new($f,[Text.Encoding]::UTF8);return $reader.ReadToEnd()}finally{if($reader){$reader.Dispose()}else{$f.Dispose()}}
}
function Read-BdbJson([string]$Path,[long]$MaxBytes=32MB){
    $raw=Read-BdbText $Path $MaxBytes;[BonsaiBenchmark.JsonGuard]::Check($raw);ConvertFrom-Json -InputObject $raw
}
function Confirm-BdbKit {
    # PowerShell 5.1 emits ConvertFrom-Json arrays as one pipeline object.
    # Assign it directly before iterating; @() here nests the array and lets
    # PowerShell's member enumeration turn all row hashes into one value.
    $manifest=Read-BdbJson (Join-Path $script:HomeDir 'SHA256SUMS.json')
    $hashes=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach($row in $manifest){
        if($row.path -isnot [string] -or $row.sha256 -isnot [string] -or $row.sha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'Invalid kit manifest row'}
        if($hashes.ContainsKey($row.path)){throw "Duplicate kit manifest path: $($row.path)"}
        $hashes.Add($row.path,$row.sha256)
    }
    # Manifest is integrity evidence, not a publisher signature. Workflows may be relocated by Hati.
    $required=@('BenchmarkJson.cs','Campaign-Core.psm1','Campaign-Engine.psm1','CampaignGuard.cs','Diagnostics-Bridge.psm1','LocalHttp.cs','Run-Campaign.ps1','Runtime-Bridge.ps1','Start-BenchmarkLab.ps1','bank/diagnostic-v1.json','web/app.js','web/index.html','web/style.css','../diagnostics-package/examples/diagnostics-settings.json','../research-r2/research_ext/candidates.json')
    # Parent runtime package verifies canonical profiles in the packaged layout.
    $required+=@(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $script:HomeDir) 'profiles') -File -Filter '*.json'|ForEach-Object{'../profiles/'+$_.Name})
    foreach($name in $required){
        if(!$hashes.ContainsKey($name)){throw "Missing kit manifest entry: $name"}
        $path=Join-Path $script:HomeDir $name
        Assert-LabPath $path
        $expected=$hashes[$name]
        $actual=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
        if($actual -cne $expected){throw "Kit file hash mismatch: $name; expected=$expected, actual=$actual, bytes=$((Get-Item -LiteralPath $path).Length)"}
    }
}
function Get-BdbId { 'campaign-'+[DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8) }
function Get-BdbCampaignPath([string]$Root,[string]$Id){if($Id -cnotmatch '^campaign-[0-9]{8}T[0-9]{9}Z-[a-f0-9]{8}$'){throw 'Invalid campaign ID'};$p=Join-Path $Root $Id;if(Test-Path -LiteralPath $p){Assert-LabPath $p};return $p}
function Get-BdbTemplate([string]$Name){if($Name -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,80}$'){throw 'Invalid template name'};Read-BdbJson (Join-Path (Split-Path -Parent $script:HomeDir) ('profiles/'+$Name+'.json'))}
function Get-BdbCatalog {
    $research = Read-BdbJson (Join-Path (Split-Path -Parent $script:HomeDir) 'research-r2/research_ext/candidates.json')
    if($research.schema_version -ne 1){throw 'Unsupported research capability catalogue schema'}
    # Source availability is not native GPU support. Until acceptance, never expose these as executable.
    $researchRows=@($research.candidates|ForEach-Object{
        [pscustomobject]@{id=$_.id;group=$_.group;requires=@(Get-BdbValue $_ 'requires');status='unverified';available=$false}
    })
    [pscustomobject]@{research_candidates=$researchRows;profiles=@(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $script:HomeDir) 'profiles') -File -Filter '*.json'|Sort-Object Name|ForEach-Object{[pscustomobject]@{name=$_.BaseName;profile=(Read-BdbJson $_.FullName)}});suites=$script:Suites;categories=$script:Categories;bank_version='diagnostic-v1.1';bank_sha256=(Get-FileHash (Join-Path $script:HomeDir 'bank/diagnostic-v1.json') -Algorithm SHA256).Hash.ToLowerInvariant()}
}
function Assert-BdbArray($Value,[int]$Max,[string]$Name,[int]$Min=1){if($Value -isnot [array] -or $Value.Count -lt $Min -or $Value.Count -gt $Max){throw "$Name must be array with $Min..$Max entries"}}
function Assert-BdbBool($Value,[string]$Name){if($Value -isnot [bool]){throw "$Name must be boolean"}}
function Assert-BdbSettings($s){
    Assert-Keys $s @('schema_version','title','strategy','base','profiles','ranges','passes','strengths','modes','contrasts','decay','variations','max_configurations','suites','split','variants','repeats','seed','max_tokens','thinking','context_targets','max_hours','timeout_seconds','cooldown_seconds','logging','storage_mib','keep_awake','retain','baseline_drift') 'campaign'
    Assert-Int $s.schema_version 1 1 'schema_version';if($s.title -isnot [string] -or $s.title.Length -lt 1 -or $s.title.Length -gt 100){throw 'Title must contain 1..100 characters'}
    Assert-Choice $s.strategy @('fixed','grid','layer_sweep','performance','adaptive') 'strategy';[void](Resolve-LabProfile $s.base)
    Assert-BdbArray $s.profiles 128 'profiles' 0;foreach($p in $s.profiles){if($p -isnot [string] -or $p -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,80}$'){throw 'Bad profile name'}}
    Assert-BdbArray $s.ranges 64 'ranges' 0;foreach($r in $s.ranges){Assert-Keys $r @('first','last') 'range';Assert-Int $r.first 0 63 'first';Assert-Int $r.last $r.first 63 'last'}
    Assert-BdbArray $s.passes 32 'passes';foreach($v in $s.passes){Assert-Int $v 2 449 'passes'}
    Assert-BdbArray $s.strengths 32 'strengths';foreach($v in $s.strengths){Assert-Num $v 0 1 'strength'}
    Assert-BdbArray $s.modes 2 'modes';foreach($v in $s.modes){Assert-Choice $v @('residual','euler') 'mode'}
    Assert-BdbArray $s.contrasts 16 'contrasts';foreach($v in $s.contrasts){Assert-Num $v 0 1 'contrast'}
    Assert-BdbBool $s.decay 'decay';Assert-BdbArray $s.variations 128 'variations' 0
    foreach($v in $s.variations){Assert-Keys $v @('name','overrides') 'variation';if($v.name -isnot [string] -or $v.name -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$'){throw 'Invalid variation name'};if($v.overrides -isnot [pscustomobject]){throw 'overrides must be object'}}
    Assert-Int $s.max_configurations 1 512 'max_configurations';Assert-BdbArray $s.suites 17 'suites';foreach($v in $s.suites){Assert-Choice $v $script:Suites 'suite'};if(@($s.suites|Select-Object -Unique).Count -ne $s.suites.Count){throw 'Duplicate suite'}
    Assert-Choice $s.split @('screen','diagnostic','holdout') 'split';Assert-Int $s.variants 1 6 'variants';Assert-Int $s.repeats 1 10 'repeats';Assert-Int $s.seed 0 2147483000 'seed';Assert-Int $s.max_tokens 16 16384 'max_tokens';Assert-Choice $s.thinking @('default','direct') 'thinking'
    Assert-BdbArray $s.context_targets 5 'context_targets';foreach($v in $s.context_targets){if($v -notin @(2048,8192,16384,32768,65536)){throw 'Invalid context target'}}
    Assert-Num $s.max_hours 0.1 24 'max_hours';Assert-Int $s.timeout_seconds 10 1800 'timeout';Assert-Int $s.cooldown_seconds 10 600 'cooldown';Assert-Choice $s.logging @('metrics','standard','diagnostic') 'logging';Assert-Int $s.storage_mib 128 1024 'storage_mib';Assert-BdbBool $s.keep_awake 'keep_awake';Assert-Int $s.retain 1 64 'retain';Assert-BdbBool $s.baseline_drift 'baseline_drift'
    if($s.strategy -eq 'adaptive' -and ($s.split -eq 'holdout' -or 'micro' -in $s.suites)){throw 'Adaptive search uses micro screen then selected non-micro suites, never holdout'}
}
function Set-BdbOverrides($p,$overrides){
    foreach($group in $overrides.PSObject.Properties){
        if($group.Name -cnotin @('runtime','cuda','speculation','reasoning','generation')){throw "Unsupported override group $($group.Name)"}
        if($group.Value -isnot [pscustomobject]){throw 'Override group must be object'}
        foreach($key in $group.Value.PSObject.Properties){if($key.Name -cnotin $p.($group.Name).PSObject.Properties.Name){throw "Unknown override $($group.Name).$($key.Name)"};$p.($group.Name).($key.Name)=$key.Value}
    }
}
function Resolve-BdbCandidate($p,$s){
    $p=Copy-BdbJson $p
    $cap=$s.max_tokens;if('speed' -in $s.suites -or 'speculation' -in $s.suites){$cap=[Math]::Max($cap,512)}
    $p.generation.max_tokens=[int]$cap;$p.logging.mode=$s.logging;$p.logging.transcripts=if($s.logging -eq 'metrics'){'none'}else{'benchmark'};$p.logging.campaign_budget_mib=$s.storage_mib
    $p.logging.gpu_sample_seconds=2;$p.logging.diagnostic_budget_mib=2
    if($p.reasoning.budget -ge $s.max_tokens -and @($s.suites|Where-Object{$_ -notin @('speed','cache','speculation')}).Count){throw 'Reasoning budget must be below quality output cap'}
    if($s.thinking -eq 'direct' -and $p.reasoning.budget -ne -1){throw 'Direct mode requires unrestricted (-1) runtime thinking budget'}
    Resolve-LabProfile $p
}
function Get-BdbBalancedPool($Pool,[int]$Seed){
    # Rotate through strata before taking a second example from any one family.
    # Prefixes of this ordering are nested, so overlapping suite requests take the larger requested coverage.
    $strata=@($Pool|Group-Object family|Sort-Object @{Expression={Get-LabHash ("$Seed|family|"+$_.Name)}})
    $lists=@{};$max=0
    foreach($g in $strata){$list=@($g.Group|Sort-Object @{Expression={Get-LabHash ("$Seed|case|"+$_.id)}});$lists[$g.Name]=$list;$max=[Math]::Max($max,$list.Count)}
    for($i=0;$i -lt $max;$i++){foreach($g in $strata){if($i -lt $lists[$g.Name].Count){$lists[$g.Name][$i]}}}
}
function Get-BdbCaseSelection($bank,[string[]]$Suites,[string]$Split,[int]$Variants,[int]$Seed,[int[]]$ContextTargets){
    $selected=[Collections.Generic.List[object]]::new();$wanted=[ordered]@{};$source=@{}
    foreach($suite in $Suites){
        $counts=[ordered]@{}
        switch($suite){
            'micro'{foreach($cat in @('math','logic','evidence','uncertainty','correction','convergence','code','instructions')){$counts[$cat]=1}}
            'screening'{$counts=[ordered]@{math=4;logic=4;evidence=4;uncertainty=2;correction=2;convergence=2;code=4;instructions=3;tools=3;data=2;planning=2}}
            'context'{$counts.context=2}
            {$_ -in @('speed','speculation','cache')}{break}
            default{$counts[$suite]=8}
        }
        foreach($cat in $counts.Keys){if(!$wanted.Contains($cat) -or $counts[$cat] -gt $wanted[$cat]){$wanted[$cat]=$counts[$cat];$source[$cat]=$suite}}
    }
    foreach($cat in $wanted.Keys){
        $pool=@(Get-BdbBalancedPool @($bank.cases|Where-Object{$_.split -eq $Split -and $_.category -eq $cat}) $Seed)
        $count=[int]$wanted[$cat];if($count*$Variants -gt $pool.Count){throw "Not enough distinct $cat variants in split; reduce variants (available $($pool.Count), maximum $([Math]::Floor($pool.Count/$count)))"}
        for($v=0;$v -lt $Variants;$v++){for($i=0;$i -lt $count;$i++){
            $case=$pool[$v*$count+$i];$targets=if($cat -eq 'context'){@($ContextTargets|Select-Object -Unique)}else{@(0)}
            foreach($target in $targets){$selected.Add([pscustomobject]@{id=($case.id+'-d'+$target);category=$cat;suite=$source[$cat];variant=$v+1;case=$case;target=[int]$target;kind='quality'})}
        }}
    }
    if('speed' -in $Suites){foreach($pair in @(@(128,128),@(128,512),@(4096,128),@(512,1),@(2048,1),@(4096,1))){$selected.Add([pscustomobject]@{id="speed-p$($pair[0])-g$($pair[1])";category='speed';suite='speed';variant=1;case=$null;target=[int]$pair[0];generate=[int]$pair[1];kind='raw'})}}
    if('speculation' -in $Suites){foreach($name in @('copy','code','novel')){$selected.Add([pscustomobject]@{id="speculation-$name";category='speculation';suite='speculation';variant=1;case=$null;target=0;kind=$name})}}
    $normal=@($selected|Sort-Object @{Expression={Get-LabHash ("$Seed|"+$_.id)}})
    $cache=@();if('cache' -in $Suites){foreach($name in @('cold','warm')){$cache+=[pscustomobject]@{id="cache-$name";category='cache';suite='cache';variant=1;case=$null;target=512;kind="cache-$name"}}}
    return @($normal)+@($cache)
}
function Get-BdbEffectiveKey($Resolved){
    $p=$Resolved.Profile;$env=@($Resolved.Env.Keys|Sort-Object|ForEach-Object{"$_=$($Resolved.Env[$_])"})
    # Runtime-effective command/environment plus per-request controls. The original resolver hash stays in the manifest.
    Get-LabHash (Convert-BdbJson ([ordered]@{binary=$p.binary;argv=@($Resolved.Args);env=$env;temperature=$p.generation.temperature;prompt_profile=$p.reasoning.prompt_profile}))
}
function New-BdbPlan($s){
    Assert-BdbSettings $s
    $bank=Read-BdbJson (Join-Path $script:HomeDir 'bank/diagnostic-v1.json')
    $cases=@(Get-BdbCaseSelection $bank $s.suites $s.split $s.variants $s.seed $s.context_targets)
    if(!$cases.Count){throw 'No selected cases'}
    $micro=@();if($s.strategy -eq 'adaptive'){$micro=@(Get-BdbCaseSelection $bank @('micro') 'screen' 1 $s.seed $s.context_targets);if(!@($cases|Where-Object{$_.kind -eq 'quality'}).Count){throw 'Adaptive search requires at least one quality suite'};# Stage 2 uses separate diagnostic split to avoid reusing micro items.
        $cases=@(Get-BdbCaseSelection $bank $s.suites 'diagnostic' $s.variants $s.seed $s.context_targets)}
    $rejected=[Collections.Generic.List[object]]::new();$candidates=[Collections.Generic.List[object]]::new();$unique=@{};$attempted=0
    $base=Copy-BdbJson $s.base;$base.binary='baseline';$base.loops=@();$base.speculation.type='none';$control=Resolve-BdbCandidate $base $s
    $unique[(Get-BdbEffectiveKey $control)]=$true
    $controls=[Collections.Generic.List[object]]::new();$controls.Add([pscustomobject]@{name='reference';role='reference';profile=$control.Profile;hash=$control.Hash;depth=$control.Depth})
    if($s.strategy -in @('grid','layer_sweep','adaptive')){$disabled=Copy-BdbJson $base;$disabled.binary='lab';$d=Resolve-BdbCandidate $disabled $s;$unique[(Get-BdbEffectiveKey $d)]=$true;$controls.Add([pscustomobject]@{name='patched-disabled';role='disabled';profile=$d.Profile;hash=$d.Hash;depth=$d.Depth})}
    $specs=[Collections.Generic.List[object]]::new()
    if($s.strategy -eq 'fixed'){foreach($name in $s.profiles){$specs.Add([pscustomobject]@{name=$name;type='fixed';data=$name})}}
    elseif($s.strategy -eq 'performance'){foreach($v in $s.variations){$specs.Add([pscustomobject]@{name=$v.name;type='performance';data=$v.overrides})}}
    else{
        $ranges=@($s.ranges);if($s.strategy -eq 'layer_sweep' -or ($s.strategy -eq 'adaptive' -and !$ranges.Count)){if(!$ranges.Count){$ranges=@([pscustomobject]@{first=0;last=63})};$ranges=@($ranges|ForEach-Object{ $_.first..$_.last }|Sort-Object -Unique|ForEach-Object{[pscustomobject]@{first=$_;last=$_}})}
        $product=[long]$ranges.Count*$s.passes.Count*$s.strengths.Count*$s.modes.Count*$s.contrasts.Count
        if($product -gt 20000){throw 'Search grid exceeds 20,000 combinations; narrow range or settings'}
        foreach($r in $ranges){foreach($n in $s.passes){foreach($a in $s.strengths){foreach($mode in $s.modes){foreach($contrast in $s.contrasts){
            $name=('L{0}-{1}-p{2}-{3}-a{4}-c{5}' -f $r.first,$r.last,$n,$mode,([double]$a).ToString('G',[Globalization.CultureInfo]::InvariantCulture),([double]$contrast).ToString('G',[Globalization.CultureInfo]::InvariantCulture))
            $specs.Add([pscustomobject]@{name=$name;type='loop';data=[pscustomobject]@{range=$r;passes=$n;strength=$a;mode=$mode;contrast=$contrast}})
        }}}}}
    }
    if(!$specs.Count){throw 'No candidates specified'}
    # Hash ordering balances layer/order confounds and makes truncated grids reproducible.
    foreach($sp in @($specs|Sort-Object @{Expression={Get-LabHash ("$($s.seed)|"+$_.name)}})){
        if($candidates.Count -ge $s.max_configurations){break};$attempted++
        try{
            if($sp.type -eq 'fixed'){$p=Get-BdbTemplate $sp.data}
            else{$p=Copy-BdbJson $s.base
                if($sp.type -eq 'performance'){Set-BdbOverrides $p $sp.data}
                else{$p.binary='lab';$p.speculation.type='none';$r=$sp.data;$weights=@();for($j=0;$j -lt $r.passes;$j++){
                    if($r.mode -eq 'residual' -and $j -eq 0){$weights+=1.0}else{ $w=[double]$r.strength;if($s.decay){$w*=[Math]::Pow(0.5,[Math]::Max(0,$j-1))};$weights+=$w }
                };$p.loops=@([pscustomobject]@{first=$r.range.first;last=$r.range.last;passes=$r.passes;mode=$r.mode;strengths=$weights;hidden_contrast=$r.contrast})}
            }
            $resolved=Resolve-BdbCandidate $p $s
            $effectiveKey=Get-BdbEffectiveKey $resolved
            if($unique.ContainsKey($effectiveKey)){$rejected.Add([pscustomobject]@{name=$sp.name;reason='Duplicate effective profile / control'});continue}
            $unique[$effectiveKey]=$true;$candidates.Add([pscustomobject]@{name=$sp.name;role='candidate';profile=$resolved.Profile;hash=$resolved.Hash;depth=$resolved.Depth})
        }catch{$rejected.Add([pscustomobject]@{name=$sp.name;reason=$_.Exception.Message})}
    }
    if(!$candidates.Count){throw ('No valid distinct candidate profiles. '+(@($rejected|Select-Object -First 3|ForEach-Object{$_.name+': '+$_.reason}) -join '; '))}
    $profiles=@($controls.ToArray())+@($candidates.ToArray());$queue=[Collections.Generic.List[object]]::new();$stage=if($s.strategy -eq 'adaptive'){'screen'}else{'main'}
    $i=0;foreach($p in $profiles){$i++;$queue.Add([pscustomobject]@{id=('q{0:D4}' -f $i);name=$p.name;role=$p.role;profile_hash=$p.hash;stage=$stage})}
    if($s.baseline_drift){$i++;$queue.Add([pscustomobject]@{id=('q{0:D4}' -f $i);name='reference-drift';role='drift';profile_hash=$control.Hash;stage=$stage})}
    $requests=if($stage -eq 'screen'){$micro.Count*$s.repeats}else{$cases.Count*$s.repeats}
    # Planning estimate only, not a measured ETA. Fixed workloads use their actual generation lengths.
    $activeCases=if($stage -eq 'screen'){$micro}else{$cases};$secondsPerRun=30+$s.cooldown_seconds
    foreach($case in $activeCases){$gen=if($case.kind -eq 'raw'){$case.generate}elseif($case.category -eq 'speculation'){512}elseif($case.category -eq 'cache'){1}elseif($s.thinking -eq 'direct'){[Math]::Min(64,$s.max_tokens)}else{[Math]::Min(256,$s.max_tokens)};$secondsPerRun+=$s.repeats*(1+$gen/45+$case.target/500)}
    [pscustomobject]@{schema_version=1;version='0.1.1';settings=$s;bank_sha256=(Get-FileHash (Join-Path $script:HomeDir 'bank/diagnostic-v1.json') -Algorithm SHA256).Hash.ToLowerInvariant();kit_sha256=(Get-FileHash (Join-Path $script:HomeDir 'SHA256SUMS.json') -Algorithm SHA256).Hash.ToLowerInvariant();profiles=$profiles;queue=$queue.ToArray();cases=$cases;screen_cases=$micro;rejected=$rejected.ToArray();candidate_count=$candidates.Count;grid_count=$specs.Count;unvisited=$specs.Count-$attempted;planned_requests=$queue.Count*$requests;adaptive_max_additional_requests=$(if($stage -eq 'screen'){([Math]::Min($s.retain,$candidates.Count)+1+[int]$s.baseline_drift)*$cases.Count*$s.repeats}else{0});estimated_seconds=[Math]::Ceiling($queue.Count*$secondsPerRun)}
}
function Test-BdbJsonEqual($a,$b){
    if($null -eq $a -or $null -eq $b){return ($null -eq $a -and $null -eq $b)}
    if($a -is [pscustomobject] -and $b -is [pscustomobject]){
        # Strict mode does not support member enumeration of an empty object.
        $ak=@(foreach($prop in $a.PSObject.Properties){$prop.Name})
        $bk=@(foreach($prop in $b.PSObject.Properties){$prop.Name})
        if($ak.Count -ne $bk.Count){return $false}
        foreach($k in $bk){if($k -cnotin $ak -or !(Test-BdbJsonEqual $a.$k $b.$k)){return $false}};return $true
    }
    if($a -is [array] -or $b -is [array]){if($a -isnot [array] -or $b -isnot [array] -or $a.Count -ne $b.Count){return $false};for($i=0;$i -lt $a.Count;$i++){if(!(Test-BdbJsonEqual $a[$i] $b[$i])){return $false}};return $true}
    if($b -is [bool]){return ($a -is [bool] -and $a -eq $b)}
    if($b -is [int] -or $b -is [long]){return (($a -is [int] -or $a -is [long]) -and $a -eq $b)}
    if($b -is [string]){return ($a -is [string] -and $a -ceq $b)}
    return $false
}
function Test-BdbStrictAnswer($case,[string]$Answer){
    $a=$Answer.Trim();$ok=$false;$why='incorrect'
    switch($case.scorer){
        'exact'{$ok=$a -ceq [string]$case.expected}
        'verbatim'{$ok=$Answer -ceq [string]$case.expected}
        'code_edit'{$ok=$Answer.Replace("`r`n","`n") -ceq ([string]$case.expected).Replace("`r`n","`n")}
        'integer'{$parsed=0L;$ok=$a -cmatch '^-?[0-9]+$' -and [long]::TryParse($a,[Globalization.NumberStyles]::Integer,[Globalization.CultureInfo]::InvariantCulture,[ref]$parsed) -and $parsed -eq [long]$case.expected}
        'number'{$parsed=0.0;$ok=$a -cmatch '^-?[0-9]+(?:\.[0-9]+)?$' -and [double]::TryParse($a,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$parsed) -and [Math]::Abs($parsed-[double]$case.expected) -lt 0.000001}
        'json'{try{[BonsaiBenchmark.JsonGuard]::Check($a);$obj=ConvertFrom-Json -InputObject ('{"value":'+$a+'}');$ok=Test-BdbJsonEqual $obj.value $case.expected}catch{$why='invalid_json'}}
        'order'{try{[BonsaiBenchmark.JsonGuard]::Check($a);$order=(ConvertFrom-Json -InputObject ('{"value":'+$a+'}')).value;$ok=$order -is [array] -and $order.Count -eq $case.expected.items.Count
            if($ok){$pos=[Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal);for($i=0;$i -lt $order.Count;$i++){if($order[$i] -isnot [string] -or $order[$i] -cnotin $case.expected.items -or $pos.ContainsKey($order[$i])){$ok=$false;break};$pos.Add($order[$i],$i)}
                if($ok){foreach($edge in $case.expected.edges){if($pos[$edge[0]] -ge $pos[$edge[1]]){$ok=$false;break}}}}
            }catch{$ok=$false;$why='invalid_order'}}
        default{throw "Unknown scorer $($case.scorer)"}
    }
    [pscustomobject]@{correct=[bool]$ok;score=[int]$ok;reason=$(if($ok){'correct'}else{$why})}
}
function Test-BdbAnswer($case,[string]$Answer){
    $strict=Test-BdbStrictAnswer $case $Answer;$semantic=$strict.correct
    # Deliberately conservative secondary score: only unwrap a whole answer, never mine a number out of reasoning.
    if(!$strict.correct -and $case.scorer -notin @('verbatim','code_edit')){
        $a=$Answer.Trim()
        if($a -cmatch '(?s)^```(?:json|text)?[ \t]*\r?\n(.*?)\r?\n```$'){$a=$Matches[1].Trim()}
        elseif($case.scorer -in @('integer','number','exact') -and $a -match '^Answer:\s*(.+)$'){$a=$Matches[1].Trim()}
        if($case.scorer -eq 'integer' -and $a -cmatch '^(-?[0-9]+)\.0+$'){$a=$Matches[1]}
        if($a -cne $Answer.Trim()){$semantic=(Test-BdbStrictAnswer $case $a).correct}
    }
    [pscustomobject]@{correct=$strict.correct;semantic_correct=[bool]$semantic;format_only=(!$strict.correct -and $semantic);score=$strict.score;reason=$(if(!$strict.correct -and $semantic){'format_only'}else{$strict.reason})}
}
function Get-BdbMedian($Values){$a=@($Values|Where-Object{$null -ne $_}|Sort-Object);if($a.Count){$i=[int][Math]::Floor($a.Count/2);if($a.Count%2){return [double]$a[$i]};return ([double]$a[$i-1]+[double]$a[$i])/2};return $null}
function Test-BdbGroup($Row,[string]$Group,[bool]$Fixture=$false){
    if($Group -eq 'all' -or $Row.category -eq $Group){return $true}
    $pair=if($Fixture){Get-BdbValue (Get-BdbValue $Row 'case') 'pair_type'}else{Get-BdbValue $Row 'pair_type'}
    if($pair -eq $Group){return $true}
    if($Row.category -eq 'context' -and $Group -eq ('context@'+$Row.target)){return $true}
    $id=if($Fixture){Get-BdbValue $Row 'id'}else{Get-BdbValue $Row 'test_id'}
    return ($Row.category -in @('speed','cache','speculation') -and $id -eq $Group)
}
function Get-BdbSummary($Rows,$ReferenceRows,$ExpectedCases=$null,[int]$Repeats=1){
    $rows=@($Rows|Where-Object{$_.phase -eq 'measured'});$allRef=@{}
    foreach($r in $ReferenceRows){if($r.phase -eq 'measured' -and $r.status -eq 'ok'){if($allRef.ContainsKey($r.pair_key)){throw 'Duplicate reference pair key'};$allRef[$r.pair_key]=$r}}
    $seen=@{};foreach($r in $rows){if($seen.ContainsKey($r.pair_key)){throw 'Duplicate measured pair key'};$seen[$r.pair_key]=$r}
    $groups=[ordered]@{};$categories=@($rows|ForEach-Object{$_.category})+@($ExpectedCases|ForEach-Object{if($_){$_.category}});$categories=@($categories|Sort-Object -Unique)
    $pairs=@($rows|ForEach-Object{Get-BdbValue $_ 'pair_type'})+@($ExpectedCases|ForEach-Object{Get-BdbValue (Get-BdbValue $_ 'case') 'pair_type'});$pairs=@($pairs|Where-Object{$_}|Sort-Object -Unique)
    $subgroups=@($ExpectedCases|ForEach-Object{if($_){if($_.category -eq 'context'){'context@'+$_.target}elseif($_.category -in @('speed','cache','speculation')){$_.id}}}|Sort-Object -Unique)
    foreach($cat in @('all')+$categories+$pairs+$subgroups){
        $g=@($rows|Where-Object{Test-BdbGroup $_ $cat})
        $planned=$g.Count;$plannedScored=@($g|Where-Object{$null -ne $_.correct -and ($cat -ne 'all' -or $_.category -notin @('speed','cache','speculation'))}).Count
        if($null -ne $ExpectedCases){$expected=@($ExpectedCases|Where-Object{Test-BdbGroup $_ $cat $true});$planned=$Repeats*$expected.Count;$plannedScored=$Repeats*@($expected|Where-Object{$_.kind -eq 'quality' -or ($cat -ne 'all' -and $_.category -eq 'speculation')}).Count}
        $good=@($g|Where-Object{$_.status -eq 'ok'})
        # Speculation is a performance workload, not part of the general intelligence score.
        $scored=@($good|Where-Object{$null -ne $_.correct -and ($cat -ne 'all' -or $_.category -notin @('speed','cache','speculation'))})
        $correct=@($scored|Where-Object{$_.correct}).Count;$semantic=@($scored|Where-Object{(Get-BdbValue $_ 'semantic_correct') -eq $true -or $_.correct -eq $true}).Count
        $win=0;$loss=0;$paired=0;$pairedUnique=@{};$decodeRatios=[Collections.Generic.List[double]]::new();$effectiveRatios=[Collections.Generic.List[double]]::new();$prefillRatios=[Collections.Generic.List[double]]::new();$tokenRatios=[Collections.Generic.List[double]]::new();$reasonRatios=[Collections.Generic.List[double]]::new();$specRatios=[Collections.Generic.List[double]]::new();$cacheRatios=[Collections.Generic.List[double]]::new();$cacheReuse=[Collections.Generic.List[double]]::new();$warmNoReuse=0
        foreach($r in $good){
            if($r.category -eq 'cache' -and (Get-BdbValue $r 'test_id') -eq 'cache-warm'){
                $coldKey=([string]$r.pair_key).Replace('cache-warm|','cache-cold|');$total=$r.prompt_n+$r.cache_n
                if($total -gt 0){$cacheReuse.Add($r.cache_n/$total)};if($r.cache_n -eq 0){$warmNoReuse++}
                if($r.cache_n -gt 0 -and $seen.ContainsKey($coldKey)){$cold=$seen[$coldKey];if($cold.status -eq 'ok' -and $cold.prompt_ms -gt 0 -and $null -ne $r.prompt_ms -and $cold.cache_n -eq 0 -and $cold.prompt_n -eq $total){$cacheRatios.Add(($r.prompt_ms/$cold.prompt_ms)-1)}}
            }
            if(!$allRef.ContainsKey($r.pair_key)){continue};$base=$allRef[$r.pair_key]
            # Missing / unsupported cases are not errors of the model. Pair only successful scored cases.
            if($null -ne $r.correct -and $null -ne $base.correct -and ($cat -ne 'all' -or $r.category -notin @('speed','cache','speculation'))){
                $paired++;$pairedUnique[([string]$r.pair_key).Split('|')[0]]=$true;if($r.correct -and !$base.correct){$win++};if(!$r.correct -and $base.correct){$loss++}
                if($r.correct -and $base.correct){if($base.predicted_n -gt 0 -and $null -ne $r.predicted_n){$tokenRatios.Add(($r.predicted_n/$base.predicted_n)-1)};if($base.reasoning_chars -gt 0 -and $null -ne $r.reasoning_chars){$reasonRatios.Add(($r.reasoning_chars/$base.reasoning_chars)-1)}}
            }
            $samePrompt=(Get-BdbValue $r 'prompt_hash') -and (Get-BdbValue $r 'prompt_hash') -ceq (Get-BdbValue $base 'prompt_hash')
            if($r.category -eq 'speed' -and $samePrompt -and $r.prompt_n -eq $base.prompt_n -and $r.cache_n -eq $base.cache_n -and $r.predicted_n -eq $base.predicted_n){
                if($r.predicted_n -gt 1 -and $r.decode_tps -gt 0 -and $base.decode_tps -gt 0){$ratio=($r.decode_tps/$base.decode_tps)-1;$effectiveRatios.Add($ratio);if((Get-BdbValue $r 'speculation_type') -eq 'none' -and (Get-BdbValue $base 'speculation_type') -eq 'none'){$decodeRatios.Add($ratio)}}
                if($r.prompt_n -gt 0 -and $r.prompt_tps -gt 0 -and $base.prompt_tps -gt 0){$prefillRatios.Add(($r.prompt_tps/$base.prompt_tps)-1)}
            }
            # Speculation speed is meaningful only on the same correctly completed output workload.
            if($r.category -eq 'speculation' -and $samePrompt -and $r.correct -eq $true -and $base.correct -eq $true -and $r.predicted_n -eq $base.predicted_n -and $r.predicted_n -gt 1 -and $r.decode_tps -gt 0 -and $base.decode_tps -gt 0){$specRatios.Add(($r.decode_tps/$base.decode_tps)-1)}
        }
        $duration=if($good.Count){($good|Measure-Object -Property duration_ms -Sum).Sum}else{0};$scoreDuration=if($scored.Count){($scored|Measure-Object -Property duration_ms -Sum).Sum}else{0}
        $draftProposed=if($good.Count){($good|Measure-Object -Property spec_proposed -Sum).Sum}else{0};$draftAccepted=if($good.Count){($good|Measure-Object -Property spec_accepted -Sum).Sum}else{0}
        $groups[$cat]=[pscustomobject]@{planned=$planned;planned_scored=$plannedScored;recorded=$g.Count;missing=[Math]::Max(0,$planned-$g.Count);ok=$good.Count;errors=@($g|Where-Object{$_.status -eq 'error'}).Count;skipped=@($g|Where-Object{$_.status -eq 'skipped'}).Count;scored=$scored.Count;correct=$correct;semantic_correct=$semantic;format_only=$semantic-$correct;accuracy=$(if($scored.Count){$correct/$scored.Count}else{$null});semantic_accuracy=$(if($scored.Count){$semantic/$scored.Count}else{$null});paired=$paired;paired_unique=$pairedUnique.Count;wins=$win;losses=$loss;paired_delta=$(if($paired){($win-$loss)/$paired}else{$null});decode_tps=(Get-BdbMedian @($good|Where-Object{$_.predicted_n -gt 1}|ForEach-Object{$_.decode_tps}));prompt_tps=(Get-BdbMedian @($good|Where-Object{$_.prompt_n -gt 0}|ForEach-Object{$_.prompt_tps}));median_ms=(Get-BdbMedian @($good|ForEach-Object{$_.duration_ms}));median_tokens=(Get-BdbMedian @($scored|ForEach-Object{$_.predicted_n}));median_reasoning_chars=(Get-BdbMedian @($scored|ForEach-Object{$_.reasoning_chars}));length_stops=@($scored|Where-Object{$_.finish_reason -in @('length','limit')}).Count;duration_ms=$duration;matched_decode_n=$decodeRatios.Count;matched_decode_delta=(Get-BdbMedian $decodeRatios);matched_effective_n=$effectiveRatios.Count;matched_effective_delta=(Get-BdbMedian $effectiveRatios);matched_prefill_n=$prefillRatios.Count;matched_prefill_delta=(Get-BdbMedian $prefillRatios);matched_spec_n=$specRatios.Count;matched_spec_delta=(Get-BdbMedian $specRatios);cache_pair_n=$cacheRatios.Count;cache_warm_prompt_delta=(Get-BdbMedian $cacheRatios);cache_reuse_ratio=(Get-BdbMedian $cacheReuse);cache_no_reuse=$warmNoReuse;both_correct_token_n=$tokenRatios.Count;both_correct_token_delta=(Get-BdbMedian $tokenRatios);both_correct_reason_n=$reasonRatios.Count;both_correct_reason_delta=(Get-BdbMedian $reasonRatios);spec_proposed=$draftProposed;spec_accepted=$draftAccepted;spec_acceptance=$(if($draftProposed -gt 0){$draftAccepted/$draftProposed}else{$null});correct_per_hour=$(if($scoreDuration -gt 0){$correct*3600000/$scoreDuration}else{$null})}
    };return [pscustomobject]$groups
}
function Select-BdbPromoted($State,[int]$Retain){
    # Screen candidates only; require full scored coverage. Pick category leaders then accuracy/efficiency, stable tie break.
    $reference=@($State.entries|Where-Object{$_.stage -eq 'screen' -and $_.role -eq 'reference' -and $_.status -eq 'complete'}|Select-Object -First 1)
    if(!$reference.Count -or $reference[0].summary.all.scored -ne $reference[0].summary.all.planned_scored){return}
    $eligible=@($State.entries|Where-Object{$_.stage -eq 'screen' -and $_.role -eq 'candidate' -and $_.status -eq 'complete' -and $_.summary.all.scored -gt 0 -and $_.summary.all.scored -eq $_.summary.all.planned_scored -and $_.summary.all.paired -eq $reference[0].summary.all.scored})
    $chosen=[Collections.Generic.List[object]]::new();$seen=@{}
    $rank=@($eligible|Sort-Object @{Expression={$_.summary.all.accuracy};Descending=$true},@{Expression={$_.summary.all.correct_per_hour};Descending=$true},name)
    if($rank.Count){$chosen.Add($rank[0]);$seen[$rank[0].profile_hash]=$true}
    foreach($cat in @('math','logic','evidence','convergence','correction','instructions','code','uncertainty')){if($chosen.Count -ge $Retain){break};$leader=@($eligible|Where-Object{$null -ne $_.summary.PSObject.Properties[$cat] -and $_.summary.$cat.scored -gt 0}|Sort-Object @{Expression={$_.summary.$cat.accuracy};Descending=$true},@{Expression={$_.summary.all.accuracy};Descending=$true},name|Select-Object -First 1);if($leader.Count -and !$seen.ContainsKey($leader[0].profile_hash)){$chosen.Add($leader[0]);$seen[$leader[0].profile_hash]=$true}}
    foreach($e in $rank){if($chosen.Count -ge $Retain){break};if(!$seen.ContainsKey($e.profile_hash)){$chosen.Add($e);$seen[$e.profile_hash]=$true}}
    return $chosen.ToArray()
}
Export-ModuleMember -Function *-Bdb*
function New-BdbState($Plan){
    $entries=@($Plan.queue|ForEach-Object{[pscustomobject]@{id=$_.id;name=$_.name;role=$_.role;profile_hash=$_.profile_hash;stage=$_.stage;status='pending';attempt=0;run_id=$null;summary=$null;error=$null;wall_ms=$null;gpu=$null}})
    [pscustomobject]@{schema_version=1;status='pending';created_utc=[DateTime]::UtcNow.ToString('o');updated_utc=[DateTime]::UtcNow.ToString('o');entries=$entries;active_id=$null;message='Ready';adaptive_expanded=$false;runtime_manifest_sha256=$null;elapsed_ms=0}
}
function Initialize-BdbCampaign([string]$Results,$Plan){
    Assert-LabPath $Results;$id=Get-BdbId;$p=Get-BdbCampaignPath $Results $id;[void](New-Item -ItemType Directory -Path $p)
    Save-BdbJson (Join-Path $p 'campaign.json') $Plan
    [IO.File]::WriteAllText((Join-Path $p 'campaign.sha256'),(Get-FileHash (Join-Path $p 'campaign.json') -Algorithm SHA256).Hash.ToLowerInvariant(),$script:Utf8)
    Save-BdbJson (Join-Path $p 'state.json') (New-BdbState $Plan)
    Save-BdbJson (Join-Path $p 'index.json') ([ordered]@{title=$Plan.settings.title;version=$Plan.version})
    return $id
}
function Read-BdbPlan([string]$Dir){
    $path=Join-Path $Dir 'campaign.json';$digest=Join-Path $Dir 'campaign.sha256';Assert-LabPath $path;Assert-LabPath $digest
    if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne [IO.File]::ReadAllText($digest).Trim()){throw 'Campaign snapshot changed; create a new campaign'}
    Read-BdbJson $path
}
function Save-BdbState([string]$Dir,$State){$State.updated_utc=[DateTime]::UtcNow.ToString('o');Save-BdbJson (Join-Path $Dir 'state.json') $State}
function Read-BdbRows([string]$Path,[switch]$AllowPartialTail){
    if(!(Test-Path -LiteralPath $Path)){return};$raw=Read-BdbText $Path
    $lines=$raw.Split("`n");for($i=0;$i -lt $lines.Count;$i++){
        $line=$lines[$i];if(!$line.Trim()){continue}
        if($i -eq $lines.Count-1 -and $AllowPartialTail -and !$raw.EndsWith("`n")){break}
        ConvertFrom-Json -InputObject $line
    }
}
function Export-BdbComparison([string]$Dir,$State){
    $rows=foreach($e in $State.entries){if($null -ne $e.summary){foreach($c in $e.summary.PSObject.Properties){
        $row=[ordered]@{queue_id=$e.id;profile=$e.name;stage=$e.stage;role=$e.role;status=$e.status;category=$c.Name;wall_ms=$e.wall_ms}
        foreach($field in $c.Value.PSObject.Properties){$row[$field.Name]=$field.Value};[pscustomobject]$row
    }}}
    if(@($rows).Count){$tmp=Join-Path $Dir ('comparison.tmp-'+[guid]::NewGuid().ToString('N'));$rows|Export-Csv -LiteralPath $tmp -NoTypeInformation -Encoding UTF8;$dest=Join-Path $Dir 'comparison.csv';if(Test-Path -LiteralPath $dest){[IO.File]::Replace($tmp,$dest,[NullString]::Value)}else{[IO.File]::Move($tmp,$dest)}}
}
Export-ModuleMember -Function *-Bdb*
