<#
    HealthChecker.psm1
    Core diagnostic engine for the Windows PC Health Checker.
    All checks return a consistent PSCustomObject shape:
        Category, Status ('Good' | 'Warning' | 'Critical' | 'N/A'), Details, Score (0-100)
    This module is consumed by both Invoke-HealthCheck.ps1 (CLI) and Health-Checker-GUI.ps1 (GUI),
    so the checks only need to be written once.
#>

function Get-ComputerOverview {
    <#
        .SYNOPSIS
        Returns high-level identity/uptime info about the machine. Not scored - informational only.
    #>
    [CmdletBinding()]
    param()

    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem

    [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
        Manufacturer = $cs.Manufacturer
        Model        = $cs.Model
        OS           = $os.Caption
        OSVersion    = $os.Version
        Architecture = $os.OSArchitecture
        LastBootTime = $os.LastBootUpTime
        UptimeDays   = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1)
    }
}

function Test-CPUHealth {
    <#
        .SYNOPSIS
        Checks current CPU load across all logical processors.
    #>
    [CmdletBinding()]
    param()

    $cpu  = Get-CimInstance -ClassName Win32_Processor | Select-Object -First 1
    $load = (Get-CimInstance -ClassName Win32_Processor |
        Measure-Object -Property LoadPercentage -Average).Average

    if     ($load -ge 90) { $status = 'Critical'; $score = 20 }
    elseif ($load -ge 75) { $status = 'Warning';  $score = 60 }
    else                  { $status = 'Good';     $score = 100 }

    [PSCustomObject]@{
        Category = 'CPU'
        Status   = $status
        Details  = "$($cpu.Name.Trim()) - current load: $load%"
        Score    = $score
    }
}

function Test-MemoryHealth {
    <#
        .SYNOPSIS
        Checks physical RAM usage.
    #>
    [CmdletBinding()]
    param()

    $os      = Get-CimInstance -ClassName Win32_OperatingSystem
    $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
    $freeGB  = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    $usedPct = if ($totalGB -gt 0) { [math]::Round((($totalGB - $freeGB) / $totalGB) * 100, 1) } else { 0 }

    if     ($usedPct -ge 90) { $status = 'Critical'; $score = 20 }
    elseif ($usedPct -ge 75) { $status = 'Warning';  $score = 60 }
    else                     { $status = 'Good';     $score = 100 }

    [PSCustomObject]@{
        Category = 'Memory'
        Status   = $status
        Details  = "$freeGB GB free of $totalGB GB ($usedPct% used)"
        Score    = $score
    }
}

function Test-DiskHealth {
    <#
        .SYNOPSIS
        Checks free space on every fixed (local) disk. Returns one result per drive.
    #>
    [CmdletBinding()]
    param()

    $disks = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType=3"

    foreach ($disk in $disks) {
        $totalGB = [math]::Round($disk.Size / 1GB, 1)
        $freeGB  = [math]::Round($disk.FreeSpace / 1GB, 1)
        $freePct = if ($totalGB -gt 0) { [math]::Round(($freeGB / $totalGB) * 100, 1) } else { 0 }

        if     ($freePct -le 10) { $status = 'Critical'; $score = 20 }
        elseif ($freePct -le 20) { $status = 'Warning';  $score = 60 }
        else                     { $status = 'Good';     $score = 100 }

        [PSCustomObject]@{
            Category = "Disk ($($disk.DeviceID))"
            Status   = $status
            Details  = "$freeGB GB free of $totalGB GB ($freePct% free)"
            Score    = $score
        }
    }
}

function Test-InternetConnectivity {
    <#
        .SYNOPSIS
        Confirms the machine can reach the public internet.
    #>
    [CmdletBinding()]
    param()

    $targets  = @('8.8.8.8', '1.1.1.1')
    $reachable = $false

    foreach ($target in $targets) {
        if (Test-Connection -ComputerName $target -Count 1 -Quiet -ErrorAction SilentlyContinue) {
            $reachable = $true
            break
        }
    }

    if ($reachable) {
        [PSCustomObject]@{ Category = 'Internet Connectivity'; Status = 'Good'; Details = 'Internet reachable'; Score = 100 }
    } else {
        [PSCustomObject]@{ Category = 'Internet Connectivity'; Status = 'Critical'; Details = 'No internet connectivity detected'; Score = 0 }
    }
}

