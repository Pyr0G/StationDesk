#Requires -Version 5.1
# Run from trusted media on the collection station. Keep all three source installations closed.
. "$PSScriptRoot\GameContent.ps1"

function Test-CollectUser18([string]$PC, [string]$Account, [bool]$Admin, [bool]$LocalDesktop) {
    return $PC -eq 'PC-01' -and $Account -eq 'PC-01\User' -and !$Admin -and $LocalDesktop
}

function Assert-CollectUser18 {
    Add-Type -AssemblyName System.Windows.Forms
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $admin = [Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $local = [Environment]::UserInteractive -and ![Windows.Forms.SystemInformation]::TerminalServerSession -and
        !$env:SSH_CONNECTION -and !$env:SSH_CLIENT
    if (!(Test-CollectUser18 ([Environment]::MachineName) $identity.Name $admin $local)) {
        throw 'Open Collect-Games.cmd as standard User on the local PC-01 desktop.'
    }
}

function Invoke-CollectGames18([hashtable]$Paths, [bool]$Verified, $State) {
    $ErrorActionPreference = 'Stop'
    Assert-CollectUser18
    if (!$Verified) {throw 'Confirm all three clean installations before collection.'}
    $games = 'CS2','VALORANT','Fortnite'
    $sources = @{}
    # Reject aliases and overlap before creating any output directory.
    foreach ($key in $games + 'Output') {
        if (!$Paths[$key] -or $Paths[$key] -match '~[0-9]') {throw "Choose an existing folder for $key using its full name."}
        $sources[$key] = Assert-GamePath18 $Paths[$key]
    }
    foreach ($game in $games) {
        $suffix = '\' + (Get-GameLayout18 $game).Source
        if (!$sources[$game].EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)) {throw "$game folder must end in $suffix."}
        foreach ($other in $games + 'Output') {
            if ($game -ne $other -and ($sources[$other]+'\').StartsWith(($sources[$game]+'\'),[StringComparison]::OrdinalIgnoreCase)) {
                throw "Keep $other outside the $game installation."
            }
        }
    }
    $name = 'GameContent-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $root = [IO.Path]::Combine($sources.Output,$name)
    if (Test-Path -LiteralPath $root) {throw 'Output already exists. Retry to use a new folder.'}
    $root = Assert-GamePath18 $root -Create
    $State.Report = 'Content root   ' + $root + [Environment]::NewLine
    foreach ($game in $games) {
        $State.Activity = "Copying and verifying $game"
        $result = New-GameContentPackage -Game $game -Source $sources[$game] -ContentRoot $root -VerifiedCleanSource
        if ($result.Game -cne $game -or $result.ManifestHash -cnotmatch '^[A-F0-9]{64}\z' -or
            $result.Destination -ine "$root\$game" -or $result.Files -lt 1 -or $result.Bytes -lt 1) {
            throw "Unexpected package result for $game."
        }
        $State.Report += [Environment]::NewLine + ('{0}   {1} files   {2} bytes' -f $game,$result.Files,$result.Bytes) +
            [Environment]::NewLine + 'SHA256   ' + $result.ManifestHash + [Environment]::NewLine
    }
    $State.Complete = $true
}

function New-CollectWindow18 {
    Assert-CollectUser18
    Add-Type -AssemblyName PresentationFramework
    $window = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="StationDesk | Collect games" Width="870" Height="785" MinWidth="580" MinHeight="460"
        WindowStartupLocation="CenterScreen" Background="#F1F6FA" Foreground="#11233C" FontFamily="Segoe UI" FontSize="15">
  <Window.Resources>
    <Style TargetType="Button"><Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="8,0,0,0"/></Style>
    <Style TargetType="TextBox"><Setter Property="Padding" Value="6"/><Setter Property="VerticalContentAlignment" Value="Center"/></Style>
    <Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
  </Window.Resources>
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#11233C" Padding="22,16" TextElement.Foreground="White">
      <StackPanel>
        <TextBlock FontSize="23" FontWeight="SemiBold" Foreground="#65E5D1">PC-01   /   Collect game files</TextBlock>
        <TextBlock Margin="0,6,0,0">Verify each fresh installation in its official launcher before first play. Close the launchers. Never select personal installations. This copies game files only.</TextBlock>
      </StackPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="#D8F4EE" Padding="22,12">
      <StackPanel>
        <TextBlock Name="Status" Text="Choose an existing trusted output folder with space for all three games. A new subfolder will be created."/>
        <ProgressBar Name="Progress" Height="6" Visibility="Collapsed" Margin="0,8,0,0"/>
      </StackPanel>
    </Border>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="22,16">
        <StackPanel Name="Inputs">
          <StackPanel Name="Folders"/>
          <CheckBox Name="Verified" Margin="0,14,0,14">
            <TextBlock>I verified all three clean installations before first play. All launchers are closed. I trust the output drive.</TextBlock>
          </CheckBox>
          <Button Name="Collect" HorizontalAlignment="Left" Margin="0" Background="#135BB2" Foreground="White" FontWeight="SemiBold" IsEnabled="False">Collect all three games</Button>
        </StackPanel>
        <TextBlock FontWeight="SemiBold" Margin="0,18,0,4">Release inventory</TextBlock>
        <TextBlock Margin="0,0,0,8">After all three pass, select and copy these manifest hashes to a separate trusted record before closing this window.</TextBlock>
        <TextBox Name="Report" FontFamily="Consolas" FontSize="14" TextWrapping="Wrap" IsReadOnly="True" MinHeight="180" AcceptsReturn="True" VerticalContentAlignment="Top"/>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@)
    foreach ($key in 'CS2','VALORANT','Fortnite','Output') {
        $caption = [Windows.Controls.TextBlock]::new()
        $caption.Text = if ($key -eq 'Output') {'Existing output folder'} else {"$key installation"}
        $row = [Windows.Controls.DockPanel]::new()
        $row.Margin = [Windows.Thickness]::new(0,3,0,7)
        $browse = [Windows.Controls.Button]::new()
        $browse.Content = 'Browse...'
        $inputBox = [Windows.Controls.TextBox]::new()
        if ($key -ne 'Output') {$inputBox.Text = 'C:\' + (Get-GameLayout18 $key).Target}
        $window.RegisterName($key,$inputBox)
        $browse.Tag = $inputBox
        $browse.Add_Click({
            param($button,$eventArgs)
            $picker = [Windows.Forms.FolderBrowserDialog]::new()
            try {
                $picker.ShowNewFolderButton = $false
                if ($picker.ShowDialog() -eq 'OK') {$button.Tag.Text = $picker.SelectedPath}
            } finally {$picker.Dispose()}
        })
        $inputBox.Add_TextChanged({
            param($box,$eventArgs)
            [Windows.Window]::GetWindow($box).FindName('Verified').IsChecked = $false
        })
        [Windows.Controls.DockPanel]::SetDock($browse,'Right')
        [void]$row.Children.Add($browse)
        [void]$row.Children.Add($inputBox)
        [void]$window.FindName('Folders').Children.Add($caption)
        [void]$window.FindName('Folders').Children.Add($row)
    }
    $window.FindName('Verified').Add_Click({
        param($box,$eventArgs)
        $owner = [Windows.Window]::GetWindow($box)
        $owner.FindName('Collect').IsEnabled = $box.IsChecked -and !!$owner.FindName('Output').Text
    })
    $window.FindName('Verified').Add_Unchecked({
        param($box,$eventArgs)
        [Windows.Window]::GetWindow($box).FindName('Collect').IsEnabled = $false
    })
    $window.Tag = @{Script=$PSCommandPath; Busy=$false}
    $window.Add_Closing({param($owner,$eventArgs) if ($owner.Tag.Busy) {$eventArgs.Cancel=$true}})
    $window.FindName('Collect').Add_Click({
        param($button,$eventArgs)
        $owner = [Windows.Window]::GetWindow($button)
        if ($owner.Tag.Busy -or !$owner.FindName('Verified').IsChecked) {return}
        $paths = @{}
        foreach ($key in 'CS2','VALORANT','Fortnite','Output') {$paths[$key] = $owner.FindName($key).Text}
        $owner.Tag.Busy = $true
        $owner.FindName('Inputs').IsEnabled = $false
        $owner.FindName('Progress').Visibility = 'Visible'
        $owner.FindName('Progress').IsIndeterminate = $true
        $owner.FindName('Status').Text = 'Checking source and output folders...'
        $owner.FindName('Report').Clear()
        $state = [hashtable]::Synchronized(@{Complete=$false; Report=''; Activity='Checking folders...'})
        $worker = [PowerShell]::Create()
        try {
            [void]$worker.AddScript({
                param($scriptFile,$paths,$state)
                $ErrorActionPreference = 'Stop'
                . $scriptFile
                Invoke-CollectGames18 $paths $true $state
            }).AddArgument($owner.Tag.Script).AddArgument($paths).AddArgument($state)
            $handle = $worker.BeginInvoke()
            $timer = [Windows.Threading.DispatcherTimer]::new()
            $timer.Interval = [TimeSpan]::FromMilliseconds(400)
            $timer.Tag = @{Window=$owner; Worker=$worker; Handle=$handle; State=$state}
            $timer.Add_Tick({
                param($clock,$eventArgs)
                $job = $clock.Tag
                $win = $job.Window
                $status = $win.FindName('Status')
                $win.FindName('Report').Text = $job.State.Report
                if (!$job.Handle.IsCompleted) {
                    $status.Text = $job.State.Activity + '. Keep the drive connected.'
                    $progress = $job.Worker.Streams.Progress
                    if ($progress.Count) {
                        $last = $progress[$progress.Count-1]
                        if ($last.RecordType -eq 'Processing') {$status.Text += "  $($last.StatusDescription)"}
                    }
                    return
                }
                $clock.Stop()
                try {
                    $null = $job.Worker.EndInvoke($job.Handle)
                    if (!$job.State.Complete -or $job.Worker.HadErrors) {throw 'Collection incomplete.'}
                    $status.Text = 'All three packages verified. Save the hashes separately before closing.'
                    $win.FindName('Report').SelectAll()
                    [void]$win.FindName('Report').Focus()
                } catch {
                    $status.Text = "Do not use this incomplete set. $($_.Exception.Message)"
                    $win.FindName('Inputs').IsEnabled = $true
                    $win.FindName('Verified').IsChecked = $false
                } finally {
                    $job.Worker.Dispose()
                    $win.FindName('Progress').Visibility = 'Collapsed'
                    $win.Tag.Busy = $false
                    $clock.Tag = $null
                }
            })
            $timer.Start()
        } catch {
            $worker.Dispose()
            $owner.FindName('Status').Text = $_.Exception.Message
            $owner.FindName('Progress').Visibility = 'Collapsed'
            $owner.FindName('Inputs').IsEnabled = $true
            $owner.Tag.Busy = $false
        }
    })
    return $window
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    $null = (New-CollectWindow18).ShowDialog()
}
