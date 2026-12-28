[CmdletBinding()]
param([switch]$TestOnly,[switch]$NoLaunch,[string]$SignedIpa,[string]$SigningDir)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
$base = Join-Path $env:LOCALAPPDATA "SkydiveCodex"
$bin = Join-Path $base "Bridge"
$venv = Join-Path $base "venv"
$py = Join-Path $venv "Scripts\python.exe"
New-Item -ItemType Directory -Path $bin -Force | Out-Null
$uv = Join-Path $base "uv.exe"
if (!(Test-Path $uv)) {
    $name = "uv-x86_64-pc-windows-msvc.zip"
    $zip = Join-Path $base $name
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/astral-sh/uv/releases/download/0.14.0/$name" -OutFile $zip
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne "4599e5fcab7f4eb1c1524c2ead0a95f825971b5d32015cdc22477193b4b7e27f") { throw "uv checksum mismatch" }
    Expand-Archive -Path $zip -DestinationPath $base -Force
    Remove-Item $zip
}
if (!(Test-Path $py)) {
    & $uv venv --python 3.12 --managed-python $venv
    if ($LASTEXITCODE) { throw "Python installation failed" }
}
Copy-Item "$PSScriptRoot\Bridge\*.py" $bin -Force
Copy-Item "$PSScriptRoot\Scripts\prepare-ipa.py" "$bin\prepare_ipa.py" -Force
& $uv pip install --python $py "websockets==16.0" "pymobiledevice3==11.84.0" "cryptography==51.0.1" "tomlkit==0.13.3"
if ($LASTEXITCODE) { throw "Dependencies failed" }
& $py "$bin\bootstrap.py"
if ($LASTEXITCODE) { throw "Local provisioning failed" }
if ($TestOnly) {
    & $py "$bin\test_bridge.py"
    if ($LASTEXITCODE) { throw "Bridge tests failed" }
    & $py -c "from pymobiledevice3.remote.userspace_tunnel import UserspaceRsdTunnel; from pymobiledevice3.remote.core_device.app_service import AppServiceService"
    if ($LASTEXITCODE) { throw "Apple transport failed" }
    & $py "$bin\bridge.py" status
    if ($LASTEXITCODE) { throw "Relay startup failed" }
    exit 0
}
$codexCmd = Get-Command codex.cmd,codex.exe -ErrorAction SilentlyContinue | Select-Object -First 1
if (!$codexCmd) {
    $codexCmd = Get-Command codex -ErrorAction SilentlyContinue
}
if ($codexCmd) {
    & $codexCmd.Source mcp add skydive -- $py "$bin\bridge.py"
    if ($LASTEXITCODE) { throw "Codex registration failed" }
} else {
    & $py "$bin\register.py"
    if ($LASTEXITCODE) { throw "Codex configuration failed" }
}
& $py "$bin\bridge.py" status
if ($LASTEXITCODE) { throw "Local relay failed" }
if (!$NoLaunch) {
    $phoneArgs = @()
    if ($SignedIpa) { $phoneArgs += @("--signed",$SignedIpa) }
    if ($SigningDir) { $phoneArgs += @("--signing",$SigningDir) }
    & $py "$bin\provision_phone.py" @phoneArgs
    if ($LASTEXITCODE) { throw "Phone setup incomplete. See details above." }
    & $py "$bin\bridge.py" start
    if ($LASTEXITCODE) { throw "Phone launch failed" }
}
