# 언리미티드 핏 영상 분석 워커 실행 (효근님 PC)
# 처음: 파이썬 가상환경 만들고 필요한 것 설치 (5~10분, 한 번만)
# 다음부터: 바로 실행. 끄려면 Ctrl+C
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if (-not (Test-Path 'config.json')) {
  Copy-Item 'config.example.json' 'config.json'
  Write-Host "config.json 을 만들었어요. 메모장으로 열어 service_role 키를 넣고 다시 실행해 주세요." -ForegroundColor Yellow
  notepad config.json
  exit 1
}

if (-not (Test-Path '.venv')) {
  Write-Host "[처음 한 번] 파이썬 가상환경 만드는 중..." -ForegroundColor Cyan
  py -3 -m venv .venv
  & .\.venv\Scripts\python.exe -m pip install --upgrade pip
  & .\.venv\Scripts\python.exe -m pip install -r requirements.txt
}

& .\.venv\Scripts\python.exe worker.py
