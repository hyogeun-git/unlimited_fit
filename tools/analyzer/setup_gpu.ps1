# NVIDIA 그래픽카드로 스켈레톤 분석하기 (한 번만 실행)
# pip 기본 torch 는 CPU 전용이라, GPU(CUDA)용 torch 로 바꿔 설치해요.
$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot
$py = '.\.venv\Scripts\python.exe'
if (-not (Test-Path $py)) { Write-Host "먼저 run_worker.ps1 을 한 번 실행해 주세요." -ForegroundColor Yellow; exit 1 }

Write-Host "그래픽카드 확인:" -ForegroundColor Cyan
nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv
if ($LASTEXITCODE -ne 0) { Write-Host "NVIDIA 그래픽카드(또는 드라이버)를 찾지 못했어요." -ForegroundColor Red; exit 1 }

& $py -m pip uninstall -y torch torchvision
$ok = $false
foreach ($cu in @('cu130', 'cu128', 'cu126')) {
  Write-Host "GPU용 torch 설치 시도: $cu" -ForegroundColor Cyan
  & $py -m pip install torch torchvision --index-url "https://download.pytorch.org/whl/$cu"
  if ($LASTEXITCODE -eq 0) { $ok = $true; break }
}
if (-not $ok) {
  Write-Host "GPU용 torch 설치에 실패했어요. CPU용으로 되돌립니다." -ForegroundColor Red
  & $py -m pip install torch torchvision
}
& $py -c "import torch; print('GPU 사용:', torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else '(CPU로 분석)')"
