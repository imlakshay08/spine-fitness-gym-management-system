# Keeps the biometric bridge and the enrol program running on the gym laptop.
#
# Run by the "SpineBridge_Watchdog" scheduled task at power-on (before anyone
# logs in) and every 2 minutes after. All it ever does is START a program that
# is missing:
#   - it never stops or restarts a running one (stopping the bridge mid-sync
#     could leave the fingerprint device locked), and
#   - it never touches the fingerprint device itself.
# A second copy can't happen: this checks first, bridge.py refuses to run
# twice, and enroll_api.py can't take its port twice.
#
# If a program keeps dying straight after starting (device unplugged, Wi-Fi
# down), it waits longer between tries — 2, 5, 10, then 15 minutes — so the
# Entry Logs page isn't flooded. Once a program has run for 10 minutes the
# wait goes back to normal.

$ErrorActionPreference = 'Stop'
$Dir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Python = 'C:\Users\Admin\AppData\Local\Programs\Python\Python314\python.exe'
$LogDir = Join-Path $Dir 'logs'
$Log    = Join-Path $LogDir 'watchdog.log'
$StateFile = Join-Path $LogDir 'watchdog_state.json'
$Programs = @('bridge.py', 'enroll_api.py')
$WaitMinutes = @(0, 2, 5, 10, 15)

if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory $LogDir | Out-Null }

function Write-WatchLog($text) {
  if ((Test-Path $Log) -and (Get-Item $Log).Length -gt 1MB) {
    Move-Item $Log "$Log.old" -Force
  }
  Add-Content -Path $Log -Value ("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $text)
}

function Read-WatchState {
  if (Test-Path $StateFile) {
    try { return Get-Content $StateFile -Raw | ConvertFrom-Json } catch { }
  }
  return [pscustomobject]@{}
}

try {
  $now   = Get-Date
  $memory = Read-WatchState
  $procs = @(Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='pythonw.exe'")

  foreach ($program in $Programs) {
    $pattern = '(^|[\s\\/"])' + [regex]::Escape($program) + '(\s|"|$)'
    $running = @($procs | Where-Object { $_.CommandLine -match $pattern })
    $entry   = $memory.$program
    if (-not $entry) {
      $entry = [pscustomobject]@{ fails = 0; last = '2000-01-01T00:00:00' }
      $memory | Add-Member -NotePropertyName $program -NotePropertyValue $entry -Force
    }
    $last = [datetime]$entry.last

    if ($running.Count -gt 0) {
      if ($entry.fails -gt 0 -and ($now - $last).TotalMinutes -ge 10) { $entry.fails = 0 }
      continue
    }

    $wait = $WaitMinutes[[Math]::Min([int]$entry.fails, $WaitMinutes.Count - 1)]
    if (($now - $last).TotalMinutes -lt $wait) { continue }

    # Started through WMI so it keeps running after this task finishes.
    $result = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
      CommandLine      = "`"$Python`" $program"
      CurrentDirectory = $Dir
    }
    $entry.fails = [int]$entry.fails + 1
    $entry.last  = $now.ToString('s')
    if ($result.ReturnValue -eq 0) {
      Write-WatchLog "$program was not running - started it (process $($result.ProcessId), try $($entry.fails))."
    } else {
      Write-WatchLog "$program was not running - could not start it (Windows code $($result.ReturnValue))."
    }
  }

  $memory | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
} catch {
  Write-WatchLog "Watchdog problem: $($_.Exception.Message)"
}
