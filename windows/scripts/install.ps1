<#
.SYNOPSIS
    用户级安装 MDreader for Windows（注册 .md 文件关联）。

.DESCRIPTION
    把 MDreader 复制到 %LOCALAPPDATA%\MDreader，并在 HKCU 下注册：
      - ProgId "MDreader.md" + .md 的 OpenWithProgids（出现在「打开方式」列表）+ 图标
      - Applications\MDreader.exe（出现在「选择其他应用」和「设置 → 默认应用」里）
      - 开始菜单快捷方式
    用户级注册（HKCU），无需管理员。

    只增改本应用自己的注册项：不改动 .md 的默认打开方式，也不触碰其它程序在
    HKCU\Software\Classes\.md 下登记的内容。

    -Source <目录|zip>  程序来源：含 MDreader.exe 的目录（如 publish），或 build.ps1
                        产出的 zip。缺省依次取：脚本所在目录（解压后的 zip）、已安装
                        目录（此时只重新注册）。
    -SetDefault         注册后引导在系统设置中选择默认应用（Windows 10/11 的 UserChoice
                        有 hash 保护，脚本无法静默设默认）。
    -Uninstall          删除程序文件与本应用的注册项；保留缓存库（cache.db、docs\、*.json）。
    -PurgeData          与 -Uninstall 连用：连同缓存库一起删除。
#>
param(
    [string]$Source,
    [switch]$SetDefault,
    [switch]$Uninstall,
    [switch]$PurgeData
)

$ErrorActionPreference = 'Stop'

$AppId = 'MDreader.md'
$AppName = 'MDreader'
$ExeName = 'MDreader.exe'
$InstallDir = Join-Path $env:LOCALAPPDATA 'MDreader'
$MdOpenWithKey = 'HKCU:\Software\Classes\.md\OpenWithProgids'
$AppKey = "HKCU:\Software\Classes\Applications\$ExeName"
$ShortcutPath = Join-Path ([Environment]::GetFolderPath('Programs')) "$AppName.lnk"

# 安装目录同时也是数据目录（见 MainWindow.DataDir）；卸载时默认保留这些。
$UserDataItems = @('cache.db', 'cache.db-shm', 'cache.db-wal', 'docs', 'session.json', 'zoom.json', 'config.json')

function Get-InstalledAppProcess {
    Get-Process -Name $AppName -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($InstallDir, [StringComparison]::OrdinalIgnoreCase) }
}

if ($Uninstall) {
    Write-Host "正在卸载 $AppName ..."
    Get-InstalledAppProcess | Stop-Process -Force

    # 只移除自己的值，不删整个 .md 键：那里还有其它程序登记的 OpenWithProgids。
    if (Test-Path -LiteralPath $MdOpenWithKey) {
        Remove-ItemProperty -Path $MdOpenWithKey -Name $AppId -ErrorAction SilentlyContinue
    }
    Remove-Item -Path "HKCU:\Software\Classes\$AppId" -Recurse -ErrorAction SilentlyContinue
    Remove-Item -Path $AppKey -Recurse -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $ShortcutPath -Force -ErrorAction SilentlyContinue

    Get-ChildItem -LiteralPath $InstallDir -Force -ErrorAction SilentlyContinue |
        Where-Object { $UserDataItems -notcontains $_.Name } |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    if ($PurgeData) {
        Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "已删除程序文件和缓存数据（$InstallDir）。"
    }
    else {
        Write-Host "已删除程序文件；缓存数据保留在 ${InstallDir}（cache.db、docs\、*.json），加 -PurgeData 可一并删除。"
    }
    return
}

