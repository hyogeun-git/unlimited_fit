# 언리미티드 핏 · 베타 설치 파일 만들기
#  - 안드로이드 APK (휴대폰에 직접 설치)
#  - 윈도우 프로그램 압축 파일 (코치용 PC 버전)
# 결과는 바탕화면 "언리미티드핏_베타" 폴더에 저장돼요.
# 실행: powershell -ExecutionPolicy Bypass -File tools\build_beta.ps1
#       (안드로이드만: -OnlyAndroid / 윈도우만: -OnlyWindows)

param([switch]$OnlyAndroid, [switch]$OnlyWindows)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$cfg = [IO.File]::ReadAllText((Resolve-Path 'lib\config\app_config.dart'))
$version = if ($cfg -match "version = '([^']+)'") { $Matches[1] } else { 'beta' }
$out = Join-Path ([Environment]::GetFolderPath('Desktop')) '언리미티드핏_베타'
New-Item -ItemType Directory -Force -Path $out | Out-Null

if (-not $OnlyWindows) {
  Write-Host "`n[안드로이드] APK 만드는 중… (처음엔 5~10분 걸릴 수 있어요)" -ForegroundColor Cyan
  flutter build apk --release
  if ($LASTEXITCODE -ne 0) { throw '안드로이드 빌드 실패: 위 빨간 메시지를 복사해 주세요.' }
  $apk = Join-Path $out "UnlimitedFit_$version.apk"
  Copy-Item 'build\app\outputs\flutter-apk\app-release.apk' $apk -Force
  Write-Host "  ✔ $apk" -ForegroundColor Green
}

if (-not $OnlyAndroid) {
  Write-Host "`n[윈도우] 프로그램 만드는 중…" -ForegroundColor Cyan
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw '윈도우 빌드 실패: 위 빨간 메시지를 복사해 주세요.' }
  $zip = Join-Path $out "UnlimitedFit_Windows_$version.zip"
  if (Test-Path $zip) { Remove-Item $zip -Force }
  Compress-Archive -Path 'build\windows\x64\runner\Release\*' -DestinationPath $zip
  Write-Host "  ✔ $zip" -ForegroundColor Green
}

Write-Host "`n✅ 완료! 바탕화면 '언리미티드핏_베타' 폴더를 열게요." -ForegroundColor Green
explorer $out
