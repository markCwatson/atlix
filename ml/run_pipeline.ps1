# Supervisor: runs the whole Atlix ML pipeline detached, restarts it after crashes. Safe to start more than once
# (a named mutex lets only one copy run). Every phase resumes from its checkpoints.
$m = New-Object System.Threading.Mutex($false, 'Global\atlix-pipeline')
if (-not $m.WaitOne(0)) { exit 0 }
$env:HF_HOME = 'D:\atlix-ml\hf-cache'; $env:PYTHONUNBUFFERED = '1'; Remove-Item Env:ATLIX_TINY -ErrorAction SilentlyContinue; Remove-Item Env:ATLIX_ROOT -ErrorAction SilentlyContinue
Set-Location D:\atlix-ml\scripts
for ($try = 1; $try -le 8; $try++) {
  "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') supervisor: start attempt $try" | Add-Content D:\atlix-ml\logs\pipeline.log
  cmd.exe /c "D:\atlix-ml\.venv\Scripts\python.exe -u D:\atlix-ml\scripts\pipeline.py >> D:\atlix-ml\logs\pipeline.log 2>&1"
  if ($LASTEXITCODE -eq 0) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') supervisor: finished OK" | Add-Content D:\atlix-ml\logs\pipeline.log; break }
  "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') supervisor: exit code $LASTEXITCODE, retry in 5 min" | Add-Content D:\atlix-ml\logs\pipeline.log
  Start-Sleep 300
}
$m.ReleaseMutex()