function Test-DefenderStatus {
    <#
        .SYNOPSIS
        Checks Windows Defender real-time protection and signature freshness.
    #>
    [CmdletBinding()]
    param()

    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $issues = @()

        if (-not $mp.RealTimeProtectionEnabled) { $issues += 'Real-time protection disabled' }

        $defAgeDays = [math]::Round(((Get-Date) - $mp.AntivirusSignatureLastUpdated).TotalDays, 1)
        if ($defAgeDays -gt 7) { $issues += "Definitions $defAgeDays days old" }

        if ($issues.Count -eq 0) {
            $status = 'Good'; $score = 100
            $details = 'Real-time protection on, definitions current'
        } elseif ($issues.Count -eq 1) {
            $status = 'Warning'; $score = 60
            $details = $issues -join '; '
        } else {
            $status = 'Critical'; $score = 20
            $details = $issues -join '; '
        }
    } catch {
        $status = 'Warning'; $score = 60
        $details = 'Windows Defender status unavailable (may be managed by a third-party antivirus)'
    }

    [PSCustomObject]@{ Category = 'Windows Defender'; Status = $status; Details = $details; Score = $score }
}

function Test-PendingUpdates {
    <#
        .SYNOPSIS
        Queries the Windows Update Agent for pending, non-hidden updates.
        Uses the built-in COM API, so no extra modules are required.
    #>
    [CmdletBinding()]
    param()

    try {
        $session  = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $result   = $searcher.Search("IsInstalled=0 and IsHidden=0")
        $count    = $result.Updates.Count

        if     ($count -eq 0) { $status = 'Good';     $score = 100 }
        elseif ($count -le 5) { $status = 'Warning';  $score = 60 }
        else                  { $status = 'Critical'; $score = 20 }

        $details = if ($count -eq 0) { 'System is up to date' } else { "$count update(s) pending" }
    } catch {
        $status = 'Warning'; $score = 60
        $details = 'Unable to check for updates (Windows Update service may be unavailable)'
    }

    [PSCustomObject]@{ Category = 'Windows Updates'; Status = $status; Details = $details; Score = $score }
}

function Test-FailedServices {
    <#
        .SYNOPSIS
        Flags services that are configured to start automatically but are not running.
    #>
    [CmdletBinding()]
    param()

    $stopped = Get-CimInstance -ClassName Win32_Service -Filter "StartMode='Auto' AND State!='Running'"
    $count   = ($stopped | Measure-Object).Count

    if     ($count -eq 0) { $status = 'Good';     $score = 100 }
    elseif ($count -le 2) { $status = 'Warning';  $score = 60 }
    else                  { $status = 'Critical'; $score = 20 }

    $details = if ($count -eq 0) {
        'All automatic-start services are running'
    } else {
        $names = ($stopped | Select-Object -ExpandProperty Name -First 5) -join ', '
        "$count auto-start service(s) not running: $names"
    }

    [PSCustomObject]@{ Category = 'Services'; Status = $status; Details = $details; Score = $score }
}

function Test-RecentEventErrors {
    <#
        .SYNOPSIS
        Counts Error/Critical events logged to System or Application in the last 24 hours.
    #>
    [CmdletBinding()]
    param()

    $since = (Get-Date).AddHours(-24)

    try {
        $events = Get-WinEvent -FilterHashtable @{
            LogName   = 'System', 'Application'
            Level     = 1, 2
            StartTime = $since
        } -ErrorAction SilentlyContinue
        $count = ($events | Measure-Object).Count
    } catch {
        $count = 0
    }

    if     ($count -eq 0)  { $status = 'Good';     $score = 100 }
    elseif ($count -le 10) { $status = 'Warning';  $score = 60 }
    else                   { $status = 'Critical'; $score = 20 }

    [PSCustomObject]@{
        Category = 'Event Log (24h)'
        Status   = $status
        Details  = "$count error/critical event(s) in the last 24 hours"
        Score    = $score
    }
}

