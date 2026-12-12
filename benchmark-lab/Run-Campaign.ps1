# Start only as a dedicated PowerShell process. Never dot-source.
[CmdletBinding()]param([Parameter(Mandatory=$true)][string]$CampaignId,[switch]$ApprovedLocalAcceptance,[switch]$Resume)
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
if(!$ApprovedLocalAcceptance){throw 'Supervised runtime acceptance and explicit approval are required before campaign execution.'}
$root='F:\Bonsai-Loop4';$homeDir=$PSScriptRoot;$results=Join-Path $homeDir 'results';$runtime=Join-Path $root 'v0.2.0'
if(([IO.Path]::GetFullPath($homeDir)).TrimEnd('\') -ne (Join-Path $root 'v0.2.0/benchmark-lab')){throw 'Extract Benchmark Lab into F:\Bonsai-Loop4\v0.2.0\benchmark-lab'}
. (Join-Path $homeDir 'Runtime-Bridge.ps1')
# Load only the verified installed runtime in the worker. Preview uses the bundled resolver in the UI process.
Import-BdbRuntime $runtime
Import-Module (Join-Path $homeDir 'Campaign-Core.psm1') -Global -Force
$dir=Get-BdbCampaignPath $results $CampaignId
Assert-LabPath $dir
$lock=$null;$guard=$null;$state=$null;$session=$null;$overall='failed';$exitCode=1;$previousElapsed=0L;$ownsState=$false
try{
    # Global exclusive worker lock: UI can be closed or restarted without duplicating GPU work.
    Assert-LabPath $results
    $lp=Join-Path $results 'worker.lock';if(Test-Path -LiteralPath $lp){Assert-LabPath $lp}
    $lock=[IO.File]::Open($lp,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    Confirm-BdbKit
    $plan=Read-BdbPlan $dir;$state=Read-BdbJson (Join-Path $dir 'state.json');$s=$plan.settings
    Assert-BdbSettings $s
    if((Get-BdbValue $plan 'version') -ne '0.1.1' -or (Get-BdbValue $plan 'kit_sha256') -ne (Get-FileHash (Join-Path $homeDir 'SHA256SUMS.json') -Algorithm SHA256).Hash.ToLowerInvariant()){throw 'Campaign was created by a different benchmark kit; retain its evidence and create a new campaign'}
    if($plan.bank_sha256 -ne (Get-FileHash (Join-Path $homeDir 'bank/diagnostic-v1.json') -Algorithm SHA256).Hash.ToLowerInvariant()){throw 'Question bank changed; create a new campaign'}
    if(Test-Path -LiteralPath (Join-Path $dir 'hard-stop.json')){throw 'A watchdog safety stop requires manual investigation. Create a new campaign after resolving it.'}
    if($state.status -eq 'complete'){throw 'Campaign already complete'}
    if($state.status -ne 'pending' -and !$Resume){throw 'Existing campaign requires explicit Resume'}
    if($state.status -notin @('pending','paused')){throw 'Unclean or failed campaign requires manual review; create a new campaign after resolving the error.'}
    $stop=Join-Path $dir 'stop.request';if(Test-Path -LiteralPath $stop){Assert-LabPath $stop;Remove-Item -LiteralPath $stop}
    # A previous interrupted attempt remains on disk; re-run that full configuration.
    foreach($e in $state.entries){if($e.status -in @('running','interrupted')){$e.status='pending';$e.error='Previous attempt preserved';$e.summary=$null;$e.run_id=$null}}
    $ownsState=$true;$previousElapsed=[long]$state.elapsed_ms
    $state.status='running';$state.message='Verifying exact runtime and model';$state.active_id=$null;Save-BdbState $dir $state
    Save-BdbJson (Join-Path $dir 'worker.json') ([ordered]@{pid=$PID;start_ticks=([Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().Ticks.ToString());utc=[DateTime]::UtcNow.ToString('o')})
    # Job containment must precede all executable launches, including package verification.
    Add-Type -Path (Join-Path $homeDir 'CampaignGuard.cs')
    $guard=[BonsaiBenchmark.CampaignGuard]::new($dir,[double]$s.max_hours,[bool]$s.keep_awake)
    $guard.SetPhaseLimit(900)
    Import-Module (Join-Path $homeDir 'Diagnostics-Bridge.psm1') -Global -Force
    Import-Module (Join-Path $homeDir 'Campaign-Engine.psm1') -Global -Force
    $verified=Confirm-LabPackage
    if($null -ne $state.runtime_manifest_sha256 -and $state.runtime_manifest_sha256 -ne $verified.ManifestHash){throw 'Runtime manifest changed since the campaign began; do not combine different builds'}
    $state.runtime_manifest_sha256=$verified.ManifestHash
    Save-BdbJson (Join-Path $dir 'runtime.json') ([ordered]@{manifest_sha256=$verified.ManifestHash;model_sha256=$verified.ModelHash;runtime_version='0.2.0';benchmark_version=$plan.version;kit_sha256=$plan.kit_sha256;bank_sha256=$plan.bank_sha256;campaign_sha256=(Get-FileHash (Join-Path $dir 'campaign.json') -Algorithm SHA256).Hash.ToLowerInvariant()})
    $guard.SetPhaseLimit(0)
    $state.message='Starting campaign';Save-BdbState $dir $state
    $profileIndex=@{};foreach($p in $plan.profiles){$profileIndex[$p.hash]=$p}
    $budget=[long]$s.storage_mib*1MB
    $initialPending=@($state.entries|Where-Object{$_.status -eq 'pending'}).Count
    while($true){
        Assert-BdbActive $guard $null
        $pending=@($state.entries|Where-Object{$_.status -eq 'pending'})
        if(!$pending.Count){
            if($s.strategy -eq 'adaptive' -and !$state.adaptive_expanded){
                $promoted=@(Select-BdbPromoted $state $s.retain);$state.adaptive_expanded=$true
                if($promoted.Count){$ref=@($plan.profiles|Where-Object{$_.role -eq 'reference'})[0];$new=@([pscustomobject]@{name='reference';role='reference';profile_hash=$ref.hash})+@($promoted)
                    $extra=@();$k=$state.entries.Count;if($s.baseline_drift){$new+= [pscustomobject]@{name='reference-drift';role='drift';profile_hash=$ref.hash}};foreach($p in $new){$k++;$extra+= [pscustomobject]@{id=('q{0:D4}' -f $k);name=$p.name;role=$p.role;profile_hash=$p.profile_hash;stage='diagnostic';status='pending';attempt=0;run_id=$null;summary=$null;error=$null;wall_ms=$null;gpu=$null}}
                    $state.entries=@($state.entries)+$extra;$state.message="Promoted $($promoted.Count) candidates to independent diagnostic variants";Save-BdbState $dir $state;continue
                };$state.message='No candidates met promotion criteria';Save-BdbState $dir $state
            };break
        }
        $e=$pending[0];$cases=if($e.stage -eq 'screen'){@($plan.screen_cases)}else{@($plan.cases)}
        $profile=$profileIndex[$e.profile_hash];if($null -eq $profile){throw 'Unknown profile in queue'}
        $resolved=Resolve-LabProfile $profile.profile;if($resolved.Hash -ne $e.profile_hash){throw 'Profile hash mismatch against installed resolver'}
        Assert-BdbQuota $dir $budget 16MB
        $e.attempt++;$e.run_id=New-RecordId 'run';$run=Join-Path $dir $e.run_id;[void](New-Item -ItemType Directory -Path $run)
        $e.status='running';$e.summary=$null;$e.error=$null;$state.active_id=$e.id;$state.message="Loading $($e.name)";Save-BdbState $dir $state
        $manifest=[ordered]@{schema_version=1;queue_id=$e.id;run_id=$e.run_id;attempt=$e.attempt;stage=$e.stage;name=$e.name;role=$e.role;profile_sha256=$resolved.Hash;profile=$resolved.Profile;argv=$resolved.Args;environment=$resolved.Env;logical_depth=$resolved.Depth;attention_visits=$resolved.Attention;recurrent_visits=$resolved.Recurrent;runtime_manifest_sha256=$verified.ManifestHash;model_sha256=$verified.ModelHash;expected_requests=$cases.Count*$s.repeats;started_utc=[DateTime]::UtcNow.ToString('o');ended_utc=$null;status='running';binary_sha256=$null;error=$null}
        Save-BdbJson (Join-Path $run 'manifest.json') $manifest
        [IO.File]::WriteAllText((Join-Path $run 'gpu.csv'),"sample_utc,device_timestamp,memory_used_mib,memory_free_mib,temperature_c,gpu_util_percent,power_w,clock_sm_mhz,clock_mem_mhz`n",[Text.UTF8Encoding]::new($false))
        $sw=[Diagnostics.Stopwatch]::StartNew();$samples=[Collections.Generic.List[object]]::new();$peaks=[pscustomobject]@{count=0;peak_vram=$null;min_free=$null;peak_temp=$null;dropped=0};$session=$null;$fatal=$null;$runStatus='complete';$done=0;$progressAt=-10000L;$r=$null;$diag='';$phase='startup'
        try{
            $guard.SetPhaseLimit(120);$session=Start-LabChild $resolved $verified;$guard.Attach($session.Gpu);$manifest.binary_sha256=$session.ExeHash;Save-BdbJson (Join-Path $run 'manifest.json') $manifest
            $guard.SetPhaseLimit(620);$tick={Assert-BdbActive $guard $session;Drain-BdbGpu $session $samples}.GetNewClosure();Wait-LabReady $session $tick;$guard.SetPhaseLimit(0)
            $phase='warmup';$warm=[pscustomobject]@{id='warmup';kind='warmup';category='warmup';suite='warmup';variant=0;target=64;generate=8;case=$null}
            $w=Invoke-BdbCase $warm $resolved.Profile $s $session $guard $samples 1 'warmup';Save-BdbResult $dir $run $w $s;Drain-BdbGpu $session $samples;Save-BdbSampleBatch $run $samples $peaks;if($w.fatal -or $w.row.status -ne 'ok'){$r=$w;throw ('Warmup failed: '+$w.row.error)}
            $phase='measured';for($rep=1;$rep -le $s.repeats;$rep++){
                foreach($item in $cases){
                    Assert-BdbActive $guard $session
                    # Reserve worst-case bounded HTTP response and archive coexistence before asking the model.
                    $rawPath=Join-Path $run 'transcripts.jsonl.partial';$rawBytes=if(Test-Path -LiteralPath $rawPath){(Get-Item -LiteralPath $rawPath).Length}else{0}
                    Assert-BdbQuota $dir $budget ($rawBytes+40MB)
                    # Save durable request rows every time; progress is just UI telemetry.
                    if($guard.ElapsedMs-$progressAt -ge 5000){Save-BdbJson (Join-Path $dir 'progress.json') ([ordered]@{queue_id=$e.id;name=$e.name;stage=$e.stage;request=$item.id;done=$done;total=$cases.Count*$s.repeats;elapsed_ms=$previousElapsed+$guard.ElapsedMs;utc=[DateTime]::UtcNow.ToString('o')});$progressAt=$guard.ElapsedMs}
                    $r=Invoke-BdbCase $item $resolved.Profile $s $session $guard $samples $rep 'measured';Save-BdbResult $dir $run $r $s;Drain-BdbGpu $session $samples;Save-BdbSampleBatch $run $samples $peaks;$done++
                    if($r.fatal){throw $r.row.error}
                }
            }
        }catch{
            $fatal=$_.Exception.Message
            # Only explicit conservative preflight rejection or request capacity skips are nonfatal. Unknown CUDA/server faults halt.
            if($null -eq $session -and ($fatal -like 'Conservative model/state/guard estimate*' -or $fatal -like 'Insufficient free host RAM for configured RAM-cache ceiling*')){$runStatus='skipped'}
            elseif($fatal -match 'BDB_STOP_REQUESTED|BDB_DEADLINE|BDB_QUOTA'){$runStatus='interrupted'}else{$runStatus='failed'}
        }finally{
            $guard.SetPhaseLimit(90)
            if($null -ne $session){
                try{Drain-BdbGpu $session $samples;$peaks.dropped=$session.Gpu.SampleDrops;Save-BdbSampleBatch $run $samples $peaks;$diag=$session.Server.Diagnostics();if($s.logging -eq 'diagnostic' -or $runStatus -ne 'complete'){[IO.File]::WriteAllText((Join-Path $run 'diagnostics.log'),$diag,[Text.UTF8Encoding]::new($false))}}catch{if(!$fatal){$fatal=$_.Exception.Message;$runStatus='failed'}}
                # Monitor until the owned server is no longer executing. Detach just before sampler disposal.
                try{$session.Client.Dispose();$session.Server.Dispose()}finally{$guard.Detach();$session.Gpu.Dispose()};$session=$null
            };$guard.SetPhaseLimit(0)
        }
        if($fatal){
            $request=if($null -ne $r){$r.row.request_id}else{''}
            $native=Get-BdbNativeFailure ([string]$diag)
            $code=if($null -ne $native){$native.code}else{Get-BdbFailureCode $fatal}
            Write-BdbCriticalEvent $dir $code $phase $fatal $e.id $e.run_id $request $native
        }
        # Release GPU before compression/scoring/reporting. A partial failure never overwrites earlier data.
        $raw=Join-Path $run 'transcripts.jsonl.partial';if((Test-Path -LiteralPath $raw) -and $runStatus -ne 'interrupted'){try{$len=(Get-Item -LiteralPath $raw).Length;Assert-BdbQuota $dir $budget ($len+[long]($len/100)+1MB);Compress-RecordFile $raw (Join-Path $run 'transcripts.jsonl.gz')}catch{if(!$fatal){$fatal=$_.Exception.Message};if($fatal -match 'BDB_QUOTA|BDB_STOP_REQUESTED|BDB_DEADLINE'){$runStatus='interrupted'}else{$runStatus='failed'}}}
        $rows=@(Read-BdbRows (Join-Path $run 'requests.jsonl'));$reference=@()
        $refEntry=@($state.entries|Where-Object{$_.stage -eq $e.stage -and $_.role -eq 'reference' -and $_.status -eq 'complete'}|Select-Object -First 1)
        if($refEntry.Count){$reference=@(Read-BdbRows (Join-Path (Join-Path $dir $refEntry[0].run_id) 'requests.jsonl'))}
        $summary=Get-BdbSummary $rows $reference $cases $s.repeats
        $sw.Stop();$e.wall_ms=[long]$sw.ElapsedMilliseconds;$e.gpu=$peaks;$e.summary=$summary;$e.error=$fatal;$e.status=$runStatus
        if($runStatus -eq 'complete' -and $summary.all.missing -gt 0){$e.status='failed';$runStatus='failed';$fatal='Incomplete measured request coverage';$e.error=$fatal}
        if($runStatus -eq 'complete' -and $summary.all.ok -eq 0){$e.status='skipped';$runStatus='skipped';$e.error='All measured cases skipped (capacity)'}
        $manifest.status=$runStatus;$manifest.ended_utc=[DateTime]::UtcNow.ToString('o');$manifest.error=$e.error
        Save-BdbJson (Join-Path $run 'manifest.json') $manifest;Save-BdbJson (Join-Path $run 'summary.json') $summary
        $state.active_id=$null;$state.elapsed_ms=$previousElapsed+$guard.ElapsedMs;$state.message="$($e.name): $runStatus";Save-BdbState $dir $state
        # CSV rebuilt only at campaign end (or clean pause/failure); JSON state powers the live dashboard.
        if($runStatus -eq 'interrupted'){throw $fatal};if($runStatus -eq 'failed'){throw $fatal};if($e.role -eq 'reference' -and $runStatus -ne 'complete'){throw 'Reference could not be measured; stop rather than rank incomparable candidates'}
        if($e.role -eq 'disabled' -and $resolved.Profile.generation.temperature -eq 0 -and $summary.all.paired -gt 0 -and ($summary.all.wins -gt 0 -or $summary.all.losses -gt 0)){throw 'Patched-disabled quality differs from the original reference at deterministic sampling; investigate before interpreting loop effects'}
        if(@($state.entries|Where-Object{$_.status -eq 'pending'}).Count){
            for($i=0;$i -lt $s.cooldown_seconds;$i++){Assert-BdbActive $guard $null;Start-Sleep -Seconds 1}
        }
    }
    $overall='complete';$exitCode=0;$state.message='All scheduled configurations processed. Review coverage and skipped cases.'
}catch{
    $msg=$_.Exception.Message;Write-Warning $msg
    if($msg -match 'BDB_STOP_REQUESTED|BDB_DEADLINE|BDB_QUOTA'){$overall='paused';$exitCode=0}else{$overall='failed';$exitCode=1}
    if($null -ne $state){$state.message=$msg}
    if($ownsState){
        try {
            Write-BdbCriticalEvent $dir (Get-BdbFailureCode $msg) 'campaign' $msg '' ''
        } catch {
            $overall='failed';$exitCode=1
            if($null -ne $state){$state.message=$msg+'; '+$_.Exception.Message}
        }
    }
}finally{
    if($session){try{if($guard){$guard.Detach()};Stop-LabChild $session}catch{Write-Warning $_}}
    if($ownsState -and $null -ne $state -and $null -ne $lock){try{if($guard){$state.elapsed_ms=[Math]::Max([long]$state.elapsed_ms,([long]$previousElapsed+$guard.ElapsedMs))};$state.status=$overall;$state.active_id=$null;Save-BdbState $dir $state;Export-BdbComparison $dir $state}catch{Write-Warning $_}}
    if($guard){$guard.Dispose()};if($lock){$lock.Dispose()}
}
exit $exitCode
