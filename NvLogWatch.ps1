<#
NvLogWatch.ps1
Detects every write to the NVIDIA nvlog file so you can tell if the idle write bug is fixed.

Watched file (per the public reports on drivers 621.14 and 621.24):
  C:\ProgramData\NVIDIA Corporation\nvtopps\nct\nvlog.nvlgstg
Written by NVDisplay.Container.exe.

Run:   powershell -ExecutionPolicy Bypass -File .\NvLogWatch.ps1
Stop:  Ctrl+C (prints a verdict)
Log:   NvLogWatch_<date>.csv next to this script (one row per detected write)

Leave the PC idle while it runs. Ten minutes is plenty. On an affected driver
you will see writes every few seconds. On a fixed driver you should see
almost none.
#>
param(
    [string]$Path = 'C:\ProgramData\NVIDIA Corporation\nvtopps\nct\nvlog.nvlgstg',
    [int]$PollMs = 250,
    [int]$SummarySec = 60,
    [switch]$Quiet
)

$ErrorActionPreference = 'SilentlyContinue'
$dir  = Split-Path $Path -Parent
$leaf = Split-Path $Path -Leaf
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$logDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$csv = Join-Path $logDir "NvLogWatch_$stamp.csv"

# Driver version
$drv = $null
try { $drv = (& nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>$null | Select-Object -First 1) } catch {}
if (-not $drv) {
    $drv = (Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA' } | Select-Object -First 1).DriverVersion
}

Write-Host ''
Write-Host 'NvLogWatch' -ForegroundColor Cyan
Write-Host ('Driver : ' + $(if ($drv) { $drv } else { 'unknown' }))
Write-Host ('File   : ' + $Path)
Write-Host ('Log    : ' + $csv)
Write-Host ''

if (-not (Test-Path $dir)) {
    Write-Host "Folder not found: $dir" -ForegroundColor Red
    Write-Host 'Either the driver no longer uses this location (good sign) or the path differs.'
    Write-Host 'Pass the right file with -Path "C:\full\path\to\file".'
    return
}

# Raw filesystem events (catches writes between polls, and renames like nvlog_0.nvlog)
$shared = [hashtable]::Synchronized(@{ Raw = 0; Renames = New-Object System.Collections.ArrayList })
$fsw = New-Object System.IO.FileSystemWatcher $dir
$fsw.IncludeSubdirectories = $false
$fsw.NotifyFilter = [System.IO.NotifyFilters]'LastWrite, Size, FileName, CreationTime'
$fsw.InternalBufferSize = 65536

$null = Register-ObjectEvent $fsw Changed -MessageData $shared -Action {
    if ($Event.SourceEventArgs.Name -like 'nvlog*') { $Event.MessageData.Raw++ }
}
$null = Register-ObjectEvent $fsw Created -MessageData $shared -Action {
    if ($Event.SourceEventArgs.Name -like 'nvlog*') {
        $Event.MessageData.Raw++
        [void]$Event.MessageData.Renames.Add(('created ' + $Event.SourceEventArgs.Name))
    }
}
$null = Register-ObjectEvent $fsw Renamed -MessageData $shared -Action {
    if ($Event.SourceEventArgs.Name -like 'nvlog*' -or $Event.SourceEventArgs.OldName -like 'nvlog*') {
        $Event.MessageData.Raw++
        [void]$Event.MessageData.Renames.Add(('renamed ' + $Event.SourceEventArgs.OldName + ' to ' + $Event.SourceEventArgs.Name))
    }
}
$fsw.EnableRaisingEvents = $true

'Time,Event,SizeBytes,DeltaBytes,RawFsEvents' | Set-Content $csv

function Snap {
    $f = Get-Item -LiteralPath $Path -Force
    if ($f) { [pscustomobject]@{ Ticks = $f.LastWriteTimeUtc.Ticks; Size = $f.Length } }
    else    { $null }
}

$start     = Get-Date
$prev      = Snap
$totalWrites = 0
$totalBytes  = 0L
$winWrites = 0
$winBytes  = 0L
$lastSummary = Get-Date
$lastRaw = 0

if ($prev) { Write-Host ('Watching. Current size {0:N0} bytes. Leave the PC idle and wait.' -f $prev.Size) }
else       { Write-Host 'File does not exist right now. Watching for it to appear.' }
Write-Host 'Press Ctrl+C to stop and get the verdict.'
Write-Host ''

function Log-Row($evt, $size, $delta, $raw) {
    ('{0},{1},{2},{3},{4}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff'), $evt, $size, $delta, $raw) | Add-Content $csv
}

