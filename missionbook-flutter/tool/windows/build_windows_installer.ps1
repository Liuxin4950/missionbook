[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [string]$CompilerPath,
    [switch]$BootstrapCompiler,
    [string]$OutputDirectory,
    [string]$ApiBaseUrl,
    [ValidatePattern('^[a-z0-9][a-z0-9_-]{0,31}$')]
    [string]$ReleaseChannel = 'stable'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$pubspec = Get-Content -LiteralPath (Join-Path $repoRoot 'pubspec.yaml') -Raw -Encoding UTF8
$match = [regex]::Match($pubspec, '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$')
if (-not $match.Success) { throw 'pubspec.yaml 必须使用 major.minor.patch+build 版本。' }
$version = $match.Groups[1].Value
$buildNumber = $match.Groups[2].Value
$fullVersion = "$version+$buildNumber"
if ($ApiBaseUrl) {
    $apiUri = $null
    if (-not [Uri]::TryCreate($ApiBaseUrl, [UriKind]::Absolute, [ref]$apiUri) -or
        $apiUri.Scheme -ne 'https' -or -not $apiUri.Host -or
        $apiUri.UserInfo -or $apiUri.Query -or $apiUri.Fragment) {
        throw 'ApiBaseUrl 需要有效的 HTTPS 服务地址。'
    }
    if ($SkipBuild) { throw '写入 ApiBaseUrl 需要重新构建 Release。' }
}
if (@($version.Split('.') + @($buildNumber) | Where-Object { [long]$_ -gt 65535 }).Count -gt 0) {
    throw 'Windows 四段版本号的每段必须在 0..65535 范围内。'
}
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $repoRoot 'build\deliverables' }
$outputDir = [IO.Path]::GetFullPath($OutputDirectory)
$baseName = "MissionBook-Setup-$fullVersion-Windows-x64"
$setupPath = Join-Path $outputDir "$baseName.exe"
foreach ($suffix in @('.exe', '.exe.sha256.txt', '.manifest.json', '.README.txt')) {
    if (Test-Path -LiteralPath (Join-Path $outputDir "$baseName$suffix")) {
        throw "交付物已存在，未覆盖。请增加 pubspec 版本或使用其他 -OutputDirectory：$baseName$suffix"
    }
}

# Resolve tooling before the expensive Flutter build. Download only on explicit opt-in.
if ($BootstrapCompiler) { $CompilerPath = & (Join-Path $PSScriptRoot 'bootstrap_inno_setup.ps1') }
if (-not $CompilerPath) {
    $command = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($command) { $CompilerPath = $command.Source }
}
if (-not $CompilerPath) {
    $candidates = @(
        (Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Inno Setup 6\ISCC.exe'),
        (Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Inno Setup 7\ISCC.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 7\ISCC.exe')
    )
    $CompilerPath = $candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}
if (-not $CompilerPath -or -not (Test-Path -LiteralPath $CompilerPath -PathType Leaf)) {
    throw '未找到 Inno Setup。使用 -BootstrapCompiler 准备校验过的项目本地工具，或 -CompilerPath 指定 ISCC.exe。'
}
$CompilerPath = (Resolve-Path -LiteralPath $CompilerPath).Path
if (-not $SkipBuild) {
    Push-Location $repoRoot
    try {
        $cloudBuildArgs = @()
        if ($ApiBaseUrl) {
            $cloudBuildArgs += "--dart-define=MISSIONBOOK_API_BASE_URL=$ApiBaseUrl"
            $cloudBuildArgs += "--dart-define=MISSIONBOOK_RELEASE_CHANNEL=$ReleaseChannel"
        }
        & flutter build windows --release @cloudBuildArgs
        if ($LASTEXITCODE -ne 0) { throw "Windows Release 构建失败：$LASTEXITCODE" }
    } finally { Pop-Location }
}

$releaseDir = Join-Path $repoRoot 'build\windows\x64\runner\Release'
$required = @('mission_book.exe', 'flutter_windows.dll', 'sqlite3.dll',
    'file_selector_windows_plugin.dll', 'flutter_secure_storage_windows_plugin.dll',
    'record_windows_plugin.dll', 'url_launcher_windows_plugin.dll',
    'flutter_local_notifications_windows.dll',
    'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll',
    'sherpa-onnx-c-api.dll', 'onnxruntime.dll', 'data\app.so', 'data\icudtl.dat',
    'data\flutter_assets\AssetManifest.bin', 'data\flutter_assets\NativeAssetsManifest.json')
foreach ($relative in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $releaseDir $relative) -PathType Leaf)) {
        throw "发布目录缺少 $relative，请完整重建（不要用 -SkipBuild）。"
    }
}
$exeInfo = (Get-Item -LiteralPath (Join-Path $releaseDir 'mission_book.exe')).VersionInfo
$expectedFileVersion = "$version.$buildNumber"
$actualFileVersion = "$($exeInfo.FileMajorPart).$($exeInfo.FileMinorPart).$($exeInfo.FileBuildPart).$($exeInfo.FilePrivatePart)"
if ($actualFileVersion -ne $expectedFileVersion -or $exeInfo.ProductVersion -ne $fullVersion) {
    throw "Release EXE 版本与 pubspec 不符：$actualFileVersion / $($exeInfo.ProductVersion)，预期 $expectedFileVersion / $fullVersion。"
}

