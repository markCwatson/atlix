# Register a per-user scheduled task that starts the supervisor at logon (so a reboot/crash resumes the pipeline).
$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File D:\atlix-ml\scripts\run_pipeline.ps1'
$t = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 5) -ExecutionTimeLimit (New-TimeSpan -Days 3)
Register-ScheduledTask -TaskName 'AtlixPipeline' -Action $a -Trigger $t -Settings $s -Description 'Atlix ML pipeline (resumes after reboot)' -Force | Out-Null
Get-ScheduledTask -TaskName 'AtlixPipeline' | Select TaskName,State
