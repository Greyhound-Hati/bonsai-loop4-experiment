# CPU-only source adapter: one existing scheduler, no second worker or subprocess.
# Policy input is an internally constructed qualified capability, never raw profile JSON.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
function Copy-BdbR2Body([Collections.IDictionary]$Body){
    $out=[ordered]@{};foreach($k in $Body.Keys){$out[$k]=$Body[$k]}
    $out.messages=@($Body.messages|ForEach-Object{ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $_ -Depth 20 -Compress)})
    return $out
}
function Require-BdbR2ProfileGate($Profile){
    if($null -ne $Profile.PSObject.Properties['research_r2']){
        throw 'BDB_R2_UNVERIFIED: live candidate activation requires a later build-bound capability and owner acceptance.'
    }
}
function Test-BdbR2Type($Value,[string]$Type){
    switch -CaseSensitive ($Type){
        'string' {return ($Value -is [string])}
        'object' {return ($Value -is [pscustomobject])}
        'array' {return ($Value -is [array])}
        'integer' {return ($Value -is [int] -or $Value -is [long])}
        'boolean' {return ($Value -is [bool])}
        'number' {return ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal])}
        'null' {return ($null -eq $Value)}
        default {throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
    }
}
function Test-BdbR2Schema($Shape,$Value,[int]$Depth=0,[switch]$SupportOnly){
    if($Depth -gt 12 -or $Shape -isnot [pscustomobject]){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
    $typ=Get-BdbValue $Shape 'type'
    $keys=@(foreach($p in $Shape.PSObject.Properties){$p.Name})
    $common=@('type','description')
    if($typ -ceq 'object'){
        if(@($keys|Where-Object {$_ -cnotin ($common+@('properties','required','additionalProperties'))}).Count){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
        $props=Get-BdbValue $Shape 'properties';$req=@(Get-BdbValue $Shape 'required');$additional=Get-BdbValue $Shape 'additionalProperties'
        if($props -isnot [pscustomobject] -or $additional -isnot [bool]){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
        $names=@(foreach($p in $props.PSObject.Properties){$p.Name})
        if(@($req|Where-Object {$_ -isnot [string] -or $_ -cnotin $names}).Count){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
        if(!$SupportOnly -and ! (Test-BdbR2Type $Value 'object')){return $false}
        foreach($n in $names){
            if($SupportOnly){[void](Test-BdbR2Schema $props.$n $null ($Depth+1) -SupportOnly);continue}
            $present=@(foreach($p in $Value.PSObject.Properties){if($p.Name -ceq $n){$p}})
            if(!$present.Count){if($n -cin $req){return $false};continue}
            if(!(Test-BdbR2Schema $props.$n $present[0].Value ($Depth+1))){return $false}
        }
        if(!$SupportOnly -and !$additional){foreach($p in $Value.PSObject.Properties){if($p.Name -cnotin $names){return $false}}}
        return $true
    }
    if($typ -ceq 'array'){
        if(@($keys|Where-Object {$_ -cnotin ($common+@('items','minItems','maxItems'))}).Count){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
        $items=Get-BdbValue $Shape 'items';$lo=Get-BdbValue $Shape 'minItems';$hi=Get-BdbValue $Shape 'maxItems'
        if($null -eq $lo){$lo=0};if($null -eq $hi){$hi=2147483647}
        if(!(Test-BdbR2Type $lo 'integer') -or !(Test-BdbR2Type $hi 'integer') -or $lo -lt 0 -or $hi -lt $lo){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
        if($SupportOnly){return (Test-BdbR2Schema $items $null ($Depth+1) -SupportOnly)}
        if($Value -isnot [array] -or $Value.Count -lt $lo -or $Value.Count -gt $hi){return $false}
        foreach($x in $Value){if(!(Test-BdbR2Schema $items $x ($Depth+1))){return $false}}
        return $true
    }
    if(@($keys|Where-Object {$_ -cnotin ($common+@('enum'))}).Count){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
    $enum=Get-BdbValue $Shape 'enum'
    if($SupportOnly){
        [void](Test-BdbR2Type $null $typ)
        if($null -ne $Shape.PSObject.Properties['enum']){
            if($Shape.enum -isnot [array] -or !$Shape.enum.Count){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}
            foreach($e in $Shape.enum){if(!(Test-BdbR2Type $e $typ)){throw 'BDB_R2_UNSUPPORTED_SCHEMA'}}
        }
        return $true
    }
    if(!(Test-BdbR2Type $Value $typ)){return $false}
    if($null -eq $Shape.PSObject.Properties['enum']){return $true}
    foreach($e in @($enum)){if($null -eq $e -and $null -eq $Value){return $true}; if($null -ne $e -and $null -ne $Value -and $e -ceq $Value){return $true}}
    return $false
}
function Get-BdbR2Format([string]$Text,$Shape){
    try{
        [BonsaiBenchmark.JsonGuard]::Check($Text)
        $doc=ConvertFrom-Json -InputObject ('{"value":'+$Text+'}')
    }catch{return 'invalid_json'}
    if(Test-BdbR2Schema $Shape $doc.value){return 'ok'}
    return 'schema_mismatch'
}
function Get-BdbR2CanonicalInteger([string]$Text){
    $value=$Text.Trim();[long]$n=0
    if($value -cmatch '^-?[0-9]+$' -and [long]::TryParse($value,[Globalization.NumberStyles]::Integer,[Globalization.CultureInfo]::InvariantCulture,[ref]$n)){return $n.ToString([Globalization.CultureInfo]::InvariantCulture)}
    return ''
}
function Invoke-BdbR2Request($Work,[int]$Timeout,[scriptblock]$Send,[scriptblock]$Admit,$Policy=$null,[scriptblock]$Observe=$null){
    # Exactly the existing generation path when R2 is absent. No extra inference or state mutations.
    if($null -eq $Policy){return [pscustomobject]@{Selected=(& $Send $Work.endpoint $Work.payload $Timeout);Research=$null;Error=$null}}
    $kind=$Policy.kind
    if($kind -cnotin @('sampling','schema','format_once','relevant_first','relevant_last','consensus') -or $Work.endpoint -cne 'v1/chat/completions'){throw 'BDB_R2_INCOMPATIBLE_ENDPOINT'}
    if($null -eq $Observe){throw 'BDB_R2_MISSING_CAPABILITY_OBSERVER'}
    foreach($k in @('tools','tool_choice','grammar','json_schema','response_format','n_predict','max_completion_tokens')){
        if($Work.payload.Contains($k)){throw "BDB_R2_CONFLICTING_FIELD: $k"}
    }
    if($Work.cache -or $Work.payload.cache_prompt -ne $false -or $Work.payload.stream -ne $false){throw 'BDB_R2_REQUIRES_COLD_NONSTREAMING'}
    $body=Copy-BdbR2Body $Work.payload
    $cap=$body.max_tokens
    if(!(Test-BdbR2Type $cap 'integer') -or $cap -le 0 -or $cap -ne $Work.cap){throw 'BDB_R2_INVALID_SHARED_BUDGET'}
    $shape=$null;$attempts=[Collections.Generic.List[object]]::new()
    $min=1;$max=1;$slice=$cap;$sampler=$null
    if($kind -in @('schema','format_once')){
        $shape=$Policy.public_schema
        if((Get-BdbValue $shape 'type') -cne 'object'){throw 'BDB_R2_PUBLIC_OBJECT_SCHEMA_REQUIRED'}
        [void](Test-BdbR2Schema $shape $null -SupportOnly)
        if($kind -eq 'schema'){$body.response_format=[ordered]@{type='json_schema';json_schema=[ordered]@{name='fixture_output';schema=$shape}}}
        else{$max=2}
    }
    if($kind -eq 'sampling'){
        $ranges=@{temperature=@(0,2);top_p=@(0,1);top_k=@(0,100000);min_p=@(0,1);frequency_penalty=@(0,2);presence_penalty=@(0,2);repeat_penalty=@(1,1.3);dry_multiplier=@(0,1);dry_base=@(1,3);dry_allowed_length=@(2,64);dry_penalty_last_n=@(0,4096);dynatemp_range=@(0,1);dynatemp_exponent=@(0.1,4)}
        $sampler=$Policy.sampling
        if($sampler -isnot [pscustomobject]){throw 'BDB_R2_INVALID_SAMPLER'}
        foreach($p in $sampler.PSObject.Properties){
            if(!$ranges.ContainsKey($p.Name) -or !(Test-BdbR2Type $p.Value 'number')){throw 'BDB_R2_INVALID_SAMPLER'}
            if($p.Name -cin @('top_k','dry_allowed_length','dry_penalty_last_n') -and !(Test-BdbR2Type $p.Value 'integer')){throw 'BDB_R2_INVALID_SAMPLER'}
            $limit=$ranges[$p.Name];$n=[double]$p.Value
            if([double]::IsNaN($n) -or [double]::IsInfinity($n) -or $n -lt $limit[0] -or $n -gt $limit[1]){throw 'BDB_R2_INVALID_SAMPLER'}
            $body[$p.Name]=$p.Value
        }
        $dynamic=Get-BdbValue $sampler 'dynatemp_range';$base=Get-BdbValue $sampler 'temperature'
        if($dynamic -gt 0 -and ($null -eq $base -or $base -lt $dynamic -or $base+$dynamic -gt 2)){throw 'BDB_R2_INVALID_DYNAMIC_TEMPERATURE'}
    }
    if($kind -in @('relevant_first','relevant_last')){
        $blocks=@($Policy.public_blocks)
        if($blocks.Count -lt 2 -or $blocks.Count -gt 128 -or @($blocks|Where-Object{$_.text -isnot [string] -or $_.relevant -isnot [bool] -or $_.id -isnot [string] -or !$_.id.Length}).Count -or @($blocks.id|Select-Object -Unique).Count -ne $blocks.Count){throw 'BDB_R2_INVALID_PUBLIC_BLOCKS'}
        $i=[int]$Policy.message_index
        if($i -lt 0 -or $i -ge $body.messages.Count -or $body.messages[$i].role -cne 'user'){throw 'BDB_R2_INVALID_PUBLIC_BLOCK_TARGET'}
        $prefix=[string]$Policy.prefix;$suffix=[string]$Policy.suffix;$separator=[string]$Policy.separator
        if($body.messages[$i].content -cne ($prefix+($blocks.text -join $separator)+$suffix)){throw 'BDB_R2_BASELINE_PROMPT_MISMATCH'}
        $hit=@($blocks|Where-Object relevant -eq $true);$rest=@($blocks|Where-Object relevant -eq $false)
        if(!$hit.Count -or !$rest.Count){throw 'BDB_R2_PUBLIC_RELEVANCE_NOT_AVAILABLE'}
        $ordered=if($kind -eq 'relevant_first'){@($hit+$rest)}else{@($rest+$hit)}
        $body.messages[$i].content=$prefix+($ordered.text -join $separator)+$suffix
    }
    if($kind -eq 'consensus'){
        if($Policy.public_extractor -cne 'integer'){throw 'BDB_R2_PUBLIC_EXACT_EXTRACTOR_REQUIRED'}
        $min=[int]$Policy.minimum;$max=[int]$Policy.maximum
        if($min -lt 2 -or $max -gt 5 -or $max -lt $min -or $cap -lt $max -or $body.seed -gt 2147483647-$max){throw 'BDB_R2_INVALID_CONSENSUS_BUDGET'}
        $slice=[int][Math]::Floor($cap/$max)
        if($body.reasoning_budget_tokens -ge $slice){throw 'BDB_R2_CONSENSUS_WOULD_ERASE_ANSWER_HEADROOM'}
    }
    $w=[Diagnostics.Stopwatch]::StartNew()
    $output=0L;$prompt=0L;$selected=$null;$chosen=-1;$votes=@{};$err=$null;$stop='complete'
    for($i=0;$i -lt $max;$i++){
        $request=Copy-BdbR2Body $body
        if($kind -eq 'consensus'){$request.max_tokens=$slice;$request.seed=$body.seed+$i}
        if($kind -eq 'format_once' -and $i -eq 1){$request.max_tokens=$cap-$output}
        $wall=$Timeout-$w.Elapsed.TotalSeconds
        if($wall -lt 1){$stop='case_deadline';break}
        if(!$Admit -or !(& $Admit $request $wall)){$stop='admission_refused';break}
        $remaining=[int][Math]::Floor($Timeout-$w.Elapsed.TotalSeconds)
        if($remaining -lt 1){$stop='case_deadline';break}
        try{
            $r=& $Send $Work.endpoint $request $remaining
            if($null -eq $selected){$selected=$r;$chosen=$i}
            $d=$r.data
            $tim=Get-BdbValue $d 'timings'
            $c=Get-BdbValue $d 'choices'
            $choice=if($null -ne $c){@($c)[0]}
            $in=Get-BdbValue $tim 'prompt_n';$out=Get-BdbValue $tim 'predicted_n';$cached=Get-BdbValue $tim 'cache_n'
            $msg=Get-BdbValue $choice 'message';$finish=Get-BdbValue $choice 'finish_reason';$answer=[string](Get-BdbValue $msg 'content')
            $record=[pscustomobject]@{attempt_index=$i;attempt_kind=$(if($i -eq 1 -and $kind -eq 'format_once'){'model_format_repair'}elseif($kind -eq 'consensus'){'model_consensus_sample'}else{'initial'});answer=$answer;finish_reason=$finish;prompt_n=$in;predicted_n=$out;max_tokens=$request.max_tokens;seed=$request.seed;request_hash=$r.request_hash;response_hash=$r.response_hash;duration_ms=$r.duration_ms;format_status=$null}
            $attempts.Add($record)
            if(!(Test-BdbR2Type $in 'integer') -or !(Test-BdbR2Type $out 'integer') -or !(Test-BdbR2Type $cached 'integer') -or $cached -ne 0 -or $in -lt 0 -or $out -lt 0 -or $out -gt $request.max_tokens){throw 'BDB_R2_INVALID_EFFECTIVE_TOKEN_BUDGET'}
            $output+=$out;$prompt+=$in
            if($output -gt $cap){throw 'BDB_R2_SHARED_BUDGET_EXCEEDED'}
            $info=& $Observe $kind $request $r
            if($kind -eq 'sampling'){
                if($null -eq $info -or $info.source -cne 'observed_runtime'){throw 'BDB_R2_MISSING_EFFECTIVE_SAMPLER'}
                foreach($p in $sampler.PSObject.Properties){
                    $found=Get-BdbValue $info.effective $p.Name
                    if(!(Test-BdbR2Type $found 'number') -or [double]::IsNaN([double]$found) -or [double]::IsInfinity([double]$found) -or [Math]::Abs([double]$found-[double]$p.Value) -gt 0.000001){throw "BDB_R2_EFFECTIVE_MISMATCH: $($p.Name)"}
                }
            }
            if($kind -eq 'schema' -and ($null -eq $info -or $info.source -cne 'observed_runtime' -or $info.schema_applied -ne $true)){throw 'BDB_R2_SCHEMA_APPLICATION_UNVERIFIED'}
            $finished=$finish -ceq 'stop' -and $null -eq (Get-BdbValue $msg 'tool_calls') -and $null -eq (Get-BdbValue $msg 'refusal')
            if($kind -eq 'schema'){$record.format_status=Get-BdbR2Format $answer $shape;break}
            if($kind -eq 'format_once'){
                if(!$finished){$stop='not_completed';break}
                $record.format_status=Get-BdbR2Format $answer $shape
                if($i -eq 1){$selected=$r;$chosen=$i;$stop='repair_attempted';break}
                if($record.format_status -eq 'ok' -or $answer.Length -gt 12000 -or $cap-$output -le 0){break}
                if($body.reasoning_budget_tokens -ge $cap-$output){$stop='insufficient_repair_headroom';break}
                $body.messages+=@([pscustomobject]@{role='assistant';content=$answer},[pscustomobject]@{role='user';content=('The prior response failed output-format validation ('+$record.format_status+'). Use the originally requested format. Do not invent missing information or change correct content merely to fix formatting.')})
            }elseif($kind -eq 'consensus'){
                if($finished){
                    $key=Get-BdbR2CanonicalInteger $answer
                    if($key){
                        if(!$votes.ContainsKey($key)){$votes[$key]=[pscustomobject]@{n=0;first=$i;result=$r}}
                        $votes[$key].n++
                    }
                }
                $sorted=@($votes.Values|Sort-Object @{Expression='n';Descending=$true},@{Expression='first';Descending=$false})
                if($sorted.Count){
                    $first=@($sorted|Sort-Object first)[0];$selected=$first.result;$chosen=$first.first
                    $runner=if($sorted.Count -gt 1){$sorted[1].n}else{0}
                    if($sorted[0].n -ge $min -and $sorted[0].n -gt ($runner+$max-$i-1)){$selected=$sorted[0].result;$chosen=$sorted[0].first;$stop='consensus';break}
                }
                $stop='no_consensus'
            }else{break}
        }catch{$err=$_.Exception.Message;$stop='attempt_failed';break}
    }
    $summary=[pscustomobject]@{kind=$kind;selected_attempt=$chosen;stop_reason=$stop;case_total_prompt_tokens=$prompt;case_total_output_tokens=$output;case_total_wall_ms=$w.Elapsed.TotalMilliseconds;attempts=$attempts.ToArray()}
    if($null -eq $selected -and !$err){$err='BDB_R2_NO_ADMITTED_RESPONSE: '+$stop}
    return [pscustomobject]@{Selected=$selected;Research=$summary;Error=$err}
}
Export-ModuleMember -Function Require-BdbR2ProfileGate,Invoke-BdbR2Request
