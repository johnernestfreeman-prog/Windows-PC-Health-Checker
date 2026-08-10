<#
    .SYNOPSIS
    Windows PC Health Checker - GUI

    .DESCRIPTION
    A WPF front end for HealthChecker.psm1. Runs the same checks as Invoke-HealthCheck.ps1,
    displays them in a color-coded dashboard, and charts overall score history over time.
    Every run can optionally be logged to Reports\History.csv so the trend chart has data
    to show; report exports go to the same Reports folder as the CLI.
#>
[CmdletBinding()]
param()

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Windows.Forms.DataVisualization
Add-Type -AssemblyName WindowsFormsIntegration

$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
Import-Module (Join-Path $scriptRoot 'HealthChecker.psm1') -Force

$reportsFolder = Join-Path $scriptRoot 'Reports'
if (-not (Test-Path -Path $reportsFolder)) { New-Item -Path $reportsFolder -ItemType Directory -Force | Out-Null }
$historyPath = Join-Path $reportsFolder 'History.csv'

# -----------------------------------------------------------------------
# XAML layout
# -----------------------------------------------------------------------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Windows PC Health Checker" Height="640" Width="900"
        WindowStartupLocation="CenterScreen" Background="#F4F5F7">
    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <StackPanel Grid.Row="0" Margin="0,0,0,12">
            <TextBlock Text="Windows PC Health Checker" FontSize="24" FontWeight="Bold"/>
            <TextBlock x:Name="OverviewText" Text="Run a health check to see system details." Foreground="#555" Margin="0,4,0,0"/>
        </StackPanel>

        <!-- Toolbar -->
        <StackPanel Grid.Row="1" Orientation="Horizontal" Margin="0,0,0,12">
            <Button x:Name="BtnRun" Content="Run Health Check" Padding="12,6" Margin="0,0,8,0"/>
            <Button x:Name="BtnExportHtml" Content="Export HTML Report" Padding="12,6" Margin="0,0,8,0"/>
            <Button x:Name="BtnExportJson" Content="Export JSON Report" Padding="12,6" Margin="0,0,8,0"/>
            <Button x:Name="BtnOpenFolder" Content="Open Reports Folder" Padding="12,6" Margin="0,0,16,0"/>
            <CheckBox x:Name="ChkLogHistory" Content="Log this run to trend history" VerticalAlignment="Center" IsChecked="True"/>
        </StackPanel>

        <!-- Score banner -->
        <Border x:Name="ScoreBanner" Grid.Row="2" Background="#6b6b6b" CornerRadius="10" Padding="16,12" Margin="0,0,0,12">
            <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="ScoreText" Text="--" FontSize="34" FontWeight="Bold" Foreground="White" VerticalAlignment="Center"/>
                <StackPanel Margin="16,0,0,0" VerticalAlignment="Center">
                    <TextBlock x:Name="StatusText" Text="No data yet" FontSize="16" FontWeight="Bold" Foreground="White"/>
                    <TextBlock Text="Overall health score" Foreground="#EFEFEF"/>
                </StackPanel>
            </StackPanel>
        </Border>

        <!-- Tabs -->
        <TabControl Grid.Row="3">
            <TabItem Header="Health Check">
                <DataGrid x:Name="ResultsGrid" AutoGenerateColumns="False" IsReadOnly="True"
                          Margin="4" GridLinesVisibility="Horizontal" HeadersVisibility="Column"
                          CanUserAddRows="False" RowHeight="30">
                    <DataGrid.Columns>
                        <DataGridTextColumn Header="Category" Binding="{Binding Category}" Width="180"/>
                        <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="90">
                            <DataGridTextColumn.CellStyle>
                                <Style TargetType="DataGridCell">
                                    <Setter Property="Foreground" Value="White"/>
                                    <Setter Property="FontWeight" Value="Bold"/>
                                    <Setter Property="HorizontalAlignment" Value="Center"/>
                                    <Style.Triggers>
                                        <DataTrigger Binding="{Binding Status}" Value="Good">
                                            <Setter Property="Background" Value="#2e7d32"/>
                                        </DataTrigger>
                                        <DataTrigger Binding="{Binding Status}" Value="Warning">
                                            <Setter Property="Background" Value="#e6a700"/>
                                        </DataTrigger>
                                        <DataTrigger Binding="{Binding Status}" Value="Critical">
                                            <Setter Property="Background" Value="#c62828"/>
                                        </DataTrigger>
                                        <DataTrigger Binding="{Binding Status}" Value="N/A">
                                            <Setter Property="Background" Value="#6b6b6b"/>
                                        </DataTrigger>
                                    </Style.Triggers>
                                </Style>
                            </DataGridTextColumn.CellStyle>
                        </DataGridTextColumn>
                        <DataGridTextColumn Header="Details" Binding="{Binding Details}" Width="*"/>
                    </DataGrid.Columns>
                </DataGrid>
            </TabItem>
            <TabItem Header="Trend History">
                <Grid x:Name="ChartContainer" Margin="4"/>
            </TabItem>
        </TabControl>

        <!-- Status bar -->
        <TextBlock x:Name="StatusBarText" Grid.Row="4" Text="Ready" Foreground="#777" Margin="4,10,0,0"/>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Named element lookups
