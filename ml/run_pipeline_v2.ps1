# Supervisor for the Atlix ML v2 run: runs pipeline_v2.py detached, restarts it after crashes (every phase resumes from its checkpoints).
# Safe to start more than once (a named mutex lets only one copy run).
$m = New-Object System.Threading.Mutex($false, 'Global\atlix-pipeline-v2')
if (-not $m.WaitOne(0)) { exit 0 }
$env:HF_HOME = 'D:\atlix-ml\hf-cache'; $env:PYTHONUNBUFFERED = '1'; $env:PYTHONUTF8 = '1'
'ATLIX_TINY','ATLIX_V2_TINY','ATLIX_ROOT' | % { Remove-Item "Env:$_" -ErrorAction SilentlyContinue }
Set-Location D:\atlix-ml\scripts
for ($try = 1; $try -le 8; $try++) {
  "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') supervisor v2: start attempt $try" | Add-Content D:\atlix-ml\logs\pipeline_v2.log
  cmd.exe /c "D:\atlix-ml\.venv\Scripts\python.exe -u D:\atlix-ml\scripts\pipeline_v2.py >> D:\atlix-ml\logs\pipeline_v2.log 2>&1"
  if ($LASTEXITCODE -eq 0) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') supervisor v2: finished OK" | Add-Content D:\atlix-ml\logs\pipeline_v2.log; break }
  "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') supervisor v2: exit code $LASTEXITCODE, retry in 5 min" | Add-Content D:\atlix-ml\logs\pipeline_v2.log
  Start-Sleep 300
}
$m.ReleaseMutex()
