# 언리미티드 핏 · 비공개 베타 준비 (여러 번 실행해도 괜찮아요)
#  1) 앱 이름: 휴대폰에 "언리미티드 핏"으로 표시
#  2) 안드로이드 인터넷 권한 (정식 빌드에 꼭 필요)
#  3) iOS 카메라·마이크·사진 권한 안내 문구
#  4) 윈도우 창 제목
#  5) 앱 아이콘 생성
# 실행: powershell -ExecutionPolicy Bypass -File tools\beta_setup.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Edit-File([string]$path, [scriptblock]$change) {
  if (-not (Test-Path $path)) { Write-Host "  (건너뜀) $path 파일이 없어요"; return }
  $before = [IO.File]::ReadAllText((Resolve-Path $path))
  $after = & $change $before
  if ($after -ne $before) {
    [IO.File]::WriteAllText((Resolve-Path $path), $after, $utf8)
    Write-Host "  ✔ $path"
  } else {
    Write-Host "  - $path (이미 적용됨)"
  }
}

Write-Host "`n[1/3] 앱 이름 · 권한 설정" -ForegroundColor Cyan

Edit-File 'android\app\src\main\AndroidManifest.xml' {
  param($t)
  if ($t -notmatch 'android\.permission\.INTERNET') {
    $t = $t -replace '(<manifest[^>]*>)', ('$1' + "`n    <uses-permission android:name=`"android.permission.INTERNET`"/>")
  }
  $t = $t -replace 'android:label="[^"]*"', 'android:label="언리미티드 핏"'
  return $t
}

Edit-File 'ios\Runner\Info.plist' {
  param($t)
  $t = $t -replace '(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)', '${1}언리미티드 핏${2}'
  $add = ''
  if ($t -notmatch 'NSCameraUsageDescription') {
    $add += "`n`t<key>NSCameraUsageDescription</key>`n`t<string>운동 자세 영상을 촬영하기 위해 카메라를 사용해요.</string>"
  }
  if ($t -notmatch 'NSMicrophoneUsageDescription') {
    $add += "`n`t<key>NSMicrophoneUsageDescription</key>`n`t<string>운동 영상을 소리와 함께 촬영하기 위해 마이크를 사용해요.</string>"
  }
  if ($t -notmatch 'NSPhotoLibraryUsageDescription') {
    $add += "`n`t<key>NSPhotoLibraryUsageDescription</key>`n`t<string>앨범에 있는 운동 영상을 올리기 위해 사진 보관함에 접근해요.</string>"
  }
  if ($add -ne '') {
    $t = $t -replace '(</dict>\s*</plist>)', ($add + "`n" + '$1')
  }
  return $t
}

Edit-File 'windows\runner\main.cpp' {
  param($t)
  return ($t -replace 'window\.Create\(L"[^"]*"', 'window.Create(L"Unlimited Fit"')
}

Write-Host "`n[2/3] 앱 아이콘 만들기" -ForegroundColor Cyan
flutter pub add dev:flutter_launcher_icons
if ($LASTEXITCODE -ne 0) { throw 'flutter_launcher_icons 설치 실패' }
dart run flutter_launcher_icons
if ($LASTEXITCODE -ne 0) { throw '아이콘 생성 실패' }

Write-Host "`n[3/3] 확인" -ForegroundColor Cyan
$m = [IO.File]::ReadAllText((Resolve-Path 'android\app\src\main\AndroidManifest.xml'))
Write-Host ("  안드로이드 인터넷 권한: " + ($m -match 'android\.permission\.INTERNET'))
Write-Host ("  안드로이드 앱 이름:     " + ($m -match 'android:label="언리미티드 핏"'))
Write-Host "`n✅ 베타 준비 완료! 이제 tools\build_beta.ps1 로 설치 파일을 만들 수 있어요." -ForegroundColor Green
