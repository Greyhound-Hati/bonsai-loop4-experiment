# Hosted Windows 5.1 integration smoke: no runtime or GPU executable is launched.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$logDir=Join-Path ([IO.Path]::GetTempPath()) ('bdb-loopback-'+[Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $logDir)
$out=Join-Path $logDir 'stdout.txt'
$err=Join-Path $logDir 'stderr.txt'
$script=Join-Path $root 'Start-BenchmarkLab.ps1'
$proc=$null;$client=$null
function Check($condition,[string]$name){if(!$condition){throw "FAIL: $name"};Write-Host "PASS: $name"}
function Read-TestLog([string]$Path){
    if(!(Test-Path -LiteralPath $Path)){return ''}
    $f=$null;$reader=$null
    try {
        $f=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $reader=[IO.StreamReader]::new($f,[Text.Encoding]::UTF8)
        return $reader.ReadToEnd()
    } catch [IO.IOException] {return ''}
    finally {if($reader){$reader.Dispose()}elseif($f){$f.Dispose()}}
}
function Request([string]$Route,[AllowNull()][string]$Body=$null){
    if($null -eq $Body -or $Body -eq ''){return $client.GetAsync($Route).GetAwaiter().GetResult()}
    $content=[Net.Http.StringContent]::new($Body,[Text.Encoding]::UTF8,'application/json')
    try {return $client.PostAsync($Route,$content).GetAwaiter().GetResult()} finally {$content.Dispose()}
}
try {
    Add-Type -AssemblyName System.Net.Http
    $pwsh=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell/v1.0/powershell.exe'
    $proc=Start-Process -FilePath $pwsh -ArgumentList @('-NoLogo','-NoProfile','-NonInteractive','-File',('"'+$script+'"'),'-PreviewOnly','-NoBrowser') -WorkingDirectory $root -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
    $deadline=[DateTime]::UtcNow.AddSeconds(35);$session=$null
    while([DateTime]::UtcNow -lt $deadline -and !$proc.HasExited){
        if(Test-Path -LiteralPath $out){
            $ready=[regex]::Match((Read-TestLog $out),'(?m)^Benchmark Lab \(loopback only\): http://127\.0\.0\.1:18082/#([a-f0-9]{64})\r?$')
            if($ready.Success){$session=$ready.Groups[1].Value;break}
        }
        Start-Sleep -Milliseconds 150
    }
    if(!$session){throw ('Verified no-GPU preview did not start: '+(Read-TestLog $err))}
    $h=[Net.Http.HttpClientHandler]::new();$h.UseProxy=$false;$h.AllowAutoRedirect=$false
    $client=[Net.Http.HttpClient]::new($h)
    $client.Timeout=[TimeSpan]::FromSeconds(10);$client.BaseAddress=[Uri]'http://127.0.0.1:18082/'
    $d=Request 'api/catalog'
    try{Check ([int]$d.StatusCode -eq 403) 'Unauthenticated loopback does not expose the catalogue'}finally{$d.Dispose()}
    [void]$client.DefaultRequestHeaders.Add('X-Lab-Token',$session)
    [void]$client.DefaultRequestHeaders.Add('Origin','http://127.0.0.1:18082')
    $d=Request 'api/catalog'
    try{$cat=ConvertFrom-Json -InputObject ($d.Content.ReadAsStringAsync().GetAwaiter().GetResult());Check ($d.IsSuccessStatusCode -and $cat.preview_only -eq $true -and $cat.research_candidates.Count -eq 30 -and $cat.profiles.Count -gt 3) 'Preview serves one canonical runtime catalogue and research envelope'}finally{$d.Dispose()}
    $base=@($cat.profiles|Where-Object name -CEQ 'reference')[0].profile
    $s=[ordered]@{schema_version=1;title='Local preview integration';strategy='fixed';base=$base;profiles=@('loop4');ranges=@();passes=@(2);strengths=@(0.125);modes=@('residual');contrasts=@(0);decay=$false;variations=@();max_configurations=1;suites=@('screening');split='screen';variants=1;repeats=1;seed=42;max_tokens=256;thinking='default';context_targets=@(2048);max_hours=2;timeout_seconds=180;cooldown_seconds=10;logging='standard';storage_mib=256;keep_awake=$false;retain=1;baseline_drift=$true}
    $d=Request 'api/preview' (ConvertTo-Json -InputObject $s -Depth 20 -Compress)
    try{
        $payload=$d.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if(!$d.IsSuccessStatusCode){throw "Preview rejected the draft: $payload"}
        $reply=ConvertFrom-Json -InputObject $payload
        Check ($reply.candidate_count -eq 1 -and $reply.planned_requests -eq 96) 'Real loopback API validates and expands the Bonsai draft'
    }finally{$d.Dispose()}
    $d=Request 'api/start' (ConvertTo-Json -InputObject @{settings=$s;approved=$true} -Depth 20 -Compress)
    try{Check ([int]$d.StatusCode -eq 400) 'Preview cannot launch a worker, even with client-supplied approval'}finally{$d.Dispose()}
} finally {
    if($client){$client.Dispose()}
    if($proc){try{if(!$proc.HasExited){$proc.Kill();[void]$proc.WaitForExit(5000)}}finally{$proc.Dispose()}}
    Remove-Item -LiteralPath $logDir -Recurse -Force
}
