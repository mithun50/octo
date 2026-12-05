# Takes a screenshot of the connected phone, saves it under build/shots/<name>.png at half size.
# Usage: pwsh tool/device/shot.ps1 <name>
param([Parameter(Mandatory)][string]$Name)
$a = "C:\android-sdk\platform-tools\adb.exe"
$dir = Join-Path (Get-Location) "build\shots"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$full = Join-Path $dir "$Name-full.png"
$out = Join-Path $dir "$Name.png"
& $a shell screencap -p /sdcard/octo_shot.png
& $a pull /sdcard/octo_shot.png $full | Out-Null
& $a shell rm /sdcard/octo_shot.png
python -c "from PIL import Image; im = Image.open(r'$full'); im.resize((im.width // 2, im.height // 2), Image.LANCZOS).save(r'$out')"
Remove-Item $full
$out
