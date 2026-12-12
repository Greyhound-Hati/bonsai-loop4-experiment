# Copy editable profiles outside immutable package. Never overwrite existing user profiles.
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Lab.psm1') -Force
if(([IO.Path]::GetFullPath($PSScriptRoot)).TrimEnd('\') -ne 'F:\Bonsai-Loop4\v0.2.0'){throw 'Wrong extraction directory'}
& (Join-Path $PSScriptRoot 'Check-Package.ps1')
$dest=Join-Path (Split-Path -Parent $PSScriptRoot) 'profiles'
if(-not(Test-Path -LiteralPath $dest)){New-Item -ItemType Directory -Path $dest | Out-Null};Assert-LabPath $dest
foreach($p in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'profiles') -Filter '*.json' -File){$to=Join-Path $dest $p.Name;if(-not(Test-Path -LiteralPath $to)){[IO.File]::Copy($p.FullName,$to,$false)}}
Write-Host "Editable profiles: $dest"
