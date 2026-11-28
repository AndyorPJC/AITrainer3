# 生成 App 图标（Windows PowerShell / 需要 .NET System.Drawing）
# 用法： powershell -ExecutionPolicy Bypass -File scripts\make-icons.ps1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$root      = Split-Path -Parent $PSScriptRoot
$wwwIcons  = Join-Path $root 'www\icons'
$appIcons  = Join-Path $root 'ios\Sources\Assets.xcassets\AppIcon.appiconset'
New-Item -ItemType Directory -Force $wwwIcons, $appIcons | Out-Null

$S = 1024
$bmp = New-Object System.Drawing.Bitmap($S, $S)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode     = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

# 背景渐变
$rect  = New-Object System.Drawing.Rectangle(0, 0, $S, $S)
$c1    = [System.Drawing.Color]::FromArgb(255, 92, 149, 255)   # #5C95FF
$c2    = [System.Drawing.Color]::FromArgb(255, 36, 71, 216)    # #2447D8
$brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, $c1, $c2, 48)
$g.FillRectangle($brush, $rect)

# 装饰圆
$w1 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(26, 255, 255, 255))
$g.FillEllipse($w1, 560, -220, 760, 760)
$w2 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(18, 255, 255, 255))
$g.FillEllipse($w2, -220, 640, 620, 620)

# 文字
$fmt = New-Object System.Drawing.StringFormat
$fmt.Alignment     = [System.Drawing.StringAlignment]::Center
$fmt.LineAlignment = [System.Drawing.StringAlignment]::Center

$white = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 255, 255, 255))
$soft  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(226, 255, 255, 255))

$fBig = New-Object System.Drawing.Font('Arial', 330, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
$g.DrawString('AI', $fBig, $white, (New-Object System.Drawing.RectangleF(0, 90, $S, 520)), $fmt)

$fSub = New-Object System.Drawing.Font('Microsoft YaHei', 84, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
$g.DrawString('训练师三级', $fSub, $soft, (New-Object System.Drawing.RectangleF(0, 610, $S, 150)), $fmt)

$g.Dispose()

# 缩放输出
function Save-Scaled([System.Drawing.Bitmap]$src, [int]$size, [string]$path) {
  $dst = New-Object System.Drawing.Bitmap($size, $size)
  $gg  = [System.Drawing.Graphics]::FromImage($dst)
  $gg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $gg.PixelOffsetMode   = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $gg.SmoothingMode     = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $gg.DrawImage($src, (New-Object System.Drawing.Rectangle(0, 0, $size, $size)))
  $gg.Dispose()
  $dst.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $dst.Dispose()
}

# 网页 / PWA 图标
Save-Scaled $bmp 180 (Join-Path $wwwIcons 'icon-180.png')
Save-Scaled $bmp 192 (Join-Path $wwwIcons 'icon-192.png')
Save-Scaled $bmp 512 (Join-Path $wwwIcons 'icon-512.png')

# Xcode AppIcon 各尺寸
$slots = @(
  @{ n = 'AppIcon-20@2x.png';   s = 40   },
  @{ n = 'AppIcon-20@3x.png';   s = 60   },
  @{ n = 'AppIcon-29@2x.png';   s = 58   },
  @{ n = 'AppIcon-29@3x.png';   s = 87   },
  @{ n = 'AppIcon-40@2x.png';   s = 80   },
  @{ n = 'AppIcon-40@3x.png';   s = 120  },
  @{ n = 'AppIcon-60@2x.png';   s = 120  },
  @{ n = 'AppIcon-60@3x.png';   s = 180  },
  @{ n = 'AppIcon-1024.png';    s = 1024 }
)
foreach ($slot in $slots) {
  Save-Scaled $bmp $slot.s (Join-Path $appIcons $slot.n)
}
$bmp.Dispose()

Write-Host "icons generated:"
Get-ChildItem $wwwIcons, $appIcons -Filter *.png | ForEach-Object { "  {0,-24} {1,5} px" -f $_.Name, '' }
