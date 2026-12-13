# Generates the rootfs archive hash template for a development runtime manifest.
# Must stay in sync with DevelopmentRuntime.parseManifest (schema 1).
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Archive,
    [Parameter(Mandatory = $true)][string]$Version,
    [Parameter(Mandatory = $true)][ValidateSet('arm64-v8a', 'x86_64')][string]$Abi,
    # A JSON array of argv strings, or a path to a file containing one.
    [string]$ArgvTemplate = '',
    # Defaults to manifest-<abi>.json next to the archive.
    [string]$OutFile = '',
    [string]$DshVersion = '',
    [string]$NodeVersion = '',
    [string]$UbuntuVersion = '',
    [string]$PythonVersion = '',
    [string]$GitVersion = '',
    [string]$PnpmVersion = '',
    [string]$ToolchainJson = '',
    [long]$UncompressedBytes = 0
)

$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    Write-Host "error: $Message" -ForegroundColor Red
    exit 2
}

$archiveFile = Get-Item -LiteralPath $Archive -ErrorAction SilentlyContinue
if ($null -eq $archiveFile) { Fail "archive not found: $Archive" }
if ($archiveFile.PSIsContainer) { Fail "archive path is a directory: $Archive" }
if (-not $archiveFile.Name -match '^rootfs-[a-z0-9_-]+\.tar\.gz$') {
    Fail ("archive file name '$($archiveFile.Name)' does not match rootfs-[a-z0-9_-]+.tar.gz; " +
        "rename it before building the manifest")
}

if ([string]::IsNullOrWhiteSpace($Version)) { Fail 'version must not be empty' }
if ($Version -match '[\r\n]') { Fail 'version must be a single line' }

if ([string]::IsNullOrWhiteSpace($ArgvTemplate)) {
    $ArgvTemplate = Join-Path $PSScriptRoot 'launch-argv.json'
}
if ([string]::IsNullOrWhiteSpace($ArgvTemplate)) { Fail 'argv template must not be empty' }
if ($ArgvTemplate.TrimStart().StartsWith('[')) {
    $argvText = $ArgvTemplate
} else {
    if (-not (Test-Path -LiteralPath $ArgvTemplate -PathType Leaf)) {
        Fail "argv template file not found: $ArgvTemplate"
    }
    $argvText = Get-Content -LiteralPath $ArgvTemplate -Raw -Encoding UTF8
}

try {
    $parsedArgv = $argvText | ConvertFrom-Json
} catch {
    Fail "argv template is not valid JSON: $($_.Exception.Message)"
}
if ($parsedArgv -isnot [System.Array]) { Fail 'argv template must be a JSON array' }
$argv = @($parsedArgv)
if ($argv.Count -eq 0) { Fail 'argv template must contain at least one argument' }
foreach ($argument in $argv) {
    if (-not ($argument -is [string])) { Fail 'every argv entry must be a string' }
}

$sha256 = (Get-FileHash -LiteralPath $archiveFile.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
$bytes = [long]$archiveFile.Length

if ([string]::IsNullOrWhiteSpace($OutFile)) {
    $OutFile = Join-Path $archiveFile.DirectoryName "manifest-$Abi.json"
}

$manifest = [ordered]@{
    schema             = 1
    abi                = $Abi
    runtimeVersion     = $Version
    rootfs             = $archiveFile.Name
    rootfsBytes        = $bytes
    rootfsSha256       = $sha256
    launch             = [ordered]@{
        argv      = $argv
        env       = [ordered]@{
            PROOT_LOADER    = '{NATIVE_LIB_DIR}/libproot-loader.so'
            PROOT_TMP_DIR   = '{TMP}'
            PROOT_L2S_DIR   = '{ROOTFS}/root/.l2s'
            LD_LIBRARY_PATH = '{NATIVE_LIB_DIR}'
        }
        tokenLine = [ordered]@{
            regex = '^dsh web: (http://127\.0\.0\.1:[0-9]+/)\?token=([A-Za-z0-9_-]+)'
        }
    }
}
if ($UncompressedBytes -gt 0) { $manifest.uncompressedBytes = $UncompressedBytes }
if (-not [string]::IsNullOrWhiteSpace($DshVersion)) { $manifest.dshVersion = $DshVersion }
if (-not [string]::IsNullOrWhiteSpace($NodeVersion)) { $manifest.nodeVersion = $NodeVersion }
if (-not [string]::IsNullOrWhiteSpace($UbuntuVersion)) { $manifest.ubuntuVersion = $UbuntuVersion }
if (-not [string]::IsNullOrWhiteSpace($PythonVersion)) { $manifest.pythonVersion = $PythonVersion }
if (-not [string]::IsNullOrWhiteSpace($GitVersion)) { $manifest.gitVersion = $GitVersion }
if (-not [string]::IsNullOrWhiteSpace($PnpmVersion)) { $manifest.pnpmVersion = $PnpmVersion }
if (-not [string]::IsNullOrWhiteSpace($ToolchainJson)) {
    try {
        $manifest.toolchain = $ToolchainJson | ConvertFrom-Json
    } catch {
        Fail "ToolchainJson is not valid JSON: $($_.Exception.Message)"
    }
}

$json = $manifest | ConvertTo-Json -Depth 20
[System.IO.File]::WriteAllText(
    $OutFile,
    $json,
    (New-Object System.Text.UTF8Encoding($false))
)

Write-Host "manifest: $OutFile"
Write-Host "abi:      $Abi"
Write-Host "sha256:   $sha256"
Write-Host "bytes:    $bytes"
Write-Host 'Next: sign it with sign_manifest.ps1, then copy the manifest and archive (.bin) into assets/development_runtime.'