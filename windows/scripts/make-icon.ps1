<#
.SYNOPSIS
    由 macOS 资产目录的 PNG 生成 Windows 图标 MDreader/Assets/app.ico。
.DESCRIPTION
    与 Linux 端「复用 macOS PNG」同一思路。帧布局按兼容性最好的方式：16/32/48 为未压缩
    BMP 帧，256 为原始 PNG（48 在资产目录里没有，由 256 高质量缩小得到）。生成物入库，
    仅在源 PNG 变化时重跑：
        powershell -File scripts\make-icon.ps1
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

# windows/scripts/ -> windows/ -> repo root
$app = Split-Path -Parent $PSScriptRoot
$repo = Split-Path -Parent $app
$src = Join-Path $repo 'macos\MDreader\Assets.xcassets\AppIcon.appiconset'
$out = Join-Path $app 'MDreader\Assets\app.ico'

function Load-Bitmap([string]$path, [int]$size) {
    $img = [System.Drawing.Image]::FromFile($path)
    $bmp = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($img, 0, 0, $size, $size)
    $g.Dispose()
    $img.Dispose()
    return ,$bmp
}

# ICO 里的 DIB 帧：BITMAPINFOHEADER（高度翻倍）+ 自下而上的 BGRA 行 + AND 掩码。
function ConvertTo-BmpFrame([System.Drawing.Bitmap]$bmp) {
    $w = $bmp.Width
    $h = $bmp.Height
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([uint32]40); $bw.Write([int32]$w); $bw.Write([int32]($h * 2))
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]0)
    $bw.Write([uint32]($w * $h * 4)); $bw.Write([int32]0); $bw.Write([int32]0)
    $bw.Write([uint32]0); $bw.Write([uint32]0)
    for ($y = $h - 1; $y -ge 0; $y--) {
        for ($x = 0; $x -lt $w; $x++) {
            $c = $bmp.GetPixel($x, $y)
            $bw.Write([byte]$c.B); $bw.Write([byte]$c.G); $bw.Write([byte]$c.R); $bw.Write([byte]$c.A)
        }
    }
    # AND 掩码每行按 32 位对齐；透明度已由 alpha 表达，掩码全 0。
    $bw.Write((New-Object byte[] (([int][math]::Ceiling($w / 32.0)) * 4 * $h)))
    $bw.Flush()
    $bmp.Dispose()
    return ,($ms.ToArray())
}

$frames = @(
    @{ Size = 16; Data = (ConvertTo-BmpFrame (Load-Bitmap (Join-Path $src 'icon_16.png') 16)) },
    @{ Size = 32; Data = (ConvertTo-BmpFrame (Load-Bitmap (Join-Path $src 'icon_32.png') 32)) },
    @{ Size = 48; Data = (ConvertTo-BmpFrame (Load-Bitmap (Join-Path $src 'icon_256.png') 48)) },
    @{ Size = 256; Data = [System.IO.File]::ReadAllBytes((Join-Path $src 'icon_256.png')) }
)

$outMs = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter($outMs)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$frames.Count)   # ICONDIR
$offset = 6 + 16 * $frames.Count
foreach ($f in $frames) {
    $dim = if ($f.Size -ge 256) { 0 } else { $f.Size }                            # 256 记作 0
    $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32)
    $bw.Write([uint32]$f.Data.Length); $bw.Write([uint32]$offset)
    $offset += $f.Data.Length
}
foreach ($f in $frames) { $bw.Write([byte[]]$f.Data) }
$bw.Flush()

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
[System.IO.File]::WriteAllBytes($out, $outMs.ToArray())
Write-Host "Wrote $out ($($frames.Count) frames: $($frames.Size -join ', '))"