function Test-BitLockerStatus {
    <#
        .SYNOPSIS
        Checks BitLocker protection status on the system drive.
    #>
    [CmdletBinding()]
    param()

    try {
        $vol = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
        if ($vol.ProtectionStatus -eq 'On') {
            $status = 'Good'; $score = 100
        } else {
            $status = 'Warning'; $score = 60
        }
        $details = "System drive protection: $($vol.ProtectionStatus)"
    } catch {
        $status = 'Warning'; $score = 60
        $details = 'BitLocker status unavailable (requires admin rights or an unsupported edition)'
    }

    [PSCustomObject]@{ Category = 'BitLocker'; Status = $status; Details = $details; Score = $score }
}

function Test-BatteryHealth {
    <#
        .SYNOPSIS
        Checks battery charge level. Reports N/A on desktops with no battery.
    #>
    [CmdletBinding()]
    param()

    $battery = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue

    if (-not $battery) {
        return [PSCustomObject]@{
            Category = 'Battery'
            Status   = 'N/A'
            Details  = 'No battery detected (desktop system)'
            Score    = 100
        }
    }

    $charge = $battery.EstimatedChargeRemaining

    if     ($charge -le 15) { $status = 'Critical'; $score = 20 }
    elseif ($charge -le 30) { $status = 'Warning';  $score = 60 }
    else                    { $status = 'Good';     $score = 100 }

    [PSCustomObject]@{
        Category = 'Battery'
        Status   = $status
        Details  = "Charge remaining: $charge%"
        Score    = $score
    }
}

function Get-SystemHealthReport {
    <#
        .SYNOPSIS
        Runs every check and returns a single report object combining an overview,
        the individual check results, and an overall weighted health score.
    #>
    [CmdletBinding()]
    param()

    $overview = Get-ComputerOverview

    $checks = @(
        Test-CPUHealth
        Test-MemoryHealth
        Test-DiskHealth
        Test-InternetConnectivity
        Test-DefenderStatus
        Test-PendingUpdates
        Test-FailedServices
        Test-RecentEventErrors
        Test-BitLockerStatus
        Test-BatteryHealth
    )

    # N/A checks (e.g. no battery present) shouldn't drag the score down or up artificially.
    $scored = $checks | Where-Object { $_.Status -ne 'N/A' }
    $overallScore = if ($scored) {
        [math]::Round(($scored | Measure-Object -Property Score -Average).Average, 0)
    } else { 100 }

    if     ($overallScore -ge 85) { $overallStatus = 'Good' }
    elseif ($overallScore -ge 60) { $overallStatus = 'Warning' }
    else                          { $overallStatus = 'Critical' }

    [PSCustomObject]@{
        Timestamp     = Get-Date
        ComputerName  = $overview.ComputerName
        OverallScore  = $overallScore
        OverallStatus = $overallStatus
        Overview      = $overview
        Checks        = $checks
    }
}

function Get-StatusColor {
    <#
        .SYNOPSIS
        Maps a Status string to a hex color, shared by the HTML report and the GUI.
    #>
    param([Parameter(Mandatory)][string]$Status)

    switch ($Status) {
        'Good'     { '#2e7d32' } # green
        'Warning'  { '#e6a700' } # amber
        'Critical' { '#c62828' } # red
        'N/A'      { '#6b6b6b' } # gray
        default    { '#6b6b6b' }
    }
}

function Export-HealthReportJson {
    <#
        .SYNOPSIS
        Writes a health report to a JSON file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Report,
        [Parameter(Mandatory)][string]$Path
    )

    $Report | ConvertTo-Json -Depth 6 | Out-File -FilePath $Path -Encoding utf8
    return $Path
}

