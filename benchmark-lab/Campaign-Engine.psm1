# Model-facing benchmark adapters. All generated outputs are data, never executed.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$script:Utf8=[Text.UTF8Encoding]::new($false)
Import-Module (Join-Path $PSScriptRoot 'Research-Policy.psm1')
# Fixed raw token fixtures can be reused across profiles of the verified same checkpoint.
$script:RawTokenCache=@{}
function Assert-BdbActive($Guard,$Session){
    $Guard.Beat();if($Guard.StopRequested){throw 'BDB_STOP_REQUESTED'};if($Guard.DeadlineReached){throw 'BDB_DEADLINE'};if($null -ne $Session){Assert-LabSafety $Session}
}
function Add-BdbLine([string]$Path,$Object){
    $text=(Convert-BdbJson $Object)+"`n";$b=$script:Utf8.GetBytes($text);$f=[IO.File]::Open($Path,[IO.FileMode]::Append,[IO.FileAccess]::Write,[IO.FileShare]::Read);try{$f.Write($b,0,$b.Length);$f.Flush($true)}finally{$f.Dispose()}
}
function Assert-BdbQuota([string]$Dir,[long]$Budget,[long]$Reserve){
    $limits=Get-BdbDiagnosticLimits
    $used=Get-RecordBytes $Dir
    $total=Get-RecordBytes (Split-Path -Parent $Dir)
    $free=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($Dir)).AvailableFreeSpace
    if($used+$Reserve -gt $Budget -or $total+$Reserve -gt $limits.RootLimit){throw "BDB_QUOTA: used $used, all campaigns $total, reserve $Reserve, campaign limit $Budget"}
    # Keep the older runtime safety margin if it is more conservative than D1.
    if($free-$Reserve -lt [Math]::Max(2GB,$limits.FreeReserve)){throw 'BDB_QUOTA: free space reserve would be breached'}
}
function Drain-BdbGpu($Session,$Samples){foreach($g in $Session.Gpu.Drain()){$Samples.Add($g)}}
function Send-Bdb($Session,$Guard,[string]$Endpoint,$Payload,[int]$Timeout,$Samples){
    Assert-BdbActive $Guard $Session;$body=Convert-BdbJson $Payload;$content=[Net.Http.StringContent]::new($body,[Text.Encoding]::UTF8,'application/json');$resp=$null
    $tick={Assert-BdbActive $Guard $Session;Drain-BdbGpu $Session $Samples}.GetNewClosure()
    $Guard.SetPhaseLimit($Timeout+20);$sw=[Diagnostics.Stopwatch]::StartNew()
    try{$resp=Wait-LabTask $Session ($Session.Client.PostAsync($Endpoint,$content)) $Timeout $tick;$raw=$resp.Content.ReadAsStringAsync().GetAwaiter().GetResult();$sw.Stop();if(!$resp.IsSuccessStatusCode){throw ('HTTP '+[int]$resp.StatusCode+': '+$raw.Substring(0,[Math]::Min(300,$raw.Length)))};$parsed=ConvertFrom-Json -InputObject $raw
        return [pscustomobject]@{data=$parsed;duration_ms=$sw.Elapsed.TotalMilliseconds;request_hash=(Get-LabHash $body);response_hash=(Get-LabHash $raw)}
    }finally{$Guard.SetPhaseLimit(0);if($resp){$resp.Dispose()};$content.Dispose()}
}
function Get-BdbTokens($Session,$Guard,[string]$Text,$Samples,[bool]$ParseSpecial=$false){$r=Send-Bdb $Session $Guard 'tokenize' ([ordered]@{content=$Text;add_special=$false;parse_special=$ParseSpecial;with_pieces=$false}) 60 $Samples;return @($r.data.tokens)}
function Get-BdbRawPrompt($Session,$Guard,[int]$Count,$Samples){
    if($script:RawTokenCache.ContainsKey($Count)){return @($script:RawTokenCache[$Count])}
    $text=('Synthetic benchmark row: item 17, amount 29, region North. The report verifies the source records. ' * ([int][Math]::Ceiling($Count/10)+10));$tok=@(Get-BdbTokens $Session $Guard $text $Samples);if($tok.Count -lt $Count){throw 'Tokenizer returned too few tokens for raw workload'};$script:RawTokenCache[$Count]=@($tok[0..($Count-1)]);return @($script:RawTokenCache[$Count])
}
function Get-BdbContextText($Session,$Guard,$Case,[int]$Target,[int]$Cap,$Samples){
    # Target is allocated total context, not claimed input tokens. Reserve generation and a wrapper allowance.
    $want=$Target-$Cap-96;if($want -lt 256){throw 'BDB_CAPACITY: insufficient context for long-context test'}
    $line='UNRELATED archived record: item ZZZ, status archived, amount 11, region West.'
    $one=@(Get-BdbTokens $Session $Guard (($line+"`n")*8) $Samples).Count/8.0
    $n=[int][Math]::Max(4,[Math]::Floor(($want-120)/[Math]::Max(1,$one)))
    $a=@($Case.anchors);$shift=[int]$Case.placement
    # Put one anchor near 10%, 50%, 90% rather than clustering evidence near the front.
    # Vary irrelevant record identifiers; no extra target facts or model-generated code.
    for($attempt=0;$attempt -lt 3;$attempt++){
        $parts=[Collections.Generic.List[string]]::new();$positions=@([int][Math]::Floor($n*.1),[int][Math]::Floor($n*.5),[int][Math]::Floor($n*.9));$index=0
        for($i=0;$i -lt $n;$i++){
            while($index -lt 3 -and $i -ge $positions[$index]){$parts.Add($a[($shift+$index)%3]);$index++}
            $parts.Add(('UNRELATED archived record: item ZZZ{0:D6}, status archived, amount 11, region West.' -f $i))
        }
        while($index -lt 3){$parts.Add($a[($shift+$index)%3]);$index++};$parts.Add($Case.prompt)
        $text=$parts -join "`n";$count=@(Get-BdbTokens $Session $Guard $text $Samples).Count
        if($count -le $want -and $count -ge ($want-128)){return $text}
        $n=[int][Math]::Max(4,[Math]::Floor($n*($want-64)/[Math]::Max(1,$count)))
    }
    throw 'BDB_CAPACITY: could not construct input near the requested context budget'
}
function New-BdbMessages($Case,[string]$Prompt,$Profile){
    $m=[Collections.Generic.List[object]]::new()
    if($Profile.reasoning.prompt_profile -eq 'evidence-first'){$m.Add([ordered]@{role='system';content='Check that the provided facts and requirements are sufficient. Identify missing prerequisites rather than inventing them. Verify supported conclusions against requirements and proceed. Reopen only when new evidence or a specific contradiction warrants it.'})}
    $m.Add([ordered]@{role='user';content=$Prompt})
    if($null -ne (Get-BdbValue $Case 'prior_answer')){$m.Add([ordered]@{role='assistant';content=$Case.prior_answer});$m.Add([ordered]@{role='user';content=$Case.challenge})}
    return $m.ToArray()
}
function Get-BdbWorkload($Item,$Profile,$Settings,$Session,$Guard,$Samples,[int]$Repeat){
    $cap=[int]$Settings.max_tokens;$ctx=$Profile.runtime.context;$seed=[int]($Settings.seed+$Repeat-1);$cache=$false;$expected=$null;$messages=$null;$rawCount=$null;$gen=$null;$prompt=$null
    if($Item.kind -in @('raw','cache-cold','cache-warm','warmup')){
        $target=[int]$Item.target;$gen=if($Item.kind -like 'cache-*'){32}else{[int]$Item.generate};if($target+$gen+4 -gt $ctx){throw 'BDB_CAPACITY: fixed token workload does not fit configured context'}
        $tokens=@(Get-BdbRawPrompt $Session $Guard $target $Samples)
        $cache=$Item.kind -eq 'cache-warm';if($cache){# Identical prefix, one differing final token; use another known valid token.
            $old=$tokens[-1];$replacement=@($tokens|Where-Object{$_ -ne $old}|Select-Object -First 1);if(!$replacement.Count){throw 'No distinct token for cache test'};$tokens[-1]=$replacement[0]
        }
        $payload=[ordered]@{prompt=$tokens;n_predict=$gen;temperature=0;seed=$seed;ignore_eos=$true;cache_prompt=$cache;stream=$false;return_tokens=$false;timings_per_token=$false}
        return [pscustomobject]@{endpoint='completion';payload=$payload;expected=$null;raw_count=$target;fixed_gen=$gen;cache=$cache;cap=$gen;prompt_hash=(Get-LabHash (Convert-BdbJson $tokens))}
    }
    if($Item.kind -eq 'quality'){
        $expected=$Item.case;$prompt=$expected.prompt
        if($Item.category -eq 'context'){if($Item.target -gt $ctx){throw 'BDB_CAPACITY: requested context depth exceeds allocated context'};$prompt=Get-BdbContextText $Session $Guard $expected $Item.target $cap $Samples}
    }else{
        $cap=[Math]::Min(512,$Profile.generation.max_tokens)
        switch($Item.kind){
            'copy'{$str=(1..20|ForEach-Object{ 'ALPHA, BETA, GAMMA, DELTA;' }) -join ' ';$prompt="Copy this string exactly once. No commentary or Markdown.`n$str";$expected=[pscustomobject]@{scorer='verbatim';expected=$str}}
            'code'{$str=(1..12|ForEach-Object{"SELECT COUNT(*) AS Total FROM Sales WHERE Region = 'North';"}) -join "`n";$result=$str.Replace('North','South');$prompt="Replace every North with South in the following SQL text. Output only the resulting SQL, no code fences.`n$str";$expected=[pscustomobject]@{scorer='code_edit';expected=$result}}
            'novel'{$prompt='A report has 81 units, a third is removed, 13 added, then 9 removed. Return only the integer remaining.';$expected=[pscustomobject]@{scorer='integer';expected=58}}
            default{throw 'Unknown benchmark kind'}
        }
    }
    $messages=@(New-BdbMessages $expected $prompt $Profile)
    if($ctx-$cap -lt 128){throw 'BDB_CAPACITY: insufficient input allowance'}
    # Check exact template/token length when the conservative byte estimate is near capacity or when testing long context.
    $kwargs=[ordered]@{};if($Settings.thinking -eq 'direct'){$kwargs.enable_thinking=$false}
    $messageBytes=[Text.Encoding]::UTF8.GetByteCount((Convert-BdbJson $messages))
    if($Item.category -eq 'context' -or $messageBytes+256+$cap -gt $ctx){
        $templ=Send-Bdb $Session $Guard 'apply-template' ([ordered]@{messages=$messages;chat_template_kwargs=$kwargs}) 60 $Samples
        $n=@(Get-BdbTokens $Session $Guard ([string]$templ.data.prompt) $Samples $true).Count
        if($n+$cap+16 -gt $ctx){throw 'BDB_CAPACITY: tokenized prompt plus answer reserve exceeds allocated context'}
        if($Item.category -eq 'context' -and ($n+$cap -gt $Item.target -or $n -lt ($Item.target-$cap)*.80)){throw 'BDB_CAPACITY: actual templated input not within requested context band'}
    }
    $payload=[ordered]@{messages=$messages;stream=$false;temperature=$Profile.generation.temperature;seed=$seed;max_tokens=$cap;cache_prompt=$false;timings_per_token=$false;reasoning_budget_tokens=$Profile.reasoning.budget}
    if($Settings.thinking -eq 'direct'){$payload.chat_template_kwargs=$kwargs}
    return [pscustomobject]@{endpoint='v1/chat/completions';payload=$payload;expected=$expected;raw_count=$null;fixed_gen=$null;cache=$false;cap=$cap;prompt_hash=(Get-LabHash (Convert-BdbJson $messages))}
}
function Invoke-BdbCaseExchange($Work,[int]$Timeout,[scriptblock]$Send,[scriptblock]$Admit=$null,$QualifiedPolicy=$null,[scriptblock]$Observe=$null){
    # The worker does not yet create a live QualifiedPolicy. Host tests use this
    # exact exchange path with stubs; the existing normal send is unchanged.
    Invoke-BdbR2Request $Work $Timeout $Send $Admit $QualifiedPolicy $Observe
}
function Invoke-BdbCase($Item,$Profile,$Settings,$Session,$Guard,$Samples,[int]$Repeat,[string]$Phase){
    $row=[pscustomobject][ordered]@{schema_version=2;speculation_type=$Profile.speculation.type;thinking_mode=$Settings.thinking;reasoning_budget=$Profile.reasoning.budget;semantic_correct=$null;format_only=$null;cache_reused=$null;request_id=('req-'+[guid]::NewGuid().ToString('N'));test_id=$Item.id;pair_key=($Item.id+'|'+$Repeat+'|'+($Settings.seed+$Repeat-1));suite=$Item.suite;category=$Item.category;pair_type=$(Get-BdbValue (Get-BdbValue $Item 'case') 'pair_type');variant=$Item.variant;repeat=$Repeat;phase=$Phase;seed=$Settings.seed+$Repeat-1;target=$Item.target;status='error';error=$null;duration_ms=$null;prompt_n=$null;cache_n=$null;prompt_ms=$null;predicted_n=$null;predicted_ms=$null;prompt_tps=$null;decode_tps=$null;spec_proposed=$null;spec_accepted=$null;finish_reason=$null;reasoning_chars=$null;reasoning_tokens_estimate=$null;correct=$null;score_reason=$null;output_cap=$null;context_tokens=$null;prompt_hash=$null;request_hash=$null;response_hash=$null;transcript_ref=$null;transcript_status='none';output_sha256=$null;started_utc=[DateTime]::UtcNow.ToString('o')}
    $transcript=$null;$fatal=$false
    try{
        Require-BdbR2ProfileGate $Profile
        $w=Get-BdbWorkload $Item $Profile $Settings $Session $Guard $Samples $Repeat;$row.output_cap=$w.cap;$row.prompt_hash=$w.prompt_hash
        $send={param($ep,$payload,$seconds) Send-Bdb $Session $Guard $ep $payload $seconds $Samples}.GetNewClosure()
        $exchange=Invoke-BdbCaseExchange $w $Settings.timeout_seconds $send
        if($exchange.Error){throw $exchange.Error}
        $r=$exchange.Selected;$row.duration_ms=$r.duration_ms;$row.request_hash=$r.request_hash;$row.response_hash=$r.response_hash;$o=$r.data;$tim=$o.timings
        foreach($pair in @(@('prompt_n','prompt_n'),@('cache_n','cache_n'),@('prompt_ms','prompt_ms'),@('predicted_n','predicted_n'),@('predicted_ms','predicted_ms'),@('prompt_tps','prompt_per_second'),@('decode_tps','predicted_per_second'),@('spec_proposed','draft_n'),@('spec_accepted','draft_n_accepted'))){$row.($pair[0])=Get-BdbValue $tim $pair[1]}
        if($null -eq $row.prompt_n -or $null -eq $row.predicted_n -or $null -eq $row.cache_n){throw 'Missing pinned API timings counters'}
        foreach($field in @('prompt_n','predicted_n','cache_n','prompt_ms','predicted_ms','prompt_tps','decode_tps')){
            $value=$row.$field;if($null -eq $value -or $value -is [string] -or $value -is [bool] -or [double]::IsNaN([double]$value) -or [double]::IsInfinity([double]$value) -or $value -lt 0){throw "Malformed pinned API timing: $field"}
        }
        foreach($field in @('prompt_n','predicted_n','cache_n')){if([Math]::Floor($row.$field) -ne $row.$field){throw "Nonintegral timing count: $field"}}
        if($null -ne $row.spec_proposed -or $null -ne $row.spec_accepted){if($null -eq $row.spec_proposed -or $null -eq $row.spec_accepted -or $row.spec_proposed -lt 0 -or $row.spec_accepted -lt 0 -or $row.spec_accepted -gt $row.spec_proposed){throw 'Malformed speculation counters'}}
        $row.context_tokens=$row.prompt_n+$row.cache_n+$row.predicted_n
        if(!$w.cache -and $row.cache_n -gt 0){throw 'Cold request unexpectedly reused cache; do not compare'}
        if($w.cache){$row.cache_reused=($row.cache_n -gt 0)}
        if($row.context_tokens -gt $Profile.runtime.context){throw 'Actual context exceeded allocated context'}
        $answer='';$reason=''
        if($w.endpoint -eq 'completion'){
            $answer=[string]$o.content;$row.finish_reason=Get-BdbValue $o 'stop_type'
            if((Get-BdbValue $o 'truncated') -eq $true -or $row.predicted_n -ne $w.fixed_gen -or ($row.prompt_n+$row.cache_n) -ne $w.raw_count){throw 'Fixed workload token count mismatch or truncation'}
        }else{
            $choice=$o.choices[0];$row.finish_reason=Get-BdbValue $choice 'finish_reason';$answer=[string](Get-BdbValue $choice.message 'content');$reason=[string](Get-BdbValue $choice.message 'reasoning_content')
            if($Settings.thinking -eq 'direct' -and ($reason.Length -gt 0 -or $answer -match '<think>')){throw 'Direct-answer mode returned exposed reasoning; template did not honor request'}
            $reasonValue=Get-BdbValue $choice.message 'reasoning_content';if($null -ne $reasonValue){$row.reasoning_chars=$reason.Length}
        }
        if($null -ne $w.expected){$score=Test-BdbAnswer $w.expected $answer;$row.correct=$score.correct;$row.semantic_correct=$score.semantic_correct;$row.format_only=$score.format_only;$row.score_reason=$score.reason}
        if($Item.category -eq 'context' -and ($row.prompt_n+$row.cache_n+$w.cap -gt $Item.target -or ($row.prompt_n+$row.cache_n) -lt ($Item.target-$w.cap)*.80)){throw 'Actual context workload outside validated depth band'}
        # Do not log full native response prompt or duplicated generation settings. Preserve generated content exactly.
        $transcript=[ordered]@{request_id=$row.request_id;test_id=$row.test_id;response_hash=$row.response_hash;answer=$answer;reasoning=$reason;finish_reason=$row.finish_reason;tool_calls=$(if($w.endpoint -ne 'completion'){Get-BdbValue $choice.message 'tool_calls'}else{$null})}
        $row.status='ok'
    }catch{$row.error=$_.Exception.Message;if($row.error.StartsWith('BDB_CAPACITY:')){$row.status='skipped'}else{$fatal=$true}}
    return [pscustomobject]@{row=$row;transcript=$transcript;fatal=$fatal}
}
function Save-BdbSampleBatch([string]$Dir,$Samples,$Peaks){
    foreach($g in $Samples){$Peaks.count++;if($null -eq $Peaks.peak_vram -or $g.used -gt $Peaks.peak_vram){$Peaks.peak_vram=$g.used};if($null -eq $Peaks.min_free -or $g.free -lt $Peaks.min_free){$Peaks.min_free=$g.free};if($null -eq $Peaks.peak_temp -or $g.temp -gt $Peaks.peak_temp){$Peaks.peak_temp=$g.temp}}
    if($Samples.Count){$s=($Samples|ForEach-Object{$_.utc+','+$_.line}) -join "`n";[IO.File]::AppendAllText((Join-Path $Dir 'gpu.csv'),$s+"`n",$script:Utf8);$Samples.Clear()}
}
function Save-BdbResult([string]$Campaign,[string]$Run,$Result,$Settings){
    $row=$Result.row;$raw=Join-Path $Run 'transcripts.jsonl.partial';$budget=[long]$Settings.storage_mib*1MB
    $recordText=$null;if($Settings.logging -ne 'metrics' -and $null -ne $Result.transcript){$recordText=Convert-BdbJson $Result.transcript;$row.output_sha256=Get-LabHash ([string]$Result.transcript.answer);$row.transcript_ref='transcripts.jsonl.gz#'+$row.request_id;$row.transcript_status='retained'}
    if($null -ne $Result.transcript -and $null -eq $row.output_sha256){$row.output_sha256=Get-LabHash ([string]$Result.transcript.answer);$row.transcript_status='disabled'}
    $rawSize=if(Test-Path -LiteralPath $raw){(Get-Item -LiteralPath $raw).Length}else{0};$next=if($null -ne $recordText){$script:Utf8.GetByteCount($recordText)+1}else{0}
    try{Assert-BdbQuota $Campaign $budget ($rawSize+2*$next+8MB)}catch{
        # Preserve a bounded metric record if a response exceeds the preflight reserve. Never silently omit the transcript.
        $row.transcript_status='quota_not_saved';$row.transcript_ref=$null
        if([IO.DriveInfo]::new([IO.Path]::GetPathRoot($Campaign)).AvailableFreeSpace -gt 2GB){Add-BdbLine (Join-Path $Run 'requests.jsonl') $row}
        throw
    }
    if($null -ne $recordText){Add-BdbLine $raw $Result.transcript}
    Add-BdbLine (Join-Path $Run 'requests.jsonl') $row
}
Export-ModuleMember -Function *-Bdb*
