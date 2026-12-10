# Start (or resume) the Atlix photo downloader detached. Safe to rerun: it skips finished files
# and refuses to start if another copy of the same categories is already running.
# Usage: start_download.ps1            -> all categories (track scat animal)
#        start_download.ps1 animal     -> only the listed categories (own pid/status files)
param([string[]]$Cats = @())
Remove-Item D:\atlix-ml\data\STOP -ErrorAction SilentlyContinue
$tag = ''; if ($Cats.Count -gt 0 -and $Cats.Count -lt 3) { $tag = '_' + ($Cats -join '_') }
$a = @('-u','D:\atlix-ml\scripts\download.py','D:\atlix-ml') + $Cats
Start-Process -FilePath D:\atlix-ml\.venv\Scripts\python.exe -ArgumentList $a -WindowStyle Hidden -RedirectStandardOutput "D:\atlix-ml\logs\download$tag.out.log" -RedirectStandardError "D:\atlix-ml\logs\download$tag.err.log" -PassThru | Select-Object Id
