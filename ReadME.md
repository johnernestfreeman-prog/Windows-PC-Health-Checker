# Windows PC Health Checker

Live Server: https://johnernestfreeman-prog.github.io/Windows-PC-Health-Checker/

A PowerShell diagnostic tool that gives a fast, honest read on the health of a Windows machine — built for IT help desk and support work, where you need a real answer in seconds, not a wall of raw `Get-CimInstance` output.

One shared engine, two ways to use it:
- **CLI** — scriptable, exportable, and safe to run silently from Task Scheduler
- **GUI** — a color-coded dashboard for walking a non-technical user (or yourself) through what's actually wrong

## Why this exists

Most "health checker" scripts just dump system info to the console. This one makes a judgment call on every check — Good, Warning, or Critical — rolls that into a single overall score, and keeps a history so you can see whether a machine is trending better or worse over time. That's the difference between *data* and a *diagnosis*.

## Features

**Checks performed:**
- CPU load
- Memory (RAM) usage
- Free disk space per drive
- Internet connectivity
- Windows Defender status (real-time protection + signature age)
- Pending Windows updates
- Auto-start services that aren't running
- System/Application event log errors in the last 24 hours
- BitLocker protection status
- Battery health (skipped cleanly on desktops)

**Reporting:**
- Color-coded HTML report, self-contained (no external CSS/JS), easy to email or attach to a ticket
- JSON export for feeding into other tooling
- Running CSV history log of every scored run, so trends are tracked automatically
- GUI trend chart plotting overall score over time

## Architecture

```
HealthChecker/
├── HealthChecker.psm1        # Core module — every check + report/export/history functions
├── Invoke-HealthCheck.ps1    # CLI entry point
├── Health-Checker-GUI.ps1    # WPF GUI entry point
├── Reports/                  # Generated HTML/JSON reports + History.csv (created on first run)
└── Screenshots/
```

Both entry points import the same `HealthChecker.psm1` — the checks are written once, so the CLI and GUI can never drift out of sync with each other.

## Usage

### GUI
```powershell
.\Health-Checker-GUI.ps1
```
Runs an initial check automatically on launch. Click **Run Health Check** to re-check, or use the export buttons to save an HTML/JSON report. The **Trend History** tab charts every logged run.

### CLI
```powershell
# Console output only
.\Invoke-HealthCheck.ps1

# Full report + trend logging, opens the HTML report when done
.\Invoke-HealthCheck.ps1 -Format Both -LogHistory -OpenReport

# Silent run for a scheduled task — still writes the report and history
.\Invoke-HealthCheck.ps1 -Format HTML -LogHistory -Quiet
```

| Parameter | Description |
|---|---|
| `-Format` | `HTML`, `JSON`, `Both`, or `None` |
| `-OutputFolder` | Where reports/history are written (defaults to `.\Reports`) |
| `-LogHistory` | Append this run's score to `History.csv` |
| `-Quiet` | Suppress console output (for scheduled tasks) |
| `-OpenReport` | Open the generated HTML report when finished |

### Running on a schedule

For ongoing trend data, register the CLI as a scheduled task:

```powershell
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument '-NoProfile -ExecutionPolicy Bypass -File "C:\Path\To\Invoke-HealthCheck.ps1" -Format HTML -LogHistory -Quiet'
$trigger = New-ScheduledTaskTrigger -Daily -At 8am
Register-ScheduledTask -TaskName 'PC Health Check' -Action $action -Trigger $trigger
```

## Technologies

- PowerShell 5.1+ (Windows PowerShell / Windows Management Instrumentation)
- WPF (via `System.Windows.Markup.XamlReader`) for the GUI
- `System.Windows.Forms.DataVisualization` for the trend chart
- Windows Update Agent COM API for update checks — no extra modules required

## Screenshots

_See `/Screenshots`._

## License

See `LICENSE`.
