# 一键构建 Windows 桌面端（检查依赖 → 构建 → 打印产物路径）。
#
# 用法（PowerShell）：
#   pwsh -File scripts/build_windows.ps1                 # release 构建（默认）
#   pwsh -File scripts/build_windows.ps1 -DebugBuild     # debug 构建
#   pwsh -File scripts/build_windows.ps1 -Bundle         # 额外打成 dist/pie-note-windows-x64-<mode>.zip
#
# 注意：参数名不能用 -Debug —— 那是 PowerShell 的通用参数，会冲突。
#
# Windows 端不需要 libsecret 那类额外开发包：密码走 flutter_secure_storage 的
# Windows 实现（系统凭据管理器），链接期只需 MSVC 与 Windows SDK。
# 前置条件见 AGENTS.md 4.3：Flutter 在 PATH 上，且安装了 Visual Studio 的
# 「使用 C++ 的桌面开发」工作负载（含 MSVC 与 Windows 10/11 SDK）。
#
# 另外 flutter_inappwebview_windows 的 CMake 会在构建时执行
# `nuget install Microsoft.Windows.ImplementationLibrary / Microsoft.Web.WebView2 /
# nlohmann.json`。没装 NuGet 时 CMake 只打一条 NOTICE，直到 MSBuild 阶段才报
# 「NUGET-NOTFOUND 退出码 9009 / MSB3073」。脚本会自己准备好 nuget.exe
# （优先 PATH，其次 .tools/nuget/，都没有就下载）并注入 PATH，让 CMake 的
# find_program(NUGET nuget) 能找到它。
[CmdletBinding()]
param(
  [switch]$DebugBuild,
  [switch]$Bundle
)

$ErrorActionPreference = 'Stop'
$mode = if ($DebugBuild) { 'debug' } else { 'release' }

$rootDir = Split-Path -Parent $PSScriptRoot
Set-Location $rootDir

# 国内镜像：首次 pub get / 拉引擎产物时需要。
$env:FLUTTER_STORAGE_BASE_URL = if ($env:FLUTTER_STORAGE_BASE_URL) { $env:FLUTTER_STORAGE_BASE_URL } else { 'https://storage.flutter-io.cn' }
$env:PUB_HOSTED_URL = if ($env:PUB_HOSTED_URL) { $env:PUB_HOSTED_URL } else { 'https://pub.flutter-io.cn' }

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw '[build-windows] 未找到 flutter，请先把 Flutter SDK 的 bin 目录加入 PATH。'
}

# 准备 nuget.exe：flutter_inappwebview_windows 需要它拉 WIL / WebView2 / nlohmann.json。
# 只放到本仓库 .tools/nuget/（已 gitignore），不改动系统 PATH。
function Initialize-NuGet {
  $nuget = Get-Command nuget -CommandType Application -ErrorAction SilentlyContinue
  if ($nuget) {
    Write-Host "[build-windows] 使用 PATH 上的 nuget：$($nuget.Source)"
    return
  }

  $toolsDir = Join-Path $rootDir '.tools\nuget'
  $nugetExe = Join-Path $toolsDir 'nuget.exe'
  if (-not (Test-Path $nugetExe)) {
    Write-Host '[build-windows] 未找到 nuget.exe，正在下载（仅首次）…'
    New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
    $tmpDir = Join-Path $toolsDir '_download'
    Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
    try {
      # 首选官方直链；不通时改用 NuGet.CommandLine 包里的 NuGet.exe
      # （另走 www.nuget.org 的 OData 端点，部分网络下 dist.nuget.org 不可达）。
      try {
        Invoke-WebRequest -Uri 'https://dist.nuget.org/win-x86-commandline/latest/nuget.exe' `
          -OutFile $nugetExe -UseBasicParsing -TimeoutSec 120
      } catch {
        Write-Host '[build-windows] dist.nuget.org 不可达，改用 NuGet.CommandLine 包…'
        $nupkg = Join-Path $tmpDir 'NuGet.CommandLine.nupkg'
        $zip = Join-Path $tmpDir 'NuGet.CommandLine.zip'
        Invoke-WebRequest -Uri 'https://www.nuget.org/api/v2/package/NuGet.CommandLine/6.11.1' `
          -OutFile $nupkg -UseBasicParsing -TimeoutSec 180
        Copy-Item -Force $nupkg $zip
        Expand-Archive -Path $zip -DestinationPath (Join-Path $tmpDir 'extracted') -Force
        Copy-Item -Force (Join-Path $tmpDir 'extracted\tools\NuGet.exe') $nugetExe
      }
      if ((Get-Item $nugetExe).Length -lt 1MB) {
        throw '下载到的 nuget.exe 大小异常（镜像返回了错误页？）'
      }
    } catch {
      Remove-Item -Force -Path $nugetExe -ErrorAction SilentlyContinue
      throw "[build-windows] 下载 nuget.exe 失败：$($_.Exception.Message)`n 可手动下载 dist.nuget.org 的 nuget.exe 放到 $toolsDir，或安装 NuGet 并加入 PATH。"
    } finally {
      Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
    }
  }

  $env:PATH = "$toolsDir;$env:PATH"
  Write-Host "[build-windows] 使用本地 nuget：$nugetExe"
}

Initialize-NuGet

# find_program(NUGET nuget) 的结果会缓存进 CMakeCache.txt。之前没装 NuGet 时构建过，
# 缓存里就是 NUGET:FILEPATH=NUGET-NOTFOUND，光改 PATH 不会让它重新探测。
# 这里检测到这种陈旧缓存就删掉 CMakeCache.txt，让 CMake 重新配置。
$cmakeCache = Join-Path $rootDir 'build\windows\x64\CMakeCache.txt'
if (Test-Path $cmakeCache) {
  $staleNuget = Select-String -Path $cmakeCache -Pattern '^NUGET:FILEPATH=.*NOTFOUND' -Quiet
  if ($staleNuget) {
    Write-Host '[build-windows] CMakeCache 里 NUGET 仍是 NOTFOUND，删除缓存以便重新探测…'
    Remove-Item -Force $cmakeCache
  }
}

Write-Host "[build-windows] flutter build windows --$mode"
flutter build windows "--$mode"
if ($LASTEXITCODE -ne 0) {
  throw "[build-windows] flutter build windows --$mode 失败（退出码 $LASTEXITCODE）。"
}

$bundleDir = Join-Path $rootDir "build\windows\x64\runner\$(if ($mode -eq 'debug') { 'Debug' } else { 'Release' })"
Write-Host "[build-windows] 产物：$bundleDir"

if ($Bundle) {
  $distDir = Join-Path $rootDir 'dist'
  New-Item -ItemType Directory -Force -Path $distDir | Out-Null
  $archive = Join-Path $distDir "pie-note-windows-x64-$mode.zip"
  if (Test-Path $archive) { Remove-Item $archive -Force }
  Compress-Archive -Path (Join-Path $bundleDir '*') -DestinationPath $archive
  Write-Host "[build-windows] 归档：$archive"
}
