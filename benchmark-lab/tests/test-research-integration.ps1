# CPU stubs at the same exchange seam used by Campaign-Engine; no local server, no runtime, no GPU.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'Runtime-Bridge.ps1')
Import-BdbRuntime '' -Preview
Import-Module (Join-Path $root 'Campaign-Core.psm1') -Global -Force
Import-Module (Join-Path $root 'Campaign-Engine.psm1') -Global -Force
Import-Module (Join-Path $root 'Research-Policy.psm1') -Global -Force
function Check($b,[string]$label){if(!$b){throw "FAIL: $label"};Write-Host "PASS: $label"}
function Reject([scriptblock]$Script,[string]$Reason){try{& $Script|Out-Null}catch{if($_.Exception.Message -like "*$Reason*"){return};throw};throw "Expected rejection: $Reason"}
function Work([string]$Text='Return JSON only.'){
    [pscustomobject]@{endpoint='v1/chat/completions';cache=$false;cap=30;payload=[ordered]@{messages=@([pscustomobject]@{role='user';content=$Text});seed=42;temperature=0;reasoning_budget_tokens=-1;max_tokens=30;stream=$false;cache_prompt=$false}}
}
function Sender($Answers,$Requests){
    $send={
        param($Endpoint,$Body,$Timeout)
        $idx=$Requests.Count
        if($idx -ge $Answers.Count){throw 'Unexpected extra request'}
        $Requests.Add([pscustomobject]@{ep=$Endpoint;body=$Body;timeout=$Timeout})
        $a=$Answers[$idx]
        if($a -is [string] -and $a -ceq '!timeout'){throw 'Synthetic transport timeout'}
        $o=if($a -is [string]){[pscustomobject]@{text=$a;output=3;finish='stop'}}else{$a}
        [pscustomobject]@{data=[pscustomobject]@{timings=[pscustomobject]@{prompt_n=10;predicted_n=$o.output;cache_n=0};choices=@([pscustomobject]@{finish_reason=$o.finish;message=[pscustomobject]@{content=$o.text}})};request_hash="req-$idx";response_hash="res-$idx";duration_ms=13}
    }.GetNewClosure()
    return $send
}
$yes={param($body,$wall) $body.max_tokens -gt 0 -and $wall -gt 1}
$ignored={param($kind,$body,$reply) $null}
$shape=ConvertFrom-Json '{"type":"object","properties":{"count":{"type":"integer"},"empty":{"type":"array","items":{"type":"string"},"maxItems":0}},"required":["count","empty"],"additionalProperties":false}'
$requests=[Collections.Generic.List[object]]::new()
$w=Work
$r=Invoke-BdbCaseExchange $w 10 (Sender @('ok') $requests)
Check ($null -eq $r.Research -and $requests.Count -eq 1 -and $requests[0].body.max_tokens -eq 30 -and $null -eq $r.Error) 'Baseline sends exactly one unchanged request'
Reject {Require-BdbR2ProfileGate ([pscustomobject]@{research_r2=[pscustomobject]@{schema_version=1}})} 'BDB_R2_UNVERIFIED'
$requests.Clear()
$policy=[pscustomobject]@{kind='sampling';sampling=[pscustomobject]@{temperature=0.8;min_p=0.02}}
$observed={param($kind,$body,$reply) [pscustomobject]@{source='observed_runtime';effective=[pscustomobject]@{temperature=0.8;min_p=0.02}}}
$r=Invoke-BdbCaseExchange $w 10 (Sender @('ok') $requests) $yes $policy $observed
Check ($null -eq $r.Error -and $requests[0].body.min_p -eq 0.02 -and !$w.payload.Contains('min_p')) 'Sampler overlay requires separate observed settings and does not mutate baseline'
$requests.Clear()
$r=Invoke-BdbCaseExchange $w 10 (Sender @('ok') $requests) $yes $policy {param($kind,$body,$reply) [pscustomobject]@{source='request_echo';effective=$body}}
Check ($r.Error -like '*MISSING_EFFECTIVE_SAMPLER*') 'Sampler request echo is not evidence'
$requests.Clear()
$r=Invoke-BdbCaseExchange $w 10 (Sender @('{"count":3,"empty":[]}') $requests) $yes ([pscustomobject]@{kind='schema';public_schema=$shape}) {param($kind,$body,$reply)[pscustomobject]@{source='observed_runtime';schema_applied=$true}}
Check ($null -eq $r.Error -and $requests[0].body.response_format.json_schema.schema.properties.count.type -ceq 'integer' -and $r.Research.attempts[0].format_status -ceq 'ok') 'Schema overlay uses public types without inserting a correct answer'
$requests.Clear()
$r=Invoke-BdbCaseExchange $w 10 (Sender @('not JSON','{"count":3,"empty":[]}') $requests) $yes ([pscustomobject]@{kind='format_once';public_schema=$shape}) $ignored
Check ($null -eq $r.Error -and $requests.Count -eq 2 -and $requests[1].body.max_tokens -eq 27 -and $r.Research.selected_attempt -eq 1 -and $r.Research.attempts[0].answer -ceq 'not JSON' -and $r.Research.case_total_output_tokens -eq 6) 'Format-only repair preserves first response, charges shared budget and records exactly one retry'
$requests.Clear()
$r=Invoke-BdbCaseExchange $w 10 (Sender @([pscustomobject]@{text='cut';output=30;finish='length'}) $requests) $yes ([pscustomobject]@{kind='format_once';public_schema=$shape}) $ignored
Check ($requests.Count -eq 1 -and $r.Research.stop_reason -ceq 'not_completed') 'Never repair a truncated request'
$requests.Clear()
$r=Invoke-BdbCaseExchange $w 10 (Sender @('not JSON') $requests) {param($body,$wall) $body.max_tokens -eq 30} ([pscustomobject]@{kind='format_once';public_schema=$shape}) $ignored
Check ($requests.Count -eq 1 -and $r.Research.stop_reason -ceq 'admission_refused') 'Tokenizer/resource admission can block retry without losing the original'
$requests.Clear()
$r=Invoke-BdbCaseExchange $w 10 (Sender @('not JSON','!timeout') $requests) $yes ([pscustomobject]@{kind='format_once';public_schema=$shape}) $ignored
Check ($r.Error -like '*transport timeout*' -and $r.Research.attempts.Count -eq 1 -and $r.Research.attempts[0].answer -ceq 'not JSON') 'Repair transport failure retains the original response'
$requests.Clear()
$evidence=[pscustomobject]@{kind='relevant_first';message_index=0;prefix='Read: ';suffix='?';separator=' | ';public_blocks=@([pscustomobject]@{id='p';text='A';relevant=$false},[pscustomobject]@{id='q';text='B';relevant=$true})}
$r=Invoke-BdbCaseExchange (Work 'Read: A | B?') 10 (Sender @('answer') $requests) $yes $evidence $ignored
Check ($r.Error -eq $null -and $requests[0].body.messages[0].content -ceq 'Read: B | A?') 'Evidence permutation retains all authored blocks, separators and question'
$requests.Clear()
$consensus=[pscustomobject]@{kind='consensus';minimum=2;maximum=3;public_extractor='integer'}
$r=Invoke-BdbCaseExchange (Work 'Reply only with the integer.') 10 (Sender @('004','4') $requests) $yes $consensus $ignored
Check ($r.Error -eq $null -and $requests.Count -eq 2 -and $requests[0].body.max_tokens -eq 10 -and $requests[1].body.seed -eq 43 -and $r.Research.stop_reason -ceq 'consensus') 'Consensus is serial with independent declared seeds and bounded total cost'
$requests.Clear()
$r=Invoke-BdbCaseExchange (Work 'Reply only with the integer.') 10 (Sender @('bad','1','2') $requests) $yes $consensus $ignored
Check ($r.Error -eq $null -and $requests.Count -eq 3 -and $r.Research.selected_attempt -eq 1 -and $r.Research.stop_reason -ceq 'no_consensus') 'No-consensus fallback is first valid sample without a scoring oracle'
$requests.Clear()
$w.payload.tools=@([pscustomobject]@{name='not_allowed'})
Reject {Invoke-BdbCaseExchange $w 10 (Sender @('not JSON') $requests) $yes ([pscustomobject]@{kind='format_once';public_schema=$shape}) $ignored} 'BDB_R2_CONFLICTING_FIELD'
Check ($requests.Count -eq 0) 'Tool-native work is not replayed'
