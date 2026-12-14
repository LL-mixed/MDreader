<#
.SYNOPSIS
    打包 Windows 便携版（self-contained zip，解压即用）。
.DESCRIPTION
    dotnet publish -r win-x64 --self-contained，并开启 WindowsAppSDKSelfContained：产物
    自带 .NET 运行时与 Windows App Runtime，目标机器无需预装任何运行时或框架包。
    输出到 publish/，连同 install.ps1 一起压缩为 mdreader-windows-x64.zip：
        解压 -> 右键 install.ps1 ->「使用 PowerShell 运行」 即完成用户级安装。
#>
$ErrorActionPreference = 'Stop'

# windows/scripts/ -> windows/
$root = Split-Path -Parent $PSScriptRoot
$proj = Join-Path $root 'MDreader\MDreader.csproj'
$out = Join-Path $root 'publish'
$zip = Join-Path $root 'mdreader-windows-x64.zip'

Remove-Item -Recurse -Force $out -ErrorAction SilentlyContinue
Remove-Item -Force $zip -ErrorAction SilentlyContinue

# Self-contained Windows App SDK refuses Platform=AnyCPU (the default when publishing a single
# project), so pass the platform matching the RID explicitly.
dotnet publish $proj -c Release -r win-x64 -p:Platform=x64 -p:WindowsAppSDKSelfContained=true --self-contained true -o $out
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }

# Ship the installer next to the exe so the extracted zip installs on its own.
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'install.ps1') -Destination $out -Force

Compress-Archive -Path (Join-Path $out '*') -DestinationPath $zip -Force
Write-Host "Published: $zip"
