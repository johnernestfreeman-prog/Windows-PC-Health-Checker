<#
    .SYNOPSIS
    Runs a full Windows PC health check from the command line.

    .DESCRIPTION
    Runs every check in HealthChecker.psm1, prints a color-coded summary to the console,
    and optionally exports an HTML and/or JSON report and logs the result to a running
    CSV history file for trend tracking.

    .PARAMETER Format
    Which report file(s) to generate: HTML, JSON, Both, or None (console output only).

    .PARAMETER OutputFolder
    Folder to write reports and the history log into. Created if it doesn't exist.

    .PARAMETER LogHistory
    If set, appends this run's overall score/status to History.csv in OutputFolder.

    .PARAMETER Quiet
    Suppresses console output (useful when run from Task Scheduler). Reports/history still write.

    .PARAMETER OpenReport
    If set and an HTML report was generated, opens it in the default browser when done.

    .EXAMPLE
    .\Invoke-HealthCheck.ps1
    Runs the check and prints results to the console only.

    .EXAMPLE
    .\Invoke-HealthCheck.ps1 -Format Both -LogHistory -OpenReport
    Runs the check, writes HTML + JSON reports, logs to history, and opens the HTML report.

    .EXAMPLE
    .\Invoke-HealthCheck.ps1 -Format HTML -LogHistory -Quiet
    Good for a scheduled task: silent run, still writes report + history.
#>
[CmdletBinding()]
param(
    [ValidateSet('HTML', 'JSON', 'Both', 'None')]
    [string]$Format = 'HTML',

    [string]$OutputFolder = (Join-Path $PSScriptRoot 'Reports'),

    [switch]$LogHistory,

    [switch]$Quiet,

    [switch]$OpenReport
)

Import-Module (Join-Path $PSScriptRoot 'HealthChecker.psm1') -Force

if (-not (Test-Path -Path $OutputFolder)) {
    New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
}

$report = Get-SystemHealthReport

# ---- Console output ----
if (-not $Quiet) {
    $consoleColor = switch ($report.OverallStatus) {
        'Good'     { 'Green' }
        'Warning'  { 'Yellow' }
        'Critical' { 'Red' }
        default    { 'Gray' }
    }

    Write-Host ""
    Write-Host "=== Windows PC Health Check: $($report.ComputerName) ===" -ForegroundColor Cyan
    Write-Host ("Overall Score: {0}/100  ({1})" -f $report.OverallScore, $report.OverallStatus) -ForegroundColor $consoleColor
    Write-Host ""

    foreach ($check in $report.Checks) {
        $color = switch ($check.Status) {
            'Good'     { 'Green' }
            'Warning'  { 'Yellow' }
            'Critical' { 'Red' }
            'N/A'      { 'DarkGray' }
            default    { 'White' }
        }
        Write-Host ("[{0,-8}] {1,-24} {2}" -f $check.Status, $check.Category, $check.Details) -ForegroundColor $color
    }
    Write-Host ""
}

# ---- Report export ----
$htmlPath = $null
$jsonPath = $null
$stamp    = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'

if ($Format -in @('HTML', 'Both')) {
    $htmlPath = Join-Path $OutputFolder "HealthReport_$stamp.html"
    Export-HealthReportHtml -Report $report -Path $htmlPath | Out-Null
    if (-not $Quiet) { Write-Host "HTML report saved to: $htmlPath" -ForegroundColor Cyan }
}

if ($Format -in @('JSON', 'Both')) {
    $jsonPath = Join-Path $OutputFolder "HealthReport_$stamp.json"
    Export-HealthReportJson -Report $report -Path $jsonPath | Out-Null
    if (-not $Quiet) { Write-Host "JSON report saved to: $jsonPath" -ForegroundColor Cyan }
}

# ---- History logging ----
if ($LogHistory) {
    $historyPath = Join-Path $OutputFolder 'History.csv'
    Add-HealthReportHistory -Report $report -Path $historyPath | Out-Null
    if (-not $Quiet) { Write-Host "Logged to history: $historyPath" -ForegroundColor Cyan }
}

# ---- Open report ----
if ($OpenReport -and $htmlPath) {
    Start-Process $htmlPath
}

return $report
