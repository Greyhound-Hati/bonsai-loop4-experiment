# Read-only, foreground monitor. Stop experimental server manually if needed.
$ErrorActionPreference = 'Stop'
Write-Host 'Stop the experimental server at 85 C, sustained free VRAM below 400 MiB, errors or desktop instability. Ctrl+C ends this monitor.'
nvidia-smi --query-gpu=temperature.gpu,power.draw,power.limit,memory.used,memory.free,utilization.gpu --format=csv -l 1
