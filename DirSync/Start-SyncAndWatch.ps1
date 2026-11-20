<#
.SYNOPSIS
    Startet einen Entra Connect Sync-Zyklus und zeigt die Runs live an (wie "Operations" im Synchronization Service Manager).
.EXAMPLE
    .\Start-SyncAndWatch.ps1
    .\Start-SyncAndWatch.ps1 -PolicyType Initial
#>
param(
    [ValidateSet('Delta', 'Initial')]
    [string]$PolicyType = 'Delta',
    [int]$PollSeconds = 5,
    [int]$StartTimeoutSeconds = 120,
    [int]$TotalTimeoutMinutes = 60
)

# --- Selbst-Elevation ---
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', "`"$PSCommandPath`"",
                 '-PolicyType', $PolicyType, '-PollSeconds', $PollSeconds,
                 '-StartTimeoutSeconds', $StartTimeoutSeconds, '-TotalTimeoutMinutes', $TotalTimeoutMinutes)
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList
    return
}

$ErrorActionPreference = 'Stop'
# Fortschrittsanzeigen der ADSync-Cmdlets aus: Sie zeichnen in Windows PowerShell 5.1 in die
# Konsole und können die Cursorposition verschieben (Verdacht für fehlende Zeilenumbrüche).
$ProgressPreference = 'SilentlyContinue'
Import-Module ADSync

# Steht der Cursor nicht am Zeilenanfang, erst einen Umbruch schreiben. Hält die Ausgabe
# zeilenweise, egal was zwischen zwei Abfragen in die Konsole geschrieben hat.
function Write-Zeile([string]$Text, [string]$Farbe) {
    try { if ($Host.UI.RawUI.CursorPosition.X -ne 0) { Write-Host '' } } catch { }
    Write-Host $Text -ForegroundColor $Farbe
}

# --- Vorab prüfen ---
$sched = Get-ADSyncScheduler
if ($sched.SyncCycleInProgress) {
    Write-Warning "Es läuft bereits ein Sync-Zyklus. Ich beobachte nur und starte keinen neuen."
    $startNew = $false
} else {
    $startNew = $true
}
if ($sched.StagingModeEnabled) {
    Write-Warning "Staging-Modus ist aktiv: Import und Synchronisation laufen, exportiert wird nichts."
}

# Abgeschlossene Runs merken, damit nur neue angezeigt werden. Laufende bleiben sichtbar:
# Beobachtet das Skript einen schon laufenden Zyklus, gehört der aktuelle Run dazu.
$knownIds = @{}
Get-ADSyncRunProfileResult -NumberRequested 100 |
    Where-Object { $_.Result -ne 'in-progress' } |
    ForEach-Object { $knownIds[$_.RunHistoryId] = $true }

if ($startNew) {
    Write-Host "Starte Sync-Zyklus ($PolicyType) ..." -ForegroundColor Cyan
    $r = Start-ADSyncSyncCycle -PolicyType $PolicyType
    Write-Host "Ergebnis Start-ADSyncSyncCycle: $($r.Result)"
}

# --- Beobachten ---
$started   = Get-Date
$seenRuns  = @{}   # RunHistoryId -> letzter Status
$anyRun    = $false

while ($true) {
    Start-Sleep -Seconds $PollSeconds

    $runs = Get-ADSyncRunProfileResult -NumberRequested 50 |
            Where-Object { -not $knownIds.ContainsKey($_.RunHistoryId) } |
            Sort-Object StartDate

    foreach ($run in $runs) {
        $id     = $run.RunHistoryId
        $status = $run.Result
        if ($seenRuns[$id] -ne $status) {
            $anyRun = $true
            $seenRuns[$id] = $status
            $dauer = if ($run.EndDate -and $status -ne 'in-progress') {
                         $d = $run.EndDate - $run.StartDate
                         '{0:00}:{1:00}' -f [math]::Floor($d.TotalMinutes), $d.Seconds
                     } else { '--:--' }

            $color = switch -Wildcard ($status) {
                'success'      { 'Green' }
                'in-progress'  { 'Yellow' }
                'completed-*'  { 'DarkYellow' }   # z.B. completed-warnings, completed-export-errors
                default        { 'Red' }
            }
            $line = "{0,-8} {1,-45} {2,-22} {3,-20} Start: {4:HH:mm:ss}  Dauer: {5}" -f
                (Get-Date -Format 'HH:mm:ss'), $run.ConnectorName, $run.RunProfileName, $status,
                $run.StartDate.ToLocalTime(), $dauer
            Write-Zeile $line.TrimEnd() $color
        }
    }

    $inProgress = (Get-ADSyncScheduler).SyncCycleInProgress
    $open       = @($seenRuns.Values | Where-Object { $_ -eq 'in-progress' }).Count

    if ($anyRun -and -not $inProgress -and $open -eq 0) {
        Write-Host "`nSync-Zyklus abgeschlossen." -ForegroundColor Cyan
        break
    }
    if (-not $anyRun -and ((Get-Date) - $started).TotalSeconds -gt $StartTimeoutSeconds) {
        Write-Warning "Nach $StartTimeoutSeconds Sekunden ist kein Run gestartet. Bitte Dienst 'ADSync' und Scheduler prüfen (Get-ADSyncScheduler)."
        break
    }
    if (((Get-Date) - $started).TotalMinutes -gt $TotalTimeoutMinutes) {
        Write-Warning "Timeout nach $TotalTimeoutMinutes Minuten. Der Sync läuft eventuell noch."
        break
    }
}

# --- Zusammenfassung ---
$summary = Get-ADSyncRunProfileResult -NumberRequested 50 |
    Where-Object { $seenRuns.ContainsKey($_.RunHistoryId) } |
    Sort-Object StartDate |
    Select-Object ConnectorName, RunProfileName, Result,
        @{n='Start'; e={$_.StartDate.ToLocalTime().ToString('HH:mm:ss')}},
        @{n='Ende';  e={ if ($_.EndDate) { $_.EndDate.ToLocalTime().ToString('HH:mm:ss') } }}

$summary | Format-Table -AutoSize

$errors = @($summary | Where-Object { $_.Result -notin 'success', 'in-progress' })
if ($errors.Count) {
    Write-Warning "$($errors.Count) Run(s) nicht mit 'success' beendet. Details im Synchronization Service Manager > Operations."
}
