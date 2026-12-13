# Builds a new Smart Deadline APK and publishes it as a GitHub Release.
# Phones with the app installed then see the round update button light up.
#
# Run it by double-clicking tool\publish-update.bat, or from PowerShell:
#   powershell -ExecutionPolicy Bypass -File tool\publish-update.ps1
#
# Build on the same computer every time: Android only accepts an update that
# is signed with the same key as the installed app.

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Repository = 'Yassine-Benchekroun/smart-deadline'
$AppDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'app'
$Settings = Join-Path $AppDir 'build-settings.json'
$Pubspec = Join-Path $AppDir 'pubspec.yaml'
$Utf8 = New-Object System.Text.UTF8Encoding($false)

function Stop-WithMessage([string]$Message) {
    Write-Host ''
    Write-Host $Message -ForegroundColor Red
    Write-Host ''
    Read-Host 'Press Enter to close'
    exit 1
}

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Stop-WithMessage 'Flutter was not found. Open this from the computer where you normally build the app.'
}

# 1. The app's server settings (the same values you build the app with).
if (-not (Test-Path $Settings)) {
    $template = @'
{
  "SUPABASE_URL": "https://qkbfsyxpdbijbooyknoj.supabase.co",
  "SUPABASE_PUBLISHABLE_KEY": "PASTE_YOUR_sb_publishable_KEY_HERE",
  "FIREBASE_API_KEY": "",
  "FIREBASE_APP_ID": "",
  "FIREBASE_SENDER_ID": "",
  "FIREBASE_PROJECT_ID": ""
}
'@
    [IO.File]::WriteAllText($Settings, $template, $Utf8)
    Start-Process notepad.exe $Settings
    Stop-WithMessage "First time only: fill in $Settings (it just opened in Notepad), save it, then run this again. This file stays on your computer and is never uploaded."
}
$values = Get-Content $Settings -Raw | ConvertFrom-Json
if ($values.SUPABASE_PUBLISHABLE_KEY -notmatch '^sb_publishable_') {
    Start-Process notepad.exe $Settings
    Stop-WithMessage "Paste your Supabase publishable key into $Settings, save it, then run this again."
}

# 2. Pick the next version number. It must be higher than both this
#    computer's last build and the newest published release.
$text = [IO.File]::ReadAllText($Pubspec)
$match = [regex]::Match($text, '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$')
if (-not $match.Success) { Stop-WithMessage 'Could not read the version line in app\pubspec.yaml.' }
$major = [int]$match.Groups[1].Value
$minor = [int]$match.Groups[2].Value
$patch = [int]$match.Groups[3].Value
$build = [int]$match.Groups[4].Value
try {
    $latest = Invoke-RestMethod "https://api.github.com/repos/$Repository/releases/latest" -Headers @{ 'User-Agent' = 'smart-deadline-publisher' }
    $published = [regex]::Match($latest.tag_name, '(\d+)$')
    if ($published.Success -and [int]$published.Value -gt $build) { $build = [int]$published.Value }
} catch {
    # Nothing published yet, or offline. The local number is used.
}
$build += 1
$patch += 1
$version = "$major.$minor.$patch"
$tag = "build-$build"
$newText = $text.Remove($match.Index, $match.Length).Insert($match.Index, "version: $version+$build")
[IO.File]::WriteAllText($Pubspec, $newText, $Utf8)
Write-Host "Building Smart Deadline $version (build $build)..." -ForegroundColor Cyan

# 3. Build the APK.
Push-Location $AppDir
try {
    flutter build apk --debug "--dart-define-from-file=build-settings.json"
    $ok = $LASTEXITCODE -eq 0
} finally {
    Pop-Location
}
if (-not $ok) {
    [IO.File]::WriteAllText($Pubspec, $text, $Utf8)
    Stop-WithMessage 'The build failed, so nothing was published. The version number was put back.'
}
$apk = Join-Path $AppDir "build\app\outputs\flutter-apk\SmartDeadline-$version.apk"
Copy-Item (Join-Path $AppDir 'build\app\outputs\flutter-apk\app-debug.apk') $apk -Force
$title = "Smart Deadline $version"

# 4. Publish. With the GitHub CLI signed in this is automatic; otherwise the
#    release page opens in the browser, ready for the APK to be dropped in.
$gh = Get-Command gh -ErrorAction SilentlyContinue
if ($gh) {
    gh release create $tag $apk --repo $Repository --title $title --notes "Update to $version"
    if ($LASTEXITCODE -eq 0) {
        Write-Host ''
        Write-Host "Published $title. Phones will see the update button light up." -ForegroundColor Green
        Read-Host 'Press Enter to close'
        exit 0
    }
}
$encodedTitle = [uri]::EscapeDataString($title)
Start-Process "https://github.com/$Repository/releases/new?tag=$tag&title=$encodedTitle"
Start-Process explorer.exe "/select,`"$apk`""
Write-Host ''
Write-Host 'Almost done. In the GitHub page that just opened:' -ForegroundColor Green
Write-Host "  1. Drag SmartDeadline-$version.apk from the folder window into the box that says 'Attach binaries'."
Write-Host '  2. Wait for the upload to finish, then click the green "Publish release" button.'
Write-Host "Leave the tag ($tag) and title as they are."
Write-Host ''
Read-Host 'Press Enter to close'
