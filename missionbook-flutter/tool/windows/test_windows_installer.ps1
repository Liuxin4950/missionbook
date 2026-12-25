[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$CompilerPath)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$CompilerPath = (Resolve-Path -LiteralPath $CompilerPath).Path
$pubspec = Get-Content -LiteralPath (Join-Path $repoRoot 'pubspec.yaml') -Raw -Encoding UTF8
$match = [regex]::Match($pubspec, '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$')
if (-not $match.Success) { throw '无法读取版本。' }
$version = $match.Groups[1].Value
$buildNumber = [int]$match.Groups[2].Value
if ($buildNumber -lt 1) { throw '测试需要 buildNumber >= 1，以构造模拟前版。' }
$stagingDir = Join-Path $repoRoot "build\windows-installer\$version+$buildNumber\app"
if (-not (Test-Path -LiteralPath (Join-Path $stagingDir 'mission_book.exe'))) { throw '请先运行正式打包命令。' }
$testRoot = Join-Path $repoRoot ('build\windows-installer\smoke\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$installDir = Join-Path $testRoot '安装 测试\MissionBook'
$testKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{486B591C-B47A-4249-BC4B-F8ADAE8B72D9}_is1'
$menuLink = Join-Path ([Environment]::GetFolderPath('Programs')) 'MissionBook Installer Test.lnk'
$desktopLink = Join-Path ([Environment]::GetFolderPath('Desktop')) 'MissionBook Installer Test.lnk'
$userDataMain = Join-Path $env:APPDATA 'chat.liuxin\Mission Book Installer Test'
$userDataUsage = Join-Path $env:APPDATA 'MissionBook-InstallerTest'
$userDataLocal = Join-Path $env:LOCALAPPDATA 'MissionBook-InstallerTest'
$userDataKey = 'HKCU:\Software\MissionBook-InstallerTest'
$productionDataMain = Join-Path $env:APPDATA 'chat.liuxin\Mission Book'
$productionDataMainExisted = Test-Path -LiteralPath $productionDataMain
if ((Test-Path -LiteralPath $testKey) -or (Test-Path -LiteralPath $menuLink) -or (Test-Path -LiteralPath $desktopLink)) {
    throw '发现已有测试安装或快捷方式；请先通过 Windows 设置卸载 MissionBook Installer Test。'
}
foreach ($path in @($userDataMain, $userDataUsage, $userDataLocal, $userDataKey)) {
    if (Test-Path -LiteralPath $path) { throw "发现已有测试历史数据：$path；请先清理后重试。" }
}
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$issPath = Join-Path $PSScriptRoot 'installer\MissionBook.iss'
foreach ($number in @(($buildNumber - 1), $buildNumber)) {
    & $CompilerPath '/Q' '/DTestPackage=1' "/DBuildDir=$stagingDir" "/DAppVersion=$version" "/DBuildNumber=$number" "/DOutputDir=$testRoot" $issPath *> (Join-Path $testRoot "compile-$number.log")
    if ($LASTEXITCODE -ne 0) { throw "测试包编译失败：$number；见 $testRoot" }
}

function Invoke-Setup([string]$FilePath, [string[]]$Arguments) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $FilePath
    $info.Arguments = $Arguments -join ' '
    $info.UseShellExecute = $false
    $info.WorkingDirectory = $testRoot
    $temp = Join-Path $testRoot 'temp'
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    $info.EnvironmentVariables['TEMP'] = $temp
    $info.EnvironmentVariables['TMP'] = $temp
    $process = [Diagnostics.Process]::Start($info)
    if (-not $process.WaitForExit(180000)) { $process.Kill(); throw "安装器超时：$FilePath" }
    if ($process.ExitCode -ne 0) { throw "安装器退出失败：$($process.ExitCode)；见 $testRoot" }
}
function Assert-Payload {
    $files = @(Get-ChildItem -LiteralPath $stagingDir -Recurse -File)
    foreach ($file in $files) {
        $relative = $file.FullName.Substring($stagingDir.Length + 1)
        $installed = Join-Path $installDir $relative
        if (-not (Test-Path -LiteralPath $installed -PathType Leaf) -or
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne
            (Get-FileHash -LiteralPath $installed -Algorithm SHA256).Hash) { throw "安装载荷不一致：$relative" }
    }
    foreach ($link in @($menuLink, $desktopLink)) {
        if (-not (Test-Path -LiteralPath $link)) { throw "缺少快捷方式：$link" }
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($link)
        if ($shortcut.TargetPath -ne (Join-Path $installDir 'mission_book.exe') -or $shortcut.WorkingDirectory -ne $installDir) {
            throw "快捷方式目标错误：$link"
        }
    }
    return $files.Count
}
function New-TestUserData {
    foreach ($path in @($userDataMain, (Join-Path $userDataMain 'attachments'), $userDataUsage, (Join-Path $userDataUsage 'usage'), $userDataLocal, (Join-Path $userDataLocal 'development_runtime'))) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    Set-Content -LiteralPath (Join-Path $userDataMain 'mission_book.sqlite') -Value 'sqlite-placeholder' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $userDataMain 'attachments\file.bin') -Value 'attachment' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $userDataUsage 'usage\state.json') -Value '{}' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $userDataLocal 'development_runtime\dsh-web.patch.yml') -Value 'patch' -Encoding UTF8
    New-Item -Path $userDataKey -Force | Out-Null
    New-ItemProperty -LiteralPath $userDataKey -Name 'AssistantOverlay' -Value 1 -PropertyType DWord | Out-Null
}
function Assert-TestUserData([bool]$Expected) {
    foreach ($path in @($userDataMain, $userDataUsage, $userDataLocal, $userDataKey)) {
        if ((Test-Path -LiteralPath $path) -ne $Expected) { throw "测试历史数据状态错误（预期存在=$Expected）：$path" }
    }
}
function Assert-Uninstalled {
    foreach ($path in @((Join-Path $installDir 'mission_book.exe'), (Join-Path $installDir 'data'), $menuLink, $desktopLink, $testKey)) {
        if (Test-Path -LiteralPath $path) { throw "卸载残留已登记文件或入口：$path" }
    }
}
function Wait-UninstallerFinished {
    # unins000.exe 首阶段会启动临时目录的第二阶段后退出，需等待其完成文件与自清理。
    for ($attempt = 0; $attempt -lt 150; $attempt++) {
        $leftover = @(Get-ChildItem -LiteralPath $installDir -Filter 'unins*' -ErrorAction SilentlyContinue)
        if ($leftover.Count -eq 0) { return }
        Start-Sleep -Milliseconds 200
    }
    throw '卸载程序未在预期时间内完成清理。'
}
# Simulated previous installer metadata uses the same app payload, never an old DB.
$previous = Join-Path $testRoot "MissionBook-InstallerTest-$version+$($buildNumber - 1).exe"
$current = Join-Path $testRoot "MissionBook-InstallerTest-$version+$buildNumber.exe"
$common = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/LANG=chinesesimplified', '/TASKS=desktopicon')
Invoke-Setup $previous ($common + @("/DIR=`"$installDir`"", "/LOG=`"$(Join-Path $testRoot 'install.log')`""))
$count = Assert-Payload
if ((Get-ItemProperty -LiteralPath $testKey).DisplayVersion -ne "$version+$($buildNumber - 1)") { throw '首次安装卸载注册版本错误。' }
# Unregistered user file must survive both upgrade and uninstall.
$marker = Join-Path $installDir 'user-retention-check.txt'
Set-Content -LiteralPath $marker -Value 'keep-user-file' -Encoding UTF8
Invoke-Setup $current ($common + @("/LOG=`"$(Join-Path $testRoot 'upgrade.log')`""))
$count = Assert-Payload
if ((Get-ItemProperty -LiteralPath $testKey).DisplayVersion -ne "$version+$buildNumber") { throw '更新未覆盖卸载注册版本。' }
if ((Get-Content -LiteralPath $marker -Raw).Trim() -ne 'keep-user-file') { throw '升级误删用户文件。' }
New-TestUserData
# 静默卸载默认保留历史数据，未登记的安装目录文件同样不得被删除。
$uninstaller = Join-Path $installDir 'unins000.exe'
Invoke-Setup $uninstaller @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$(Join-Path $testRoot 'uninstall-keep-data.log')`"")
Wait-UninstallerFinished
Assert-Uninstalled
if (-not (Test-Path -LiteralPath $marker)) { throw '卸载误删未登记用户文件。' }
Assert-TestUserData $true
# 重新安装后显式传入 /DELETEDATA=1，验证历史数据与注册表被清理。
Invoke-Setup $current ($common + @("/DIR=`"$installDir`"", "/LOG=`"$(Join-Path $testRoot 'reinstall.log')`""))
$count = Assert-Payload
New-TestUserData
$uninstaller = Join-Path $installDir 'unins000.exe'
Invoke-Setup $uninstaller @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/DELETEDATA=1', "/LOG=`"$(Join-Path $testRoot 'uninstall-delete-data.log')`"")
Wait-UninstallerFinished
Assert-Uninstalled
if (-not (Test-Path -LiteralPath $marker)) { throw '卸载历史数据时误删未登记安装目录文件。' }
Assert-TestUserData $false
if ((Test-Path -LiteralPath $productionDataMain) -ne $productionDataMainExisted) { throw '测试卸载改动了真实用户数据目录。' }
$result = [ordered]@{ passed = $true; payloadFiles = $count; freshInstall = $true; upgrade = $true;
    shortcuts = $true; uninstall = $true; unregisteredFileRetained = $true;
    userDataKeptByDefault = $true; userDataDeletedWhenChosen = $true;
    launchedApp = $false; databaseMigrationTested = $false; installationPath = $installDir;
    windows = [Environment]::OSVersion.VersionString; completedAt = [DateTime]::Now.ToString('o') }
$result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $testRoot 'result.json') -Encoding UTF8
Write-Output ($result | ConvertTo-Json)
