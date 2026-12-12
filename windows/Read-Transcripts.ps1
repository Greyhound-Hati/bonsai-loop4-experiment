[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Campaign,[Parameter(Mandatory=$true)][string]$Run,[string]$RequestId,[string]$TestId,[switch]$VerifyAll)
$ErrorActionPreference='Stop';Set-StrictMode -Version 2
Import-Module (Join-Path $PSScriptRoot 'Lab.psm1') -Force
if($Campaign -notmatch '^campaign-[0-9TZ]+-[0-9a-f]{8}$' -or $Run -notmatch '^run-[0-9TZ]+-[0-9a-f]{8}$'){throw 'Use identifiers, not paths'}
$path=Join-Path (Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'results') $Campaign) $Run
Assert-LabPath $path
$gz=Join-Path $path 'transcripts.jsonl.gz';$raw=Join-Path $path 'transcripts.jsonl.partial';$stream=$null;$decode=$null;$reader=$null
try{
    if(Test-Path -LiteralPath $gz){Assert-LabPath $gz;$stream=[IO.File]::OpenRead($gz);$decode=[IO.Compression.GZipStream]::new($stream,[IO.Compression.CompressionMode]::Decompress)}
    elseif(Test-Path -LiteralPath $raw){Assert-LabPath $raw;Write-Warning 'Reading incomplete raw transcript file; no complete-run claim';$stream=[IO.File]::OpenRead($raw);$decode=$stream}
    else{throw 'No transcripts retained in this run'}
    $reader=[IO.StreamReader]::new($decode,[Text.Encoding]::UTF8);$seen=@{};$count=0
    while($null -ne ($line=$reader.ReadLine())){
        $rec=ConvertFrom-Json -InputObject $line
        if($seen.ContainsKey($rec.request_id) -or (Get-LabHash $rec.response_json) -ne $rec.output_sha256){throw 'Duplicate or corrupt transcript record'}
        $seen[$rec.request_id]=$true;$count++
        if(-not $VerifyAll -and (!$RequestId -or $RequestId -eq $rec.request_id) -and (!$TestId -or $TestId -eq $rec.test_id)){
            [pscustomobject]@{request_id=$rec.request_id;test_id=$rec.test_id;response=(ConvertFrom-Json -InputObject $rec.response_json)}
        }
    }
    if($VerifyAll){[pscustomobject]@{verified_records=$count;path=$path}}
}finally{if($reader){$reader.Dispose()};if($decode){$decode.Dispose()};if($stream){$stream.Dispose()}}
