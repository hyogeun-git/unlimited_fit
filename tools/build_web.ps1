# 언리미티드 핏 · 웹앱(베타) 만들기
#  1) 웹 설정: 탭 제목, 홈 화면 추가 시 이름·색, 로딩 화면
#  2) 웹 아이콘
#  3) 웹 빌드 → 바탕화면 "언리미티드핏_베타\web" 폴더
#  4) Netlify 업로드 페이지 열기 (폴더를 끌어다 놓으면 배포 끝)
# 실행: powershell -ExecutionPolicy Bypass -File tools\build_web.ps1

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

Write-Host "`n[1/4] 웹 설정" -ForegroundColor Cyan
Edit-File 'web\index.html' {
  param($t)
  $t = $t -replace '<html>', '<html lang="ko">'
  $t = $t -replace '<meta name="description" content="[^"]*">', '<meta name="description" content="운동 코칭 앱 언리미티드 핏">'
  $t = $t -replace '<meta name="apple-mobile-web-app-title" content="[^"]*">', '<meta name="apple-mobile-web-app-title" content="언리미티드 핏">'
  $t = $t -replace '<title>[^<]*</title>', '<title>언리미티드 핏</title>'
  if ($t -notmatch 'name="theme-color"') {
    $t = $t -replace '</head>', ('  <meta name="theme-color" content="#0B0D10">' + "`n" + '</head>')
  }
  $t = $t -replace 'name="theme-color" content="#0B0D10"', 'name="theme-color" content="#16181D"'
  if ($t -notmatch 'uf-loading-v2') {
    # 예전 로딩 문구 지우고, 인트로와 같은 로고 로딩으로 교체 (한 번만)
    $t = [regex]::Replace($t, '(?s)\s*<style>body\{margin:0;background:#0B0D10;\}#uf-loading.*?</style>', '')
    $t = [regex]::Replace($t, '(?s)\s*<div id="uf-loading">.*?</div>', '')
    $loading = @"
  <style id="uf-loading-v2">body{margin:0;background:#16181D;}#uf-loading{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;background:#16181D;transition:opacity .35s;z-index:9999}#uf-loading .t{width:112px;height:112px;border-radius:26px;background:linear-gradient(135deg,#252932,#16181D);border:1px solid rgba(255,255,255,.1);box-shadow:0 0 36px rgba(90,184,240,.22);animation:ufp 1.4s ease-in-out infinite alternate}#uf-loading path{stroke-dasharray:120;stroke-dashoffset:120;animation:ufd 1.6s ease-in-out infinite}@keyframes ufd{0%{stroke-dashoffset:120}60%,100%{stroke-dashoffset:0}}@keyframes ufp{to{transform:scale(1.04);box-shadow:0 0 48px rgba(90,184,240,.35)}}</style>
  <div id="uf-loading"><div class="t"><svg viewBox="0 0 100 100" width="112" height="112"><g fill="#F2F5F8"><rect x="13" y="31" width="12" height="38" rx="4"/><rect x="25" y="37" width="7" height="26" rx="3"/><rect x="75" y="31" width="12" height="38" rx="4"/><rect x="68" y="37" width="7" height="26" rx="3"/></g><path d="M50 50C46 43 40 40.5 36 43.5C32.5 46.5 32.5 53.5 36 56.5C40 59.5 46 57 50 50C54 43 60 40.5 64 43.5C67.5 46.5 67.5 53.5 64 56.5C60 59.5 54 57 50 50" fill="none" stroke="#5AB8F0" stroke-width="6" stroke-linecap="round"/></svg></div></div>
  <script>window.addEventListener("flutter-first-frame",function(){var e=document.getElementById("uf-loading");if(e){e.style.opacity="0";setTimeout(function(){e.remove()},400)}});</script>
"@
    $t = $t -replace '(<body>\s*)', ('$1' + $loading)
  }
  return $t
}
Edit-File 'web\manifest.json' {
  param($t)
  $t = $t -replace '"name":\s*"[^"]*"', '"name": "언리미티드 핏"'
  $t = $t -replace '"short_name":\s*"[^"]*"', '"short_name": "언리미티드 핏"'
  $t = $t -replace '"description":\s*"[^"]*"', '"description": "운동 코칭 앱 언리미티드 핏"'
  $t = $t -replace '"background_color":\s*"[^"]*"', '"background_color": "#16181D"'
  $t = $t -replace '"theme_color":\s*"[^"]*"', '"theme_color": "#16181D"'
  return $t
}

Write-Host "`n[2/4] 웹 아이콘" -ForegroundColor Cyan
flutter pub add dev:flutter_launcher_icons
dart run flutter_launcher_icons
if ($LASTEXITCODE -ne 0) { Write-Host '  (아이콘 생성 실패 - 기본 아이콘으로 계속 진행해요)' -ForegroundColor Yellow }

Write-Host "`n[3/4] 웹 빌드 중… (1~3분)" -ForegroundColor Cyan
flutter build web --release
if ($LASTEXITCODE -ne 0) { throw '웹 빌드 실패: 위 빨간 메시지를 복사해 주세요.' }

$out = Join-Path ([Environment]::GetFolderPath('Desktop')) '언리미티드핏_베타'
$webOut = Join-Path $out 'web'
New-Item -ItemType Directory -Force -Path $out | Out-Null
if (Test-Path $webOut) { Remove-Item $webOut -Recurse -Force }
Copy-Item 'build\web' $webOut -Recurse
Write-Host "  ✔ $webOut" -ForegroundColor Green

Write-Host "`n[4/4] 배포 페이지 열기" -ForegroundColor Cyan
Write-Host '  열리는 Netlify 페이지에 바탕화면 "언리미티드핏_베타\web" 폴더를 통째로 끌어다 놓으세요.'
explorer $out
Start-Process 'https://app.netlify.com/drop'
Write-Host "`n✅ 완료!" -ForegroundColor Green
