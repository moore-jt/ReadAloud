<#
.SYNOPSIS
    Keeps the sideloaded ReadAloud build alive on a free Apple ID.

.DESCRIPTION
    A free Apple ID signs apps with a 7-day provisioning profile. Sideloadly's
    daemon refreshes the app automatically, but only while it is running and only
    while the iPhone is reachable over USB. The daemon cannot tell you that it
    never got the chance, so this script does:

      1. Restarts sideloadlydaemon.exe if it is not running.
      2. Reads the real profile expiry from Sideloadly's account-appids.json.
      3. Notifies once per day when expiry is close enough to need action.
      4. Logs every run so a missed refresh is visible after the fact.

    Run by the "ReadAloud Refresh Watch" scheduled task (08:00 and 20:00 daily).
    Safe to run by hand at any time.

.PARAMETER Test
    Show a notification immediately, ignoring the thresholds and the
    once-per-day rule. Used to confirm notifications actually appear.

.PARAMETER Quiet
    Log only; never notify. Useful for a manual status check.

.PARAMETER AppIdsFile
    Override the account-appids.json path. Only used for testing the
    thresholds against a synthetic expiry.
#>
[CmdletBinding()]
param(
    [switch]$Test,
    [switch]$Quiet,
    [string]$AppIdsFile = (Join-Path $env:LOCALAPPDATA 'Sideloadly\account-appids.json')
)

$ErrorActionPreference = 'Stop'

$SideloadlyDir = Join-Path $env:LOCALAPPDATA 'Sideloadly'
$StateDir      = Join-Path $env:LOCALAPPDATA 'ReadAloud'
$StateFile     = Join-Path $StateDir 'refresh-watch.state'
$LogFile       = Join-Path $StateDir 'refresh-watch.log'
$DaemonExe     = Join-Path $SideloadlyDir 'sideloadlydaemon.exe'

# Hours before expiry at which each level starts nagging.
$WarnHours    = 72   # three days out: enough time to find the cable
$UrgentHours  = 24   # last day: say it plainly
$ExpiredHours = 0

New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

function Write-Log {
    param([string]$Message)
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
    Write-Output $line
}

function Show-Notice {
    param(
        [string]$Title,
        [string]$Message,
        [ValidateSet('Info', 'Warning', 'Error')]
        [string]$Level = 'Warning'
    )

    if ($Quiet) { return }

    # Preferred: a real Windows toast. Uses the registered PowerShell AUMID so
    # the notification is allowed to display without installing a module.
    try {
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]

        $xml = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent(
            [Windows.UI.Notifications.ToastTemplateType]::ToastText02)
        $texts = $xml.GetElementsByTagName('text')
        $texts.Item(0).AppendChild($xml.CreateTextNode($Title)) | Out-Null
        $texts.Item(1).AppendChild($xml.CreateTextNode($Message)) | Out-Null

        $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
        $aumid = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($aumid).Show($toast)
        Write-Log "Notified (toast, $Level): $Title - $Message"
        return
    }
    catch {
        Write-Log "Toast failed ($($_.Exception.Message)); falling back to tray balloon."
    }

    # Fallback: tray balloon. Needs a short pump so the balloon is actually seen.
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $icon = New-Object System.Windows.Forms.NotifyIcon
        $icon.Icon = [System.Drawing.SystemIcons]::Warning
        $icon.Visible = $true
        $tipIcon = if ($Level -eq 'Error') {
            [System.Windows.Forms.ToolTipIcon]::Error
        } else {
            [System.Windows.Forms.ToolTipIcon]::Warning
        }
        $icon.ShowBalloonTip(15000, $Title, $Message, $tipIcon)
        Start-Sleep -Seconds 12
        $icon.Dispose()
        Write-Log "Notified (balloon, $Level): $Title - $Message"
    }
    catch {
        Write-Log "Notification failed entirely: $($_.Exception.Message)"
    }
}

function Get-State {
    if (Test-Path $StateFile) {
        try { return Get-Content $StateFile -Raw | ConvertFrom-Json } catch { }
    }
    return [pscustomobject]@{ LastNotifiedDate = ''; LastNotifiedLevel = ''; LastExpiry = '' }
}

function Save-State {
    param($State)
    $State | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}

# --- 1. Keep the daemon alive -------------------------------------------------
$daemon = Get-Process -Name 'sideloadlydaemon' -ErrorAction SilentlyContinue

