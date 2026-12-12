[CmdletBinding()]param([switch]$PreviewOnly,[switch]$NoBrowser)
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$homeDir=$PSScriptRoot;$runtime=(Split-Path -Parent $PSScriptRoot);$results=Join-Path $homeDir 'results';$port=18082;$origin="http://127.0.0.1:$port"
if(!$PreviewOnly -and ([IO.Path]::GetFullPath($homeDir)).TrimEnd('\') -ne 'F:\Bonsai-Loop4\v0.2.0\benchmark-lab'){throw 'Extract Benchmark Lab into F:\Bonsai-Loop4\v0.2.0\benchmark-lab or use -PreviewOnly for a no-GPU preview.'}
. (Join-Path $homeDir 'Runtime-Bridge.ps1');if($PreviewOnly){Import-BdbRuntime $runtime -Preview}else{Import-BdbRuntime $runtime}
Import-Module (Join-Path $homeDir 'Campaign-Core.psm1') -Global -Force
Confirm-BdbKit
Assert-LabPath $homeDir;if(!(Test-Path -LiteralPath $results)){[void](New-Item -ItemType Directory -Path $results)};Assert-LabPath $results
Add-Type -Path (Join-Path $homeDir 'LocalHttp.cs')
$token=[guid]::NewGuid().ToString('N')+[guid]::NewGuid().ToString('N');$http=[BonsaiBenchmark.LocalHttp]::new($port)
$catalog=Get-BdbCatalog;$catalog|Add-Member -NotePropertyName preview_only -NotePropertyValue ([bool]$PreviewOnly)
$launched=$null
function Reply-Json($r,$v,[int]$code=200){$r.Reply($code,'application/json; charset=utf-8',(Convert-BdbJson $v))}
function Test-Busy {
    if($null -ne $script:launched){try{if(!$script:launched.HasExited){return $true}}catch{}}
    $p=Join-Path $results 'worker.lock';if(!(Test-Path -LiteralPath $p)){return $false};Assert-LabPath $p
    try{$f=[IO.File]::Open($p,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$f.Dispose();return $false}catch [IO.IOException]{return $true}
}
function Launch-Worker([string]$id,[bool]$resume){
    if($PreviewOnly){throw 'Preview-only mode cannot start GPU workloads'};if(Test-Busy){throw 'A benchmark worker is already active'}
    if(!(Test-Path -LiteralPath $runtime -PathType Container)){throw 'Verified v0.2.0 runtime folder is missing. Complete its installation and supervised acceptance first.'};$path=Join-Path $homeDir 'Run-Campaign.ps1';Assert-LabPath $path
    $args=@('-NoProfile','-NonInteractive','-File',('"'+$path+'"'),'-CampaignId',$id,'-ApprovedLocalAcceptance');if($resume){$args+='-Resume'}
    $d=Get-BdbCampaignPath $results $id;$launchId='launch-'+[guid]::NewGuid().ToString('N');$out=Join-Path $d ($launchId+'.stdout.log');$err=Join-Path $d ($launchId+'.stderr.log')
    $script:launched=Start-Process -FilePath (Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe') -ArgumentList $args -WorkingDirectory $homeDir -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
    Save-BdbJson (Join-Path $d 'launch.json') ([ordered]@{pid=$script:launched.Id;start_ticks=$script:launched.StartTime.ToUniversalTime().Ticks.ToString();stdout=($launchId+'.stdout.log');stderr=($launchId+'.stderr.log');utc=[DateTime]::UtcNow.ToString('o')})
}
function Get-Status([string]$id){
    $dir=Get-BdbCampaignPath $results $id;$st=Read-BdbJson (Join-Path $dir 'state.json');$plan=Read-BdbPlan $dir
    $hard=$null;$prog=$null;$alive=$false
    if(Test-Path -LiteralPath (Join-Path $dir 'hard-stop.json')){$hard=Read-BdbJson (Join-Path $dir 'hard-stop.json')}
    if(Test-Path -LiteralPath (Join-Path $dir 'progress.json')){$prog=Read-BdbJson (Join-Path $dir 'progress.json')}
    if(Test-Path -LiteralPath (Join-Path $dir 'worker.json')){try{$w=Read-BdbJson (Join-Path $dir 'worker.json');$p=Get-Process -Id $w.pid -ErrorAction Stop;$alive=($p.StartTime.ToUniversalTime().Ticks.ToString() -eq $w.start_ticks -and !$p.HasExited)}catch{}}
    $launchError=$null;$launchAlive=$false
    if(Test-Path -LiteralPath (Join-Path $dir 'launch.json')){try{$l=Read-BdbJson (Join-Path $dir 'launch.json');$lp=Get-Process -Id $l.pid -ErrorAction SilentlyContinue;if($lp){$launchAlive=($lp.StartTime.ToUniversalTime().Ticks.ToString() -eq $l.start_ticks -and !$lp.HasExited)}
        if(!$launchAlive -and $l.stderr -cmatch '^launch-[a-f0-9]{32}\.stderr\.log$'){$ep=Join-Path $dir $l.stderr;if(Test-Path -LiteralPath $ep){$text=Read-BdbText $ep 1MB;$launchError=$text.Substring(0,[Math]::Min(4000,$text.Length))}}
    }catch{}}
    $events=@(Read-BdbRows (Join-Path $dir 'critical.jsonl') -AllowPartialTail | Select-Object -Last 25)
    $status=$st.status;if($hard){$status='safety-stop'}elseif($status -eq 'running' -and !$alive -and !$launchAlive){$status='review-required'}elseif($status -eq 'pending' -and !$launchAlive -and $launchError){$status='launch-failed'}
    [pscustomobject]@{id=$id;title=$plan.settings.title;status=$status;state=$st;progress=$prog;recent_incidents=$events;hard_stop=$hard;launch_error=$launchError;settings=$plan.settings;profiles=$plan.profiles;bank_sha256=$plan.bank_sha256;size_bytes=(Get-RecordBytes $dir);busy=(Test-Busy);worker_alive=$alive}
}
function Get-CampaignList {
    $arr=@();foreach($d in @(Get-ChildItem -LiteralPath $results -Directory | Where-Object Name -Match '^campaign-[0-9]{8}T[0-9]{9}Z-[a-f0-9]{8}$' | Sort-Object Name -Descending | Select-Object -First 100)){
        try{$st=Read-BdbJson (Join-Path $d.FullName 'state.json');$idx=Join-Path $d.FullName 'index.json';$title=if(Test-Path -LiteralPath $idx){(Read-BdbJson $idx).title}else{(Read-BdbPlan $d.FullName).settings.title};$arr+=[pscustomobject]@{id=$d.Name;title=$title;status=$st.status;updated_utc=$st.updated_utc}}catch{}}
    [pscustomobject]@{campaigns=$arr;busy=(Test-Busy);preview_only=[bool]$PreviewOnly}
}
function Get-RunDetails([string]$id,[string]$queueId){
    if($queueId -cnotmatch '^q[0-9]{4}$'){throw 'Invalid queue ID'};$dir=Get-BdbCampaignPath $results $id;$st=Read-BdbJson (Join-Path $dir 'state.json');$e=@($st.entries|Where-Object id -CEQ $queueId)
    if($e.Count -ne 1 -or $null -eq $e[0].run_id){throw 'No run available'};$rid=$e[0].run_id;if($rid -cnotmatch '^run-[0-9]{8}T[0-9]{9}Z-[a-f0-9]{8}$'){throw 'Invalid run ID'}
    $run=Join-Path $dir $rid;Assert-LabPath $run;$pl=Read-BdbPlan $dir;$rows=@(Read-BdbRows (Join-Path $run 'requests.jsonl') -AllowPartialTail | Select-Object -First 4000)
    $refRows=@();$ref=@($st.entries|Where-Object{$_.stage -eq $e[0].stage -and $_.role -eq 'reference' -and $_.status -eq 'complete'}|Select-Object -First 1);if($ref.Count -and $ref[0].run_id -cmatch '^run-[0-9]{8}T[0-9]{9}Z-[a-f0-9]{8}$'){$refRows=@(Read-BdbRows (Join-Path (Join-Path $dir $ref[0].run_id) 'requests.jsonl')|Select-Object -First 4000)}
    [pscustomobject]@{entry=$e[0];manifest=(Read-BdbJson (Join-Path $run 'manifest.json'));rows=$rows;reference_rows=$refRows;reference_run_id=$(if($ref.Count){$ref[0].run_id}else{$null});cases=$(if($e[0].stage -eq 'screen'){@($pl.screen_cases)}else{@($pl.cases)});limited=($rows.Count -ge 4000);run_id=$rid}
}
function Get-Transcript([string]$id,[string]$rid,[string]$request){
    if($rid -cnotmatch '^run-[0-9]{8}T[0-9]{9}Z-[a-f0-9]{8}$' -or $request -cnotmatch '^req-[a-f0-9]{32}$'){throw 'Invalid transcript ID'}
    $run=Join-Path (Get-BdbCampaignPath $results $id) $rid;Assert-LabPath $run;$p=Join-Path $run 'transcripts.jsonl.gz';$zip=$true;if(!(Test-Path -LiteralPath $p)){$p=Join-Path $run 'transcripts.jsonl.partial';$zip=$false};if(!(Test-Path -LiteralPath $p)){throw 'Transcript not retained (metrics mode or no response)'};Assert-LabPath $p
    $f=[IO.File]::Open($p,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete));$g=$null;$reader=$null
    try{$stream=$f;if($zip){$g=[IO.Compression.GZipStream]::new($f,[IO.Compression.CompressionMode]::Decompress);$stream=$g};$reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8);while(!$reader.EndOfStream){$line=$reader.ReadLine();try{$obj=ConvertFrom-Json -InputObject $line;if($obj.request_id -ceq $request){return $obj}}catch{}};throw 'Transcript not found'}finally{if($reader){$reader.Dispose()};if($g){$g.Dispose()};$f.Dispose()}
}
$pages=@{'/'=@('index.html','text/html');'/index.html'=@('index.html','text/html');'/app.js'=@('app.js','application/javascript');'/style.css'=@('style.css','text/css')}
$url="$origin/#$token";Write-Host "Benchmark Lab (loopback only): $url";Write-Host 'Keep this window open for the UI. Closing it does not stop the dedicated campaign worker.'
if(!$NoBrowser){Start-Process $url}
try{while($true){$r=$http.Accept();if($null -eq $r){Start-Sleep -Milliseconds 70;continue}
    try{
        if($r.Header('Host') -cne "127.0.0.1:$port"){$r.Reply(403,'text/plain','Invalid host');continue}
        if($r.Method -eq 'GET' -and $r.Target -ceq '/BonsaiLoopLab.ico'){
            # Static PNG-encoded ICO is packaged beside this script; normal HTML/JS remain fixed resources.
            $icon=Join-Path $homeDir 'BonsaiLoopLab.ico'
            if(!(Test-Path -LiteralPath $icon)){ $icon=Join-Path (Split-Path -Parent $homeDir) 'desktop/assets/BonsaiLoopLab.ico' }
            if(Test-Path -LiteralPath $icon){Assert-LabPath $icon;$r.ReplyBytes(200,'image/x-icon',[IO.File]::ReadAllBytes($icon))}else{$r.Reply(404,'text/plain','Not found')};continue
        }
        if($r.Method -eq 'GET' -and $pages.ContainsKey($r.Target)){$p=$pages[$r.Target];$r.Reply(200,($p[1]+'; charset=utf-8'),[IO.File]::ReadAllText((Join-Path (Join-Path $homeDir 'web') $p[0])));continue}
        if($r.Header('X-Lab-Token') -cne $token){$r.Reply(403,'text/plain','Invalid session token; reopen the launch URL');continue}
        if($r.Method -eq 'POST' -and ($r.Header('Origin') -cne $origin -or !$r.Header('Content-Type').StartsWith('application/json'))){$r.Reply(403,'text/plain','Invalid origin or content type');continue}
        $parts=$r.Target.Split('?');$path=$parts[0];$q=@{};if($parts.Count -eq 2){foreach($kv in $parts[1].Split('&')){$a=$kv.Split('=',2);if($a.Count -eq 2){$q[$a[0]]=[Uri]::UnescapeDataString($a[1])}}}
        if($r.Method -eq 'GET'){
            switch($path){
                '/api/catalog'{Reply-Json $r $catalog}
                '/api/campaigns'{Reply-Json $r (Get-CampaignList)}
                '/api/review'{Reply-Json $r (Get-Status $q['id'])}
                '/api/run'{Reply-Json $r (Get-RunDetails $q['id'] $q['queue'])}
                '/api/transcript'{Reply-Json $r (Get-Transcript $q['id'] $q['run'] $q['request'])}
                default{$r.Reply(404,'text/plain','Not found')}
            }
        }elseif($r.Method -eq 'POST'){
            [BonsaiBenchmark.JsonGuard]::Check($r.Body);$body=ConvertFrom-Json -InputObject $r.Body
            switch($path){
                '/api/preview'{$pl=New-BdbPlan $body;Reply-Json $r ([pscustomobject]@{candidate_count=$pl.candidate_count;grid_count=$pl.grid_count;unvisited=$pl.unvisited;queue=$pl.queue;profiles=@($pl.profiles|ForEach-Object{[pscustomobject]@{name=$_.name;role=$_.role;depth=$_.depth;hash=$_.hash;context=$_.profile.runtime.context;cache=$_.profile.runtime.cache_k;profile=$_.profile}});rejected=$pl.rejected;cases=$pl.cases.Count;screen_cases=$pl.screen_cases.Count;planned_requests=$pl.planned_requests;adaptive_max_additional_requests=$pl.adaptive_max_additional_requests;estimated_seconds=$pl.estimated_seconds})}
                '/api/start'{Assert-Keys $body @('settings','approved') 'start';if($PreviewOnly -or $body.approved -ne $true -or $body.approved -isnot [bool]){throw 'Local supervised acceptance must be explicitly confirmed'};if(Test-Busy){throw 'Worker busy'};$plan=New-BdbPlan $body.settings;$id=Initialize-BdbCampaign $results $plan;Launch-Worker $id $false;Reply-Json $r @{id=$id} 202}
                '/api/stop'{Assert-Keys $body @('id') 'stop';$status=Get-Status $body.id;if($status.status -ne 'running' -or !$status.worker_alive){throw 'Selected campaign is not running'};$d=Get-BdbCampaignPath $results $body.id;$p=Join-Path $d 'stop.request';if(!(Test-Path -LiteralPath $p)){[IO.File]::WriteAllText($p,[DateTime]::UtcNow.ToString('o'))};Reply-Json $r @{ok=$true}}
                '/api/resume'{Assert-Keys $body @('id','approved') 'resume';if($PreviewOnly -or $body.approved -isnot [bool] -or !$body.approved){throw 'Explicit local acceptance required'};$st=Get-Status $body.id;if($st.status -notin @('paused','pending') -or $st.hard_stop -or (Test-Busy)){throw 'Campaign cannot be resumed; review safety state'};Launch-Worker $body.id $true;Reply-Json $r @{id=$body.id} 202}
                default{$r.Reply(404,'text/plain','Not found')}
            }
        }else{$r.Reply(404,'text/plain','Not found')}
    }catch{try{Reply-Json $r @{error=$_.Exception.Message} 400}catch{}}finally{$r.Dispose()}
}}finally{$http.Dispose()}