function Export-HealthReportHtml {
    <#
        .SYNOPSIS
        Writes a health report to a self-contained, color-coded HTML file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Report,
        [Parameter(Mandatory)][string]$Path
    )

    $rows = foreach ($check in $Report.Checks) {
        $color = Get-StatusColor -Status $check.Status
        @"
        <tr>
            <td>$($check.Category)</td>
            <td><span class="badge" style="background:$color">$($check.Status)</span></td>
            <td>$($check.Details)</td>
        </tr>
"@
    }

    $overallColor = Get-StatusColor -Status $Report.OverallStatus
    $ov = $Report.Overview

    $html = @"
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>PC Health Report - $($Report.ComputerName)</title>
<style>
    body { font-family: 'Segoe UI', Arial, sans-serif; background:#f4f5f7; margin:0; padding:2rem; color:#1a1a1a; }
    .container { max-width: 900px; margin: 0 auto; background:#fff; border-radius:12px; padding:2rem; box-shadow:0 2px 8px rgba(0,0,0,0.08); }
    h1 { margin-top:0; }
    .score-banner { display:flex; align-items:center; gap:1rem; padding:1rem 1.5rem; border-radius:10px; color:#fff; margin-bottom:1.5rem; background:$overallColor; }
    .score-banner .score { font-size:2.5rem; font-weight:700; }
    .overview { display:grid; grid-template-columns: repeat(2, 1fr); gap:0.5rem 2rem; margin-bottom:2rem; font-size:0.95rem; }
    .overview div span { color:#666; }
    table { border-collapse: collapse; width:100%; }
    th { text-align:left; padding:10px 8px; border-bottom:2px solid #333; font-size:0.85rem; text-transform:uppercase; letter-spacing:0.05em; color:#555; }
    td { padding:10px 8px; border-bottom:1px solid #eee; font-size:0.95rem; vertical-align:top; }
    .badge { display:inline-block; padding:3px 12px; border-radius:12px; color:#fff; font-weight:600; font-size:0.8rem; }
    footer { margin-top:2rem; font-size:0.8rem; color:#888; }
</style>
</head>
<body>
<div class="container">
    <h1>PC Health Report</h1>
    <div class="score-banner">
        <div class="score">$($Report.OverallScore)</div>
        <div>
            <div style="font-weight:600; font-size:1.1rem;">$($Report.OverallStatus)</div>
            <div>Overall health score for $($Report.ComputerName)</div>
        </div>
    </div>
    <div class="overview">
        <div><span>Computer:</span> $($ov.ComputerName)</div>
        <div><span>Model:</span> $($ov.Manufacturer) $($ov.Model)</div>
        <div><span>OS:</span> $($ov.OS) ($($ov.Architecture))</div>
        <div><span>OS Version:</span> $($ov.OSVersion)</div>
        <div><span>Last Boot:</span> $($ov.LastBootTime)</div>
        <div><span>Uptime:</span> $($ov.UptimeDays) days</div>
    </div>
    <table>
        <thead>
            <tr><th>Category</th><th>Status</th><th>Details</th></tr>
        </thead>
        <tbody>
            $($rows -join "`n")
        </tbody>
    </table>
    <footer>Generated $($Report.Timestamp)</footer>
</div>
</body>
</html>
"@

    $html | Out-File -FilePath $Path -Encoding utf8
    return $Path
}

function Add-HealthReportHistory {
    <#
        .SYNOPSIS
        Appends a summary row (timestamp, overall score, status) to a CSV history log,
        so trends can be charted over time.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Report,
        [Parameter(Mandatory)][string]$Path
    )

    $row = [PSCustomObject]@{
        Timestamp     = $Report.Timestamp
        ComputerName  = $Report.ComputerName
        OverallScore  = $Report.OverallScore
        OverallStatus = $Report.OverallStatus
    }

    $exists = Test-Path -Path $Path
    $row | Export-Csv -Path $Path -Append:$exists -NoTypeInformation -Encoding utf8
    return $Path
}

function Get-HealthReportHistory {
    <#
        .SYNOPSIS
        Reads the CSV history log back in for charting/trend display.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -Path $Path)) { return @() }
    Import-Csv -Path $Path
}

Export-ModuleMember -Function `
    Get-ComputerOverview, `
    Test-CPUHealth, `
    Test-MemoryHealth, `
    Test-DiskHealth, `
    Test-InternetConnectivity, `
    Test-DefenderStatus, `
    Test-PendingUpdates, `
    Test-FailedServices, `
    Test-RecentEventErrors, `
    Test-BitLockerStatus, `
    Test-BatteryHealth, `
    Get-SystemHealthReport, `
    Get-StatusColor, `
    Export-HealthReportJson, `
    Export-HealthReportHtml, `
    Add-HealthReportHistory, `
    Get-HealthReportHistory
