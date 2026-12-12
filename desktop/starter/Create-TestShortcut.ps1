# Explicit local invocation only. Never overwrite another shortcut or existing runtime.
[CmdletBinding(SupportsShouldProcess=$true)]param([Parameter(Mandatory=$true)][string]$Exe,[Parameter(Mandatory=$true)][string]$Icon)
$ErrorActionPreference='Stop'
$exePath=(Resolve-Path -LiteralPath $Exe).Path
$iconPath=(Resolve-Path -LiteralPath $Icon).Path
if([IO.Path]::GetExtension($exePath) -ne '.exe' -or [IO.Path]::GetExtension($iconPath) -ne '.ico'){throw 'Expected EXE and ICO.'}
$desktop=[Environment]::GetFolderPath('DesktopDirectory')
$path=Join-Path $desktop 'Bonsai Loop Lab - TEST.lnk'
if(Test-Path -LiteralPath $path){throw "Shortcut exists: $path. Review and remove explicitly before replacing."}
if($PSCmdlet.ShouldProcess($path,"Create TEST shortcut to $exePath")){
 $shell=New-Object -ComObject WScript.Shell
 $link=$shell.CreateShortcut($path)
 $link.TargetPath=$exePath; $link.WorkingDirectory=[IO.Path]::GetDirectoryName($exePath); $link.IconLocation="$iconPath,0"; $link.Description='Bonsai Loop Lab — isolated TEST desktop UI'; $link.Save()
}
