# Rebuilds both installers from source after a code change:
#   Client\EGI-MFG-Setup.exe          (built first; the server bundles it for /setup)
#   Server\EGI-MFG-Server-Setup.exe
#
#   powershell -ExecutionPolicy Bypass -File .\build.ps1
#
# Needs: Python 3.13 with pyodbc, cryptography, pyinstaller, pillow; Inno Setup 6.
#   py -m pip install pyodbc cryptography pyinstaller pillow
#   winget install JRSoftware.InnoSetup
param(
    [string] $Python = "",
    [string] $Iscc   = ""
)
$ErrorActionPreference = "Stop"
$root  = $PSScriptRoot
$app   = Join-Path $root "Server\Source\app"
$build = Join-Path $root "build"
Set-Location $root      # PyInstaller refuses to run from C:\Windows\System32 (where admin shells start)

if (-not $Python) {
    $Python = @("$env:LOCALAPPDATA\Programs\Python\Python313\python.exe", (Get-Command python.exe -ErrorAction SilentlyContinue).Source) |
        Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
if (-not $Iscc) {
    $Iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Python) { throw "Python not found" }
if (-not $Iscc)   { throw "Inno Setup 6 (ISCC.exe) not found - winget install JRSoftware.InnoSetup" }
& $Python -c "import pyodbc, cryptography, PyInstaller, PIL"
if ($LASTEXITCODE) { throw "Missing packages: $Python -m pip install pyodbc cryptography pyinstaller pillow" }

Remove-Item $build -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $build | Out-Null

Write-Host "== icons"
& $Python -I (Join-Path $root "tools\make_icons.py")
if ($LASTEXITCODE) { throw "icons failed" }

$common = @("--noconfirm", "--clean", "--windowed", "--icon", "$app\egi.ico", "--paths", $app,
            "--workpath", "$build\work", "--specpath", "$build\spec")

Write-Host "== client app"
& $Python -m PyInstaller @common --onefile --name EGI-MFG --distpath "$build\client" (Join-Path $root "Client\Source\egi_mfg.py")
if ($LASTEXITCODE) { throw "client build failed" }

Write-Host "== server app"
$data = @("queue.html", "services.html", "tv.html", "calendar.html", "guide.html", "admin.html", "setup.html",
          "display.js", "material-map.js", "tour.js", "sw.js", "manifest.webmanifest",
          "logo.png", "logo-red.png", "icon-192.png", "icon-512.png", "egi.ico", "EGI-Manboard-User-Guide.pdf") |
    ForEach-Object { "--add-data"; "$app\$_;." }
if (Test-Path "$app\guide") { $data += @("--add-data", "$app\guide;guide") }
& $Python -m PyInstaller @common --onedir --name EGI-MFG-Server --distpath "$build\server" `
    --hidden-import server --hidden-import certs --hidden-import netname --hidden-import services_rentals --hidden-import reminders --hidden-import graph_mail @data (Join-Path $root "Server\Source\egi_mfg_server.py")
if ($LASTEXITCODE) { throw "server build failed" }

Write-Host "== installers"
& $Iscc /Q (Join-Path $root "Client\Source\client.iss")
if ($LASTEXITCODE) { throw "client installer failed" }
& $Iscc /Q (Join-Path $root "Server\Source\server.iss")
if ($LASTEXITCODE) { throw "server installer failed" }

Remove-Item $build -Recurse -Force
Get-ChildItem (Join-Path $root "Client\*.exe"), (Join-Path $root "Server\*.exe") |
    Select-Object Name, @{n = "MB"; e = { [math]::Round($_.Length / 1MB, 1) } }, LastWriteTime | Format-Table -AutoSize