try {
    while ($true) {
        Start-Sleep -Milliseconds $PollMs
        $now = Snap
        $raw = $shared.Raw
        $rawDelta = $raw - $lastRaw
        $lastRaw = $raw

        # Report renames and creates
        while ($shared.Renames.Count -gt 0) {
            $msg = $shared.Renames[0]; $shared.Renames.RemoveAt(0)
            Write-Host ('{0}  {1}' -f (Get-Date).ToString('HH:mm:ss'), $msg) -ForegroundColor Yellow
            Log-Row $msg $(if ($now) { $now.Size } else { 0 }) 0 $rawDelta
            $totalWrites++; $winWrites++
        }

        $changed = $false
        if ($now -and -not $prev) { $changed = $true }
        elseif ($now -and $prev -and ($now.Ticks -ne $prev.Ticks -or $now.Size -ne $prev.Size)) { $changed = $true }
        elseif ($now -and $rawDelta -gt 0) { $changed = $true }

        if ($changed) {
            $delta = if ($prev) { $now.Size - $prev.Size } else { $now.Size }
            $totalWrites++; $winWrites++
            if ($delta -gt 0) { $totalBytes += $delta; $winBytes += $delta }
            if (-not $Quiet) {
                Write-Host ('{0}  WRITE  size {1,12:N0}  delta {2,10:N0}  fs events {3}' -f (Get-Date).ToString('HH:mm:ss'), $now.Size, $delta, $rawDelta) -ForegroundColor Red
            }
            Log-Row 'write' $now.Size $delta $rawDelta
        }
        if ($now) { $prev = $now }

        if (((Get-Date) - $lastSummary).TotalSeconds -ge $SummarySec) {
            $color = if ($winWrites -eq 0) { 'Green' } else { 'Yellow' }
            Write-Host ('{0}  Last {1}s: {2} writes detected' -f (Get-Date).ToString('HH:mm:ss'), $SummarySec, $winWrites) -ForegroundColor $color
            $winWrites = 0; $winBytes = 0L
            $lastSummary = Get-Date
        }
    }
}
finally {
    $fsw.EnableRaisingEvents = $false
    Get-EventSubscriber | Unregister-Event -Force
    $fsw.Dispose()
    $mins = [math]::Max(((Get-Date) - $start).TotalMinutes, 0.01)
    Write-Host ''
    Write-Host '--- Result ---' -ForegroundColor Cyan
    Write-Host ('Driver        : ' + $(if ($drv) { $drv } else { 'unknown' }))
    Write-Host ('Watched       : {0:N1} minutes' -f $mins)
    Write-Host ('Writes seen   : {0}  ({1:N1} per minute)' -f $totalWrites, ($totalWrites / $mins))
    if ($totalWrites -eq 0) {
        Write-Host 'Verdict: no writes detected. Looks fixed, assuming the PC was idle.' -ForegroundColor Green
    } elseif (($totalWrites / $mins) -lt 1) {
        Write-Host 'Verdict: occasional writes only. Probably fine (normal logging).' -ForegroundColor Green
    } else {
        Write-Host 'Verdict: frequent writes. The bug looks like it is still present.' -ForegroundColor Red
    }
    Write-Host ('CSV saved: ' + $csv)
}