# 定位程序来源：-Source（目录或 zip）> 脚本所在目录（解压后的 zip）> 已安装目录（只重新注册）。
$src = $null
$staging = $null
try {
    if ($Source) {
        if (-not (Test-Path -LiteralPath $Source)) { throw "找不到 -Source：$Source" }
        if (Test-Path -LiteralPath $Source -PathType Leaf) {
            # build.ps1 产出的 zip：先解压到临时目录。
            $staging = Join-Path ([IO.Path]::GetTempPath()) ('mdreader-install-' + [Guid]::NewGuid().ToString('N'))
            Expand-Archive -LiteralPath $Source -DestinationPath $staging -Force
            $src = $staging
        }
        else {
            $src = (Resolve-Path -LiteralPath $Source).Path
        }
    }
    elseif ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot $ExeName))) {
        $src = $PSScriptRoot
    }
    elseif (Test-Path -LiteralPath (Join-Path $InstallDir $ExeName)) {
        $src = $InstallDir
    }

    if (-not $src -or -not (Test-Path -LiteralPath (Join-Path $src $ExeName))) {
        throw "找不到 $ExeName。请用 -Source 指向包含它的目录（如 publish）或 build.ps1 产出的 zip，或把本脚本放在 exe 旁边运行。"
    }

    if ((Resolve-Path -LiteralPath $src).Path -ne $InstallDir) {
        # 运行中的 exe/dll 会被锁定；复制到一半失败会留下残缺的安装。
        if (Get-InstalledAppProcess) { throw "$AppName 正在运行，请先关闭它再安装。" }

        New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
        Copy-Item -Path (Join-Path $src '*') -Destination $InstallDir -Recurse -Force
    }
}
finally {
    if ($staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
}
$exe = Join-Path $InstallDir $ExeName

# ProgId（HKCU = 用户级，免管理员）：显示名 + 「Open with」动词 + 打开命令 + 图标。均为本应用自己的键。
$progKey = "HKCU:\Software\Classes\$AppId"
if (-not (Test-Path -LiteralPath $progKey)) { New-Item -Path $progKey -Force | Out-Null }
Set-ItemProperty -Path $progKey -Name '(default)' -Value $AppName
Set-ItemProperty -Path $progKey -Name 'FriendlyTypeName' -Value $AppName

$openKey = Join-Path $progKey 'shell\open'
New-Item -Path (Join-Path $openKey 'command') -Force | Out-Null
Set-ItemProperty -Path $openKey -Name '(default)' -Value "Open with $AppName"
Set-ItemProperty -Path (Join-Path $openKey 'command') -Name '(default)' -Value "`"$exe`" `"%1`""

$iconKey = Join-Path $progKey 'DefaultIcon'
New-Item -Path $iconKey -Force | Out-Null
Set-ItemProperty -Path $iconKey -Name '(default)' -Value "`"$exe`",0"

# Applications\<exe>：让应用出现在「选择其他应用」和「设置 → 默认应用」的候选里。
foreach ($sub in 'DefaultIcon', 'SupportedTypes', 'shell\open\command') {
    New-Item -Path (Join-Path $AppKey $sub) -Force | Out-Null
}
Set-ItemProperty -Path $AppKey -Name 'FriendlyAppName' -Value $AppName
Set-ItemProperty -Path (Join-Path $AppKey 'DefaultIcon') -Name '(default)' -Value "`"$exe`",0"
Set-ItemProperty -Path (Join-Path $AppKey 'shell\open\command') -Name '(default)' -Value "`"$exe`" `"%1`""
# SupportedTypes 的值按惯例是 REG_NONE；PowerShell 5.1 的注册表提供程序写不出这种类型，直接走 .NET。
$supportedTypes = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("Software\Classes\Applications\$ExeName\SupportedTypes")
$supportedTypes.SetValue('.md', [byte[]]@(), [Microsoft.Win32.RegistryValueKind]::None)
$supportedTypes.Dispose()

# .md -> OpenWithProgids，使 MDreader 进入「打开方式」列表。
# 只新增/覆盖 MDreader.md 这一个值。不能对已存在的键 New-Item -Force：注册表提供程序会
# 重建该键，连同默认值和所有子键一并清空——也就是其它程序在这里的登记。
if (-not (Test-Path -LiteralPath $MdOpenWithKey)) { New-Item -Path $MdOpenWithKey -Force | Out-Null }
New-ItemProperty -Path $MdOpenWithKey -Name $AppId -Value ([byte[]](0, 0, 0, 0)) -PropertyType Binary -Force | Out-Null

# 开始菜单快捷方式。
$wsh = New-Object -ComObject WScript.Shell
$shortcut = $wsh.CreateShortcut($ShortcutPath)
$shortcut.TargetPath = $exe
$shortcut.WorkingDirectory = $InstallDir
$shortcut.IconLocation = "$exe,0"
$shortcut.Save()

# 让资源管理器立刻刷新文件关联（否则「打开方式」列表和图标要到下次登录才更新）。
Add-Type -Namespace Win32 -Name Shell -MemberDefinition '
    [DllImport("shell32.dll")] public static extern void SHChangeNotify(int wEventId, int uFlags, IntPtr dwItem1, IntPtr dwItem2);'
[Win32.Shell]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)   # SHCNE_ASSOCCHANGED

Write-Host "$AppName 已安装到 $InstallDir"
Write-Host '已注册 .md 关联：在「打开方式」列表与「默认应用」候选中可见（未改动当前默认打开方式）。'
Write-Host "开始菜单快捷方式：$ShortcutPath"

if ($SetDefault) {
    Write-Host ''
    Write-Host '注意：Windows 10/11 的默认应用（UserChoice）带 hash 保护，脚本无法静默设置。请打开：'
    Write-Host '  设置 → 应用 → 默认应用 → 按文件类型选择 .md → 选 MDreader'
}
