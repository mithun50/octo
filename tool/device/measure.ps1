# Installs the profile APK, launches Octo, and prints OCTO_FRAMES lines for an idle period and a
# scroll period on the connected phone. Usage: pwsh tool/device/measure.ps1 [-SkipInstall]
param([switch]$SkipInstall, [int]$IdleSeconds = 4, [int]$Swipes = 4)
$a = "C:\android-sdk\platform-tools\adb.exe"
if (-not $SkipInstall) {
  & $a install -r build\app\outputs\flutter-apk\app-profile.apk | Select-Object -Last 1
}
& $a shell am force-stop com.octo.app
& $a shell monkey -p com.octo.app -c android.intent.category.LAUNCHER 1 | Out-Null
Start-Sleep 7
& $a logcat -c
Start-Sleep $IdleSeconds
"--- idle ($IdleSeconds s):"
$idle = & $a logcat -d -s flutter | Select-String OCTO_FRAMES
if ($idle) { $idle | ForEach-Object { $_.Line.Substring($_.Line.IndexOf('OCTO')) } } else { "no frames drawn" }
& $a logcat -c
for ($i = 0; $i -lt $Swipes; $i++) {
  & $a shell input swipe 540 1900 540 600 250
  Start-Sleep -Milliseconds 600
  & $a shell input swipe 540 700 540 1900 250
  Start-Sleep -Milliseconds 600
}
Start-Sleep 2
"--- scrolling:"
& $a logcat -d -s flutter | Select-String OCTO_FRAMES | ForEach-Object { $_.Line.Substring($_.Line.IndexOf('OCTO')) }
