# Register a per-user scheduled task that starts the v2 supervisor at logon (a reboot/crash resumes the run).
$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File D:\atlix-ml\scripts\run_pipeline_v2.ps1'
$t = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 5) -ExecutionTimeLimit (New-TimeSpan -Days 3)
Register-ScheduledTask -TaskName 'AtlixPipelineV2' -Action $a -Trigger $t -Settings $s -Description 'Atlix ML v2 run (resumes after reboot)' -Force | Out-Null
Get-ScheduledTask -TaskName 'AtlixPipelineV2' | Select TaskName,State