$overviewText   = $window.FindName('OverviewText')
$btnRun         = $window.FindName('BtnRun')
$btnExportHtml  = $window.FindName('BtnExportHtml')
$btnExportJson  = $window.FindName('BtnExportJson')
$btnOpenFolder  = $window.FindName('BtnOpenFolder')
$chkLogHistory  = $window.FindName('ChkLogHistory')
$scoreBanner    = $window.FindName('ScoreBanner')
$scoreText      = $window.FindName('ScoreText')
$statusText     = $window.FindName('StatusText')
$resultsGrid    = $window.FindName('ResultsGrid')
$chartContainer = $window.FindName('ChartContainer')
$statusBarText  = $window.FindName('StatusBarText')

# -----------------------------------------------------------------------
# Trend chart (System.Windows.Forms.DataVisualization hosted inside WPF)
# -----------------------------------------------------------------------
$chart = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
$chart.Dock = 'Fill'
$chartArea = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea
$chartArea.AxisX.Title = 'Run'
$chartArea.AxisY.Title = 'Overall Score'
$chartArea.AxisY.Minimum = 0
$chartArea.AxisY.Maximum = 100
$chart.ChartAreas.Add($chartArea)

$series = New-Object System.Windows.Forms.DataVisualization.Charting.Series
$series.ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Line
$series.BorderWidth = 3
$series.Color = [System.Drawing.Color]::FromArgb(191, 13, 62) # matches Transit Tracker red for a consistent portfolio look
$series.MarkerStyle = [System.Windows.Forms.DataVisualization.Charting.MarkerStyle]::Circle
$series.MarkerSize = 6
$chart.Series.Add($series)

$formsHost = New-Object System.Windows.Forms.Integration.WindowsFormsHost
$formsHost.Child = $chart
$chartContainer.Children.Add($formsHost) | Out-Null

function Update-TrendChart {
    $history = Get-HealthReportHistory -Path $historyPath
    $chart.Series[0].Points.Clear()
    $chart.ChartAreas[0].AxisX.Interval = 1

    foreach ($row in $history) {
        try {
            $dt = [datetime]$row.Timestamp
            $label = $dt.ToString('MM/dd HH:mm')
        } catch {
            $label = $row.Timestamp
        }
        # AddY (rather than AddXY) avoids PowerShell resolving to a numeric-X overload
        # and trying to parse the timestamp label as a double.
        $pointIndex = $chart.Series[0].Points.AddY([double]$row.OverallScore)
        $chart.Series[0].Points[$pointIndex].AxisLabel = $label
    }
}

# -----------------------------------------------------------------------
# Core actions
# -----------------------------------------------------------------------
$script:currentReport = $null

function Update-ResultsUI {
    param($Report)

    $script:currentReport = $Report
    $ov = $Report.Overview

    $overviewText.Text = "Computer: $($ov.ComputerName)  |  OS: $($ov.OS)  |  Uptime: $($ov.UptimeDays) days  |  Last checked: $($Report.Timestamp)"
    $scoreText.Text  = "$($Report.OverallScore)"
    $statusText.Text = $Report.OverallStatus

    $colorHex = Get-StatusColor -Status $Report.OverallStatus
    $mediaColor = [System.Windows.Media.ColorConverter]::ConvertFromString($colorHex)
    $scoreBanner.Background = New-Object System.Windows.Media.SolidColorBrush($mediaColor)

    $resultsGrid.ItemsSource = $Report.Checks
    $statusBarText.Text = "Last run: $($Report.Timestamp)"
}

function Invoke-RunCheck {
    $statusBarText.Text = 'Running checks...'
    $btnRun.IsEnabled = $false
    $window.Cursor = [System.Windows.Input.Cursors]::Wait

    try {
        $report = Get-SystemHealthReport
        Update-ResultsUI -Report $report

        if ($chkLogHistory.IsChecked) {
            Add-HealthReportHistory -Report $report -Path $historyPath | Out-Null
            Update-TrendChart
        }
    } catch {
        [System.Windows.MessageBox]::Show("Health check failed: $($_.Exception.Message)", 'Error', 'OK', 'Error') | Out-Null
    } finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
        $btnRun.IsEnabled = $true
    }
}

$btnRun.Add_Click({ Invoke-RunCheck })

$btnExportHtml.Add_Click({
    if (-not $script:currentReport) {
        [System.Windows.MessageBox]::Show('Run a health check first.', 'No Report', 'OK', 'Information') | Out-Null
        return
    }
    $stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
    $path = Join-Path $reportsFolder "HealthReport_$stamp.html"
    Export-HealthReportHtml -Report $script:currentReport -Path $path | Out-Null
    $statusBarText.Text = "HTML report saved: $path"
    Start-Process $path
})

$btnExportJson.Add_Click({
    if (-not $script:currentReport) {
        [System.Windows.MessageBox]::Show('Run a health check first.', 'No Report', 'OK', 'Information') | Out-Null
        return
    }
    $stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
    $path = Join-Path $reportsFolder "HealthReport_$stamp.json"
    Export-HealthReportJson -Report $script:currentReport -Path $path | Out-Null
    $statusBarText.Text = "JSON report saved: $path"
    [System.Windows.MessageBox]::Show("Saved to:`n$path", 'Export Complete', 'OK', 'Information') | Out-Null
})

$btnOpenFolder.Add_Click({ Start-Process $reportsFolder })

# Load any existing history immediately so the Trend tab isn't empty on first open,
# and auto-run one check on startup so the dashboard isn't blank.
Update-TrendChart

$script:autoRan = $false
$window.Add_ContentRendered({
    if (-not $script:autoRan) {
        $script:autoRan = $true
        Invoke-RunCheck
    }
})

$window.ShowDialog() | Out-Null
