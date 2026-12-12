[CmdletBinding()]
param([Parameter(Mandatory=$true)][string[]]$Profile,[ValidateSet('smoke','quality','copy','mixed','prefill')][string]$Suite='smoke',[ValidateRange(1,10000)][int]$Repeats=3,[ValidateSet('cold','warm')][string]$Cache='cold',[ValidateRange(1,1800)][int]$RequestTimeoutSeconds=600,[switch]$DryRun,[switch]$ApprovedLocalAcceptance)
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
Import-Module (Join-Path $PSScriptRoot 'Lab.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Benchmark-Recorder.psm1') -Force
$resolved=@($Profile|ForEach-Object{Get-LabProfile $_})
$fixturePath=Join-Path $PSScriptRoot "fixtures/$Suite.json"
$fixtures=Read-LabJson $fixturePath
if($fixtures.cases -isnot [array] -or -not $fixtures.cases.Count){throw 'Empty benchmark suite'}
$ids=@{};foreach($case in $fixtures.cases){if($ids.ContainsKey($case.id)){throw 'Duplicate fixture ID'};$ids[$case.id]=$true}
# Preserve explicit order; order-swapped runs are supplied as e.g. reference,loop4,loop4,reference.
if($DryRun){foreach($p in $resolved){[pscustomobject]@{name=$p.Name;hash=$p.Hash;depth=$p.Depth;attention=$p.Attention;recurrent=$p.Recurrent;argv=$p.Args;environment=$p.Env;cases=$fixtures.cases.Count;repeats=$Repeats;cache=$Cache}|ConvertTo-Json -Depth 10};return}
if(-not $ApprovedLocalAcceptance){throw 'First validate v0.1 and v0.2 interactively. Supply -ApprovedLocalAcceptance only after owner approves managed tests.'}
$verified=Confirm-LabPackage
$root=Split-Path -Parent $PSScriptRoot;$resultRoot=Join-Path $root 'results'
if(-not(Test-Path -LiteralPath $resultRoot)){New-Item -ItemType Directory -Path $resultRoot | Out-Null};Assert-LabPath $resultRoot
$campaignId=New-RecordId 'campaign';$campaign=Join-Path $resultRoot $campaignId;New-Item -ItemType Directory -Path $campaign | Out-Null
$budget=[long](($resolved|ForEach-Object{$_.Profile.logging.campaign_budget_mib}|Measure-Object -Minimum).Minimum)*1MB
Copy-Item -LiteralPath $fixturePath -Destination (Join-Path $campaign 'fixtures.json')
$fixtureHash=(Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
Save-RecordJson (Join-Path $campaign 'campaign.json') ([ordered]@{schema_version=1;campaign_id=$campaignId;suite=$Suite;fixture_sha256=$fixtureHash;profiles=@($resolved|ForEach-Object{$_.Hash});repeats=$Repeats;cache=$Cache;budget_bytes=$budget;created_utc=[DateTime]::UtcNow.ToString('o')})
Write-Host "Campaign: $campaign"
foreach($p in $resolved){
    $m=[ordered]@{schema_version=1;recorder_version='0.2.0';campaign_id=$campaignId;run_id=$null;profile_name=$p.Name;profile_sha256=$p.Hash;profile=$p.Profile;argv=$p.Args;environment=$p.Env;logical_depth=$p.Depth;attention_visits=$p.Attention;recurrent_visits=$p.Recurrent;model_sha256=$verified.ModelHash;package_manifest_sha256=$verified.ManifestHash;binary_sha256=$null;suite=$Suite;fixture_sha256=$fixtureHash;repeats=$Repeats;cache_state_requested=$Cache;status='running';started_utc=$null;ended_utc=$null;hardware=$null;pid=$null}
    $rec=New-Recorder $campaign $p.Name $p $m $budget;$rec.Expected=1+$Repeats*$fixtures.cases.Count
    $session=$null;$status='incomplete';$errorText='';$diagnostics=''
    try{
        $session=Start-LabChild $p $verified
        $m.binary_sha256=$session.ExeHash;$m.argv=$session.Args;$m.pid=$session.Server.Id;$m.hardware=[ordered]@{gpu='NVIDIA GeForce RTX 3070';driver=(& (Get-Command nvidia-smi.exe).Source --query-gpu=driver_version --format=csv,noheader);os=$session.Os.Caption;total_ram_kib=$session.Os.TotalVisibleMemorySize;available_ram_kib=$session.Os.FreePhysicalMemory}
        Save-RecordJson (Join-Path $rec.Path 'manifest.json') $m
        Write-RecordJson (Join-Path $rec.Path 'events.jsonl') ([ordered]@{event='server_started';utc=[DateTime]::UtcNow.ToString('o');pid=$session.Server.Id})
        $tick={Collect-RecordGpu $rec $session}.GetNewClosure()
        Wait-LabReady $session $tick
        Write-RecordJson (Join-Path $rec.Path 'events.jsonl') ([ordered]@{event='server_ready';utc=[DateTime]::UtcNow.ToString('o')})
        $cases=@([pscustomobject]@{id='warmup';messages=@([pscustomobject]@{role='user';content='Reply with the number 7.'});expected='7'})+@($fixtures.cases)
        for($repeat=0;$repeat -le $Repeats;$repeat++){
            $selected=if($repeat -eq 0){@($cases[0])}else{@($fixtures.cases)}
            foreach($case in $selected){
                Assert-LabSafety $session;Collect-RecordGpu $rec $session
                # Bounded response buffer + compressed/raw coexistence. Reserve worst-case client response, not avg bytes/token.
                $rawPartial=Join-Path $rec.Path 'transcripts.jsonl.partial';$rawBytes=if(Test-Path -LiteralPath $rawPartial){(Get-Item -LiteralPath $rawPartial).Length}else{0}
                Assert-RecordQuota $rec ($rawBytes+40MB+$rec.DiagnosticBytes)
                $messages=@($case.messages)
                if($p.Profile.reasoning.prompt_profile -eq 'evidence-first'){$messages=@([ordered]@{role='system';content='Check whether supplied facts and requirements are sufficient. Identify missing prerequisites rather than inventing them. Verify supported conclusions against requirements and proceed. Reopen only when new evidence or a specific contradiction warrants it.'})+$messages}
                $payload=[ordered]@{messages=$messages;stream=$false;temperature=$p.Profile.generation.temperature;seed=$p.Profile.generation.seed;max_tokens=$p.Profile.generation.max_tokens;cache_prompt=($Cache -eq 'warm');timings_per_token=$false;reasoning_budget_tokens=$p.Profile.reasoning.budget}
                $body=ConvertTo-Json -InputObject $payload -Depth 20 -Compress
                $row=[ordered]@{schema_version=1;campaign_id=$campaignId;run_id=$rec.Id;request_id=(New-RecordId 'req');test_id=$case.id;repeat=$repeat;phase=$(if($repeat -eq 0){'warmup'}else{'measured'});profile_sha256=$p.Hash;seed=$payload.seed;cache_state=$Cache;started_utc=[DateTime]::UtcNow.ToString('o');duration_ms=$null;ttft_ms=$null;prompt_n=$null;cache_n=$null;prompt_ms=$null;predicted_n=$null;predicted_ms=$null;prompt_tps=$null;decode_tps=$null;spec_proposed=$null;spec_accepted=$null;finish_reason=$null;budget_hit=$null;reasoning_chars=$null;correct=$null;score=$null;evaluator_version='exact-v1';output_sha256=$null;transcript_ref=$null;status='error';error_code=$null;request_sha256=(Get-LabHash $body);context_tokens=$null;server_working_set_bytes=$null;host_free_ram_kib=$null;timings=$null}
                $raw='';$response=$null;$content=$null;$sw=[Diagnostics.Stopwatch]::StartNew();$requestError=$null
                try{
                    $content=[Net.Http.StringContent]::new($body,[Text.Encoding]::UTF8,'application/json')
                    $response=Wait-LabTask $session ($session.Client.PostAsync('v1/chat/completions',$content)) $RequestTimeoutSeconds $tick
                    $raw=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult();$sw.Stop();$row.duration_ms=$sw.Elapsed.TotalMilliseconds
                    if(-not $response.IsSuccessStatusCode){throw "HTTP $([int]$response.StatusCode)"}
                    $out=ConvertFrom-Json -InputObject $raw;$tim=Get-RecordValue $out 'timings';$row.timings=$tim
                    foreach($pair in @(@('prompt_n','prompt_n'),@('cache_n','cache_n'),@('prompt_ms','prompt_ms'),@('predicted_n','predicted_n'),@('predicted_ms','predicted_ms'),@('prompt_tps','prompt_per_second'),@('decode_tps','predicted_per_second'),@('spec_proposed','draft_n'),@('spec_accepted','draft_n_accepted'))){$row[$pair[0]]=Get-RecordValue $tim $pair[1]}
                    if($null -eq $row.predicted_n -or $null -eq $row.prompt_n){throw 'Server timings schema missing required counters'}
                    if($null -ne $row.cache_n){$row.context_tokens=$row.prompt_n+$row.cache_n+$row.predicted_n}
                    if($Cache -eq 'cold' -and $null -ne $row.cache_n -and $row.cache_n -gt 0){throw 'Cold request reported cached tokens; do not compare as cold'}
                    $choice=$out.choices[0];$row.finish_reason=Get-RecordValue $choice 'finish_reason';$answer=Get-RecordValue $choice.message 'content';$reason=Get-RecordValue $choice.message 'reasoning_content'
                    if($null -ne $reason){$row.reasoning_chars=([string]$reason).Length}
                    $expected=Get-RecordValue $case 'expected';if($null -ne $expected){$row.correct=(([string]$answer).Trim() -ceq ([string]$expected).Trim());$row.score=[int]$row.correct}
                    $row.status='ok'
                }catch{$sw.Stop();$row.duration_ms=$sw.Elapsed.TotalMilliseconds;$row.error_code=$_.Exception.Message;$requestError=$row.error_code}
                finally{if($response){$response.Dispose()};if($content){$content.Dispose()}}
                if($raw){$row.output_sha256=Get-LabHash $raw}
                $row.server_working_set_bytes=$session.Server.WorkingSet;$row.host_free_ram_kib=(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory
                Save-RecordRequest $rec $row $raw
                if($requestError){throw $requestError}
                Write-Host "$($p.Name) $($row.phase) $($case.id) repeat $repeat : $($row.decode_tps) t/s"
            }
        }
        $status='complete'
    }catch{$errorText=$_.Exception.Message;Write-Warning $errorText}
    finally{
        if($session){try{Collect-RecordGpu $rec $session}catch{$status='incomplete';$errorText+='; '+$_.Exception.Message};$diagnostics=$session.Server.Diagnostics();Stop-LabChild $session}
        Complete-Recorder $rec $status $errorText $diagnostics | Out-Host
    }
    # Cool down between configurations. The next launch still runs all guards.
    Start-Sleep -Seconds 10
}