# The daemon can hang while still running. A healthy one logs about hourly, so
# restart it after 3h of silence (a needless restart after sleep is harmless).
$DaemonLog = Join-Path $SideloadlyDir 'sideloadlydaemon.log'
$staleAt   = (Get-Date).AddHours(-3)
if ($daemon -and (Test-Path $DaemonLog) -and (Test-Path $DaemonExe) -and
    (Get-Item $DaemonLog).LastWriteTime -lt $staleAt -and
    -not ($daemon | Where-Object { $_.StartTime -ge $staleAt })) {
    $daemon | Stop-Process -Force
    Write-Log 'Daemon had logged nothing for 3h; restarting it.'
    $daemon = $null
}

if (-not $daemon) {
    if (Test-Path $DaemonExe) {
        Start-Process -FilePath $DaemonExe -WindowStyle Hidden
        Write-Log 'Daemon was not running; started it.'
    }
    else {
        Write-Log "Daemon missing and not found at $DaemonExe."
    }
}

# --- 2. Read the real expiry --------------------------------------------------
if (-not (Test-Path $AppIdsFile)) {
    Write-Log "No account-appids.json at $AppIdsFile; nothing to watch yet."
    exit 0
}

$accounts = Get-Content $AppIdsFile -Raw | ConvertFrom-Json
$expiries = @()
foreach ($account in $accounts.PSObject.Properties) {
    $ttl = $account.Value.NearestTtl
    if ($ttl) {
        $expiries += [pscustomobject]@{
            Account = $account.Name
            Expiry  = [datetime]::Parse($ttl, [Globalization.CultureInfo]::InvariantCulture,
                          [Globalization.DateTimeStyles]::AdjustToUniversal -bor
                          [Globalization.DateTimeStyles]::AssumeUniversal)
        }
    }
}

if (-not $expiries) {
    Write-Log 'No NearestTtl recorded yet; install an app with Sideloadly first.'
    exit 0
}

$nearest = $expiries | Sort-Object Expiry | Select-Object -First 1
$hoursLeft = ($nearest.Expiry.ToUniversalTime() - (Get-Date).ToUniversalTime()).TotalHours
$hoursText = '{0:N1}' -f $hoursLeft

$state = Get-State

# A refresh moved the expiry forward since the last run: say so, because that is
# the only positive proof the daemon actually did its job.
if ($state.LastExpiry) {
    try {
        $previous = [datetime]::Parse($state.LastExpiry, [Globalization.CultureInfo]::InvariantCulture,
                        [Globalization.DateTimeStyles]::AdjustToUniversal -bor
                        [Globalization.DateTimeStyles]::AssumeUniversal)
        if ($nearest.Expiry -gt $previous.AddHours(1)) {
            Write-Log ("Refresh confirmed: expiry moved {0:yyyy-MM-dd HH:mm}Z -> {1:yyyy-MM-dd HH:mm}Z." -f $previous, $nearest.Expiry)
        }
    }
    catch { }
}

Write-Log ("Expiry {0:yyyy-MM-dd HH:mm}Z ({1} local) for {2}; {3}h left." -f `
    $nearest.Expiry, $nearest.Expiry.ToLocalTime(), $nearest.Account, $hoursText)

# --- 3. Decide whether to nag ------------------------------------------------
$level = 'none'
if ($hoursLeft -le $ExpiredHours) { $level = 'expired' }
elseif ($hoursLeft -le $UrgentHours) { $level = 'urgent' }
elseif ($hoursLeft -le $WarnHours) { $level = 'warn' }

$today = (Get-Date).ToString('yyyy-MM-dd')
$alreadyNotified = ($state.LastNotifiedDate -eq $today -and $state.LastNotifiedLevel -eq $level)

if ($Test) {
    Show-Notice -Title 'Lectern refresh check' -Message ("Test notification. {0}h until the signing profile expires." -f $hoursText) -Level 'Info'
}
elseif ($level -eq 'none') {
    Write-Log 'Nothing to do; expiry is more than 72h away.'
}
elseif ($alreadyNotified) {
    Write-Log "Already notified at level '$level' today; staying quiet."
}
else {
    switch ($level) {
        'expired' {
            Show-Notice -Title 'Lectern has expired' -Message 'Plug in the iPhone and reinstall from Sideloadly to sign it again.' -Level 'Error'
        }
        'urgent' {
            Show-Notice -Title 'Lectern expires today' -Message ("{0}h left. Plug in the iPhone now so Sideloadly can refresh it." -f $hoursText) -Level 'Error'
        }
        'warn' {
            Show-Notice -Title 'Lectern needs a refresh' -Message ("{0}h left. Plug in the iPhone so Sideloadly can refresh it." -f $hoursText) -Level 'Warning'
        }
    }
    $state.LastNotifiedDate = $today
    $state.LastNotifiedLevel = $level
}

$state.LastExpiry = $nearest.Expiry.ToString('o')
Save-State -State $state

exit 0
