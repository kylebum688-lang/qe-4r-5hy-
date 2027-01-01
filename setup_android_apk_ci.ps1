# setup_android_apk_ci.ps1
# Generates an Android 12+ (API 31+) Godot 4.8 export preset and GitHub Actions APK builder.

param(
    [string]$ProjectDir = ".",
    [string]$GodotVersion = "4.8",
    [string]$PackageName = "com.ariccodani.lanfps",
    [string]$AppName = "LWRP LAN FPS",
    [int]$MinSdk = 31,
    [int]$TargetSdk = 34
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$root = (Resolve-Path $ProjectDir).Path
$projectFile = Join-Path $root "project.godot"
if (-not (Test-Path $projectFile)) {
    throw "project.godot not found in $root. Run this inside your Godot project folder."
}

$presetPath = Join-Path $root "export_presets.cfg"
$presetContent = @"
[preset.0]

name="Android"
platform="Android"
runnable=true
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path="build/android/game-debug.apk"
encryption_include_filters=""
encryption_exclude_filters=""
encrypt_pck=false
encrypt_directory=false

[preset.0.options]

custom_template/debug=""
custom_template/release=""
gradle_build/use_gradle_build=false
architectures/arm64-v8a=true
architectures/armeabi-v7a=false
architectures/x86_64=false
architectures/x86=false
package/unique_name="$PackageName"
package/name="$AppName"
package/min_sdk=$MinSdk
package/target_sdk=$TargetSdk
package/signed=false
package/export_format=0
permissions/internet=true
permissions/access_network_state=true
permissions/access_wifi_state=true
permissions/change_wifi_multicast_state=true
screen/immersive_mode=true
xr_features/xr_mode=0
"@

Set-Content -Path $presetPath -Value $presetContent -Encoding UTF8

$workflowDir = Join-Path $root ".github\workflows"
New-Item -ItemType Directory -Path $workflowDir -Force | Out-Null
$workflowPath = Join-Path $workflowDir "build-android-apk.yml"

$workflowContent = @"
name: Build Godot Android APK

on:
  workflow_dispatch:
  push:
    branches: [ main, master ]

jobs:
  export-apk:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout project
        uses: actions/checkout@v4

      - name: Ensure build output folder exists
        run: mkdir -p build/android

      - name: Export Android APK (Godot $GodotVersion)
        uses: dulvui/godot-android-export@v1
        with:
          godot_version: "$GodotVersion"
          release_type: "stable"
          preset_name: "Android"
          export_path: "build/android/game-debug.apk"
          export_as_aab: "false"

      - name: Upload APK artifact
        uses: actions/upload-artifact@v4
        with:
          name: redmi-14c-android12-apk
          path: build/android/game-debug.apk
          retention-days: 14
"@

Set-Content -Path $workflowPath -Value $workflowContent -Encoding UTF8

Write-Host "Generated:"
Write-Host "  - $presetPath"
Write-Host "  - $workflowPath"
Write-Host "Next: git add export_presets.cfg .github/workflows/build-android-apk.yml && git commit -m 'Add Android APK CI' && git push"