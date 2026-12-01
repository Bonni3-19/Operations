# Run by EGI-MFG-Server-Setup.exe (as administrator). Not normally run by hand.
#
#   server-setup.ps1 -Install   [-ReplaceOld]   firewall, certificate trust, boot task; starts the server
#   server-setup.ps1 -Uninstall                 removes them again (the data folder is kept)
#
# -ReplaceOld stops and removes the older "EGI Priority Queue" task (python server.py) on this PC.
param(
    [switch] $Install,
    [switch] $Uninstall,
    [switch] $ReplaceOld,
    [string] $Exe  = (Join-Path $PSScriptRoot "EGI-MFG-Server.exe"),
    [string] $Data = (Join-Path $env:ProgramData "EGI-MFG")
)
$ErrorActionPreference = "Stop"
$Task = "EGI MFG Server"
$Rule = "EGI MFG Server"
Start-Transcript -Path (Join-Path $Data "setup.log") -Append | Out-Null

function Stop-Server {
    Stop-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue
    Get-Process -Name "EGI-MFG-Server" -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 500
}

function Remove-CA {
    $ca = Join-Path $Data "certs\ca.crt"
    if (Test-Path $ca) {
        $thumb = (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $ca).Thumbprint
        Get-ChildItem Cert:\LocalMachine\Root | Where-Object Thumbprint -eq $thumb | Remove-Item -ErrorAction SilentlyContinue
    }
}

if ($Uninstall) {
    Stop-Server
    Unregister-ScheduledTask -TaskName $Task -Confirm:$false -ErrorAction SilentlyContinue
    Get-NetFirewallRule -DisplayName "$Rule*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Remove-CA
    Write-Host "EGI MFG Server removed. Data kept in $Data"
    Stop-Transcript | Out-Null
    return
}
if (-not $Install) { throw "Use -Install or -Uninstall" }

# --- the server this replaces ----------------------------------------------------
if ($ReplaceOld) {
    $old = "EGI Priority Queue"
    Stop-ScheduledTask -TaskName $old -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $old -Confirm:$false -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name like 'python%' or Name = 'powershell.exe'" |
        Where-Object { $_.CommandLine -like "*server.py*" -or $_.CommandLine -like "*run-server.ps1*" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Get-NetFirewallRule -DisplayName "EGI Priority Queue*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Write-Host "Removed the old 'EGI Priority Queue' server."
}
Stop-Server

# --- settings ----------------------------------------------------------------------
$s = Get-Content (Join-Path $Data "settings.json") -Raw | ConvertFrom-Json
$ports = @($s.http_port, $s.https_port)

# --- trust our own certificate authority on this PC (for the Admin page / dashboard) --
$ca = Join-Path $Data "certs\ca.crt"
if (Test-Path $ca) {
    Import-Certificate -FilePath $ca -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    Write-Host "Trusted the EGI MFG certificate authority on this PC."
}

# --- data folder: only administrators and SYSTEM (holds the AIMS password and CA key) --
icacls $Data /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" | Out-Null
# --- firewall: any network profile (workgroup Wi-Fi is often marked "Public") ---------
Get-NetFirewallRule -DisplayName "$Rule*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName "$Rule (web)" -Direction Inbound -Program $Exe -Protocol TCP `
    -LocalPort $ports -Action Allow -Profile Any | Out-Null
New-NetFirewallRule -DisplayName "$Rule (name + discovery)" -Direction Inbound -Program $Exe -Protocol UDP `
    -LocalPort 5353, 5355, 47123 -Action Allow -Profile Any | Out-Null
Write-Host "Firewall: TCP $($ports -join '/') and UDP 5353/5355/47123 allowed for $Exe"

# --- boot task -----------------------------------------------------------------------
Unregister-ScheduledTask -TaskName $Task -Confirm:$false -ErrorAction SilentlyContinue
$action    = New-ScheduledTaskAction -Execute $Exe -Argument "--watchdog"
$trigger   = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName $Task -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
    -Description "EGI MFG web server (Priority Queue, Floor TV, Calendar). Starts at boot and restarts if it stops." | Out-Null
Start-ScheduledTask -TaskName $Task
Write-Host "Boot task '$Task' registered and started."

# --- wait for it -------------------------------------------------------------------------
$up = $false
for ($i = 0; $i -lt 40 -and -not $up; $i++) {
    Start-Sleep -Milliseconds 500
    try { Invoke-WebRequest "http://localhost:$($s.http_port)/api/hello" -UseBasicParsing -TimeoutSec 3 | Out-Null; $up = $true } catch { }
}
if ($up) { Write-Host "Server is up." } else { Write-Host "Server didn't answer yet - see $Data\server.log" }
Stop-Transcript | Out-Null
