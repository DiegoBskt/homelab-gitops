# Instala el agente de hardware para el usuario actual (sin admin). La clave llega por stdin y se guarda cifrada.
# Lo lanza bootstrap/scripts/hw-agent-install.sh desde WSL. Para quitarlo: install-hw-agent.ps1 -Uninstall
param([switch]$Uninstall)
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'homelab'
$run = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
$agent = Join-Path $dir 'hw-agent.ps1'
$cmd = "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$agent`""

function Stop-Agent {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*homelab\hw-agent.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
}

if ($Uninstall) {
    Stop-Agent
    Remove-ItemProperty $run -Name HomelabHwAgent -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $dir 'otlp.key'), $agent -ErrorAction SilentlyContinue
    'agente desinstalado'; return
}

$key = ([Console]::In.ReadLine()).Trim()
if ($key.Length -lt 20) { throw 'no ha llegado la clave por stdin' }
New-Item -ItemType Directory -Force $dir | Out-Null
ConvertTo-SecureString $key -AsPlainText -Force | ConvertFrom-SecureString | Set-Content (Join-Path $dir 'otlp.key')
Copy-Item (Join-Path $PSScriptRoot 'hw-agent.ps1') $agent -Force -ErrorAction SilentlyContinue
Stop-Agent
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $agent -Once
if ($LASTEXITCODE) { throw 'la prueba de envio ha fallado' }
Set-ItemProperty $run -Name HomelabHwAgent -Value $cmd
# proceso independiente de la consola que instala
Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd } | Out-Null
'agente instalado: arranca al iniciar sesion'
