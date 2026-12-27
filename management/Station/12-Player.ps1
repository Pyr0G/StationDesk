#Requires -Version 5.1
# On-demand only. Task Scheduler runs this file on the standard player's desktop.
# Exit codes are consumed by 12-Actions.ps1. Never print game identities or login data.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Launch','Join','Pause')][string]$Action,
    [string]$ServerEndpoint=''
)
$ErrorActionPreference='Stop'
try {
    $who=[Security.Principal.WindowsIdentity]::GetCurrent()
    $proc=[Diagnostics.Process]::GetCurrentProcess()
    if($who.Name -ne ([Environment]::MachineName+'\User') -or
       $who.Groups.Value -contains 'S-1-5-32-544' -or
       !$proc.SessionId -or ![Environment]::UserInteractive) { exit 21 }
    Add-Type -Namespace EventStation -Name PlayerConsole -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern uint WTSGetActiveConsoleSessionId();
'@
    if ($proc.SessionId -ne [EventStation.PlayerConsole]::WTSGetActiveConsoleSessionId()) { exit 21 }

    if($Action -eq 'Pause') {
        # Informational break only. The player can close this window at any time.
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        [Windows.Forms.Application]::EnableVisualStyles()
        $window=New-Object Windows.Forms.Form
        $window.Text='Przerwa'
        $window.WindowState='Maximized'
        $window.FormBorderStyle='None'
        $window.TopMost=$true
        $window.BackColor=[Drawing.Color]::FromArgb(19,31,44)
        $window.KeyPreview=$true
        $window.Add_KeyDown({param($sender,$eventArgs) if($eventArgs.KeyCode -eq 'Escape'){$sender.Close()}})
        $panel=New-Object Windows.Forms.TableLayoutPanel
        $panel.Dock='Fill'
        $panel.RowCount=3
        $panel.ColumnCount=1
        foreach($height in 48,10,42) {
            $null=$panel.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',$height))
        }
        $window.Controls.Add($panel)
        $heading=New-Object Windows.Forms.Label
        $heading.Text='Przerwa'
        $heading.Font=[Drawing.Font]::new('Segoe UI',36,[Drawing.FontStyle]::Bold)
        $heading.TextAlign='BottomCenter'
        $heading.Dock='Fill'
        $heading.ForeColor=[Drawing.Color]::White
        $panel.Controls.Add($heading,0,0)
        $status=New-Object Windows.Forms.Label
        $status.Font=[Drawing.Font]::new('Segoe UI',14)
        $status.ForeColor=[Drawing.Color]::LightSkyBlue
        $status.TextAlign='MiddleCenter'
        $status.Dock='Fill'
        $status.Text='Powrót do pulpitu za 60 s.'
        $panel.Controls.Add($status,0,1)
        $button=New-Object Windows.Forms.Button
        $button.Text='Zamknij (Esc)'
        $button.Anchor='Top'
        $button.UseVisualStyleBackColor=$true
        $button.Font=[Drawing.Font]::new('Segoe UI',12)
        $button.AutoSize=$true
        $button.Padding=[Windows.Forms.Padding]::new(16,6,16,6)
        $button.Add_Click({$window.Close()})
        $panel.Controls.Add($button,0,2)
        $clock=[Diagnostics.Stopwatch]::StartNew()
        $timer=New-Object Windows.Forms.Timer
        $timer.Interval=250
        $timer.Add_Tick({
            $left=60-[Math]::Floor($clock.Elapsed.TotalSeconds)
            if($left -le 0){$timer.Stop(); $window.Close()}
            else{$status.Text="Powrót do pulpitu za $left s."}
        })
        try { $timer.Start(); $null=$window.ShowDialog() }
        finally { $timer.Dispose(); $window.Dispose() }
        exit 0
    }

    $steam=@(Get-Process -Name steam -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $proc.SessionId })
    if(!$steam.Count){ exit 22 }
    # This local signal can be stale. In-game verification is still required.
    $active=Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam\ActiveProcess' -Name ActiveUser -ErrorAction SilentlyContinue
    if(!$active){ exit 22 }
    if ($Action -eq 'Launch'){
        if(@(Get-Process -Name cs2 -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq $proc.SessionId}).Count){exit 23}
        $uri='steam://rungameid/730'
    } else {
        $parts=$ServerEndpoint.Split(':')
        $ip=$null
        if($parts.Count -ne 2 -or $parts[0] -notmatch '\A[0-9.]+\z' -or
           ![Net.IPAddress]::TryParse($parts[0],[ref]$ip) -or $ip.AddressFamily -ne 'InterNetwork' -or
           $ip.ToString() -cne $parts[0] -or $parts[1] -notmatch '\A[1-9][0-9]{0,4}\z' -or
           [int]$parts[1] -gt 65535){ exit 24 }
        $uri='steam://connect/'+$ServerEndpoint
    }
    # Shell protocol activation happens as User. No admin token is passed to Steam.
    $info=[Diagnostics.ProcessStartInfo]::new($uri)
    $info.UseShellExecute=$true
    $null=[Diagnostics.Process]::Start($info)
    exit 0
} catch { exit 25 }