# Copy an allowlisted bundle; never publish developer logs/PDB/root native_assets.json.
$stagingDir = Join-Path $repoRoot "build\windows-installer\$fullVersion\app"
if (Test-Path -LiteralPath $stagingDir) { Remove-Item -LiteralPath $stagingDir -Recurse -Force }
New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $releaseDir 'mission_book.exe') -Destination $stagingDir
Get-ChildItem -LiteralPath $releaseDir -Filter '*.dll' -File | Copy-Item -Destination $stagingDir
Copy-Item -LiteralPath (Join-Path $releaseDir 'data') -Destination $stagingDir -Recurse
# Flutter 会把依赖包的平台排除资产一并复制到构建输出；只分发 AssetManifest 实际引用的包资产。
$stagedAssets = Join-Path $stagingDir 'data\flutter_assets'
$manifestText = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes((Join-Path $stagedAssets 'AssetManifest.bin')))
$packagesDir = Join-Path $stagedAssets 'packages'
if (Test-Path -LiteralPath $packagesDir) {
    foreach ($file in @(Get-ChildItem -LiteralPath $packagesDir -Recurse -File)) {
        $relative = $file.FullName.Substring($stagedAssets.Length + 1).Replace('\', '/')
        if (-not $manifestText.Contains($relative)) {
            Remove-Item -LiteralPath $file.FullName -Force
        }
    }
    foreach ($dir in @(Get-ChildItem -LiteralPath $packagesDir -Recurse -Directory | Sort-Object FullName -Descending)) {
        if (@(Get-ChildItem -LiteralPath $dir.FullName -Force).Count -eq 0) {
            Remove-Item -LiteralPath $dir.FullName -Force
        }
    }
}
if ($env:MISSIONBOOK_OFFLINE_ASSETS) {
    $speech = Join-Path $env:MISSIONBOOK_OFFLINE_ASSETS 'speech/sensevoice'
    $target = Join-Path $stagingDir 'data/speech/sensevoice'
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    foreach ($name in @('model.int8.onnx', 'tokens.txt')) {
        Copy-Item -LiteralPath (Join-Path $speech $name) -Destination $target
    }
}
$noticePath = Join-Path $PSScriptRoot 'installer\ReleaseNotes.zh-CN.txt'
Copy-Item -LiteralPath $noticePath -Destination (Join-Path $stagingDir '发布说明.txt')
$unwanted = @(Get-ChildItem -LiteralPath $stagingDir -Recurse -File | Where-Object { $_.Extension -in @('.log', '.pdb') })
if ($unwanted.Count -gt 0) { throw '发布资源内发现日志或调试符号，请检查生成目录。' }
New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
$issPath = Join-Path $PSScriptRoot 'installer\MissionBook.iss'
& $CompilerPath "/DBuildDir=$stagingDir" "/DAppVersion=$version" "/DBuildNumber=$buildNumber" "/DOutputDir=$outputDir" $issPath
if ($LASTEXITCODE -ne 0) { throw "Inno Setup 编译失败：$LASTEXITCODE" }
if (-not (Test-Path -LiteralPath $setupPath -PathType Leaf)) { throw '未生成预期安装程序。' }
if (@(Get-ChildItem -LiteralPath $outputDir -Filter "$baseName*.bin" -File).Count -gt 0) {
    throw '出现分卷文件，不能作为独立 EXE 发布。'
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
$hash = (Get-FileHash -LiteralPath $setupPath -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$setupPath.sha256.txt", "$hash  $baseName.exe" + [Environment]::NewLine, $utf8)
$files = @(Get-ChildItem -LiteralPath $stagingDir -Recurse -File | Sort-Object FullName | ForEach-Object {
    [ordered]@{ path = $_.FullName.Substring($stagingDir.Length + 1).Replace('\', '/'); bytes = $_.Length;
        sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() }
})
$manifest = [ordered]@{
    product = 'MissionBook'; version = $fullVersion; platform = 'windows-x64';
    installer = "$baseName.exe"; installerSha256 = $hash;
    installerBytes = (Get-Item -LiteralPath $setupPath).Length;
    compilerSha256 = (Get-FileHash -LiteralPath $CompilerPath -Algorithm SHA256).Hash.ToLowerInvariant();
    generatedAtUtc = [DateTime]::UtcNow.ToString('o'); signed = $false; files = $files
}
[IO.File]::WriteAllText((Join-Path $outputDir "$baseName.manifest.json"), ($manifest | ConvertTo-Json -Depth 6), $utf8)
Copy-Item -LiteralPath $noticePath -Destination (Join-Path $outputDir "$baseName.README.txt")
Write-Output "安装程序：$setupPath"
Write-Output "SHA-256：$hash"
Write-Output '发布时只需分发 EXE；校验文件、清单和发布说明用于留档。当前未签名。'
