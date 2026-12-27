#Requires -Version 5.1
# Local sign-in guide. The vendor clients handle all account prompts and game updates.
param([switch]$StartSteam)

function Test-SeatGamesUser([string]$PC, [string]$Account, [bool]$Admin, [bool]$LocalDesktop) {
    return $PC -match '^PC-(0[1-9]|1[0-5])$' -and $Account -eq "$PC\User" -and !$Admin -and $LocalDesktop
}

function Assert-SeatGamesUser {
    Add-Type -AssemblyName System.Windows.Forms
    $pc = [Environment]::MachineName
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $admin = [Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $local = [Environment]::UserInteractive -and ![Windows.Forms.SystemInformation]::TerminalServerSession -and
        !$env:SSH_CONNECTION -and !$env:SSH_CLIENT
    if (!(Test-SeatGamesUser $pc $identity.Name $admin $local)) {
        throw 'Open Games.cmd from the local standard User desktop on PC-01 through PC-15.'
    }
    return $pc
}

function Test-SeatGamesPath([string]$Path, [switch]$Directory) {
    if ($Path -notmatch '^C:\\' -or [IO.Path]::GetFullPath($Path) -ne $Path) {return $false}
    $part = 'C:\'
    foreach ($name in $Path.Substring(3).Split('\')) {
        $part = [IO.Path]::Combine($part,$name)
        if (![IO.File]::Exists($part) -and ![IO.Directory]::Exists($part)) {return $false}
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) {return $false}
    }
    if ($Directory) {return [IO.Directory]::Exists($part)}
    return [IO.File]::Exists($part) -and [IO.FileInfo]::new($part).Length -gt 0
}

function Get-SeatGamesConfigFolder {
    $folder = 'C:\Program Files\StationDesk Field\CS2'
    if (Test-SeatGamesPath $folder -Directory) {
        foreach ($file in [IO.Directory]::EnumerateFiles($folder)) {
            if ([IO.Path]::GetExtension($file) -eq '.cfg' -and (Test-SeatGamesPath $file)) {return $folder}
        }
    }
}

function Get-SeatGamesClient([string]$Client) {
    $options = $null
    switch ($Client) {
        'Steam' {
            $paths = 'C:\Program Files (x86)\Steam\steam.exe','C:\Program Files\Steam\steam.exe'
            $publishers = 'Valve Corp.','Valve Corp','Valve Corporation'
        }
        'Riot' {
            $paths = 'C:\Riot Games\Riot Client\RiotClientServices.exe'
            $publishers = 'Riot Games, Inc.','Riot Games, Inc','Riot Games Inc.','Riot Games Inc'
            $options = '--launch-product=valorant --launch-patchline=live'
        }
        'Epic' {
            $paths = @(
                'C:\Users\User\AppData\Local\Epic Games\Launcher\EpicGamesLauncher.exe'
                foreach ($base in 'C:\Program Files (x86)','C:\Program Files') {
                    foreach ($arch in 'Win64','Win32') {"$base\Epic Games\Launcher\Portal\Binaries\$arch\EpicGamesLauncher.exe"}
                }
            )
            $publishers = 'Epic Games, Inc.','Epic Games, Inc','Epic Games Inc.','Epic Games Inc'
        }
        default {throw 'Unknown game launcher.'}
    }
    foreach ($path in $paths) {
        if (!(Test-SeatGamesPath $path)) {continue}
        $signature = Get-AuthenticodeSignature -LiteralPath $path -ErrorAction Stop
        if ($signature.Status -ne 'Valid' -or !$signature.SignerCertificate -or
            $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) -notin $publishers) {
            throw "$Client publisher verification failed. Ask the operator to check the official installation."
        }
        $start = @{FilePath=$path; WorkingDirectory=[IO.Path]::GetDirectoryName($path)}
        if ($options) {$start.ArgumentList = $options}
        return $start
    }
    throw "$Client launcher unavailable. Ask the operator to check the installation in its default folder."
}

function Open-SeatGamesItem([string]$Action) {
    $null = Assert-SeatGamesUser
    if ($Action -eq 'Configs') {
        $folder = Get-SeatGamesConfigFolder
        if (!$folder) {throw 'No CS2 config supplied.'}
        Start-Process -FilePath 'C:\Windows\explorer.exe' -ArgumentList ('"{0}"' -f $folder) -ErrorAction Stop
        return 'Folder opened. Ask the operator which config to use. No settings were changed.'
    }
    $start = Get-SeatGamesClient $Action
    Start-Process @start -ErrorAction Stop
    return "$Action launch requested. Complete sign-in in the official client and test the game."
}

function Start-SeatSteam {
    $null = Assert-SeatGamesUser
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    if (Get-Process -Name steam -ErrorAction SilentlyContinue | Where-Object SessionId -EQ $session) {return}
    $start = Get-SeatGamesClient Steam
    Start-Process @start -ErrorAction Stop
}

function New-SeatGamesWindow {
    $seat = Assert-SeatGamesUser
    Add-Type -AssemblyName PresentationFramework
    $window = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Width="790" Height="685" MinWidth="490" MinHeight="390" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="15" Background="#F1F6FA" Foreground="#11233C">
  <Window.Resources>
    <Style TargetType="TextBlock">
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
    <Style TargetType="Button">
      <Setter Property="Padding" Value="12,7"/>
      <Setter Property="Margin" Value="0,10,12,0"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#135BB2"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
    </Style>
    <Style TargetType="Border" x:Key="Card" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
      <Setter Property="Background" Value="White"/>
      <Setter Property="Padding" Value="18,12"/>
      <Setter Property="Margin" Value="0,0,0,10"/>
      <Setter Property="CornerRadius" Value="8"/>
    </Style>
  </Window.Resources>
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#11233C" Padding="22,16" TextElement.Foreground="White">
      <StackPanel>
        <TextBlock Name="Seat" FontSize="23" FontWeight="SemiBold" Foreground="#65E5D1"/>
        <TextBlock Name="SignInGuide" Margin="0,6,0,0">Shared PC. Use your own accounts and leave Remember me off. Complete sign-in only in the official launcher or its sign-in page. Sign out of each launcher before leaving.</TextBlock>
      </StackPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="#D8F4EE" Padding="22,12">
      <TextBlock Name="Status" Text="Finish updates and test one game at a time. Opening a launcher does not confirm game readiness."/>
    </Border>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="18,16,18,6">
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock FontSize="19" FontWeight="SemiBold">01   Counter-Strike 2</TextBlock>
            <TextBlock Margin="0,5,0,0">Use Steam Guard on your phone to scan the Steam sign-in QR code. Check the request before approving. In Steam Library, verify CS2 under Properties &gt; Installed Files. Test your controls in practice.</TextBlock>
            <WrapPanel>
              <Button Name="Steam">Open Steam</Button>
              <Button Name="Configs">Open CS2 configs</Button>
            </WrapPanel>
          </StackPanel>
        </Border>
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock FontSize="19" FontWeight="SemiBold">02   VALORANT</TextBlock>
            <TextBlock Margin="0,5,0,0">Install or update in Riot Client. Ask the operator to approve Vanguard installation and restart if prompted. Launch VALORANT and enter the practice range.</TextBlock>
            <Button Name="Riot">Open Riot Client</Button>
          </StackPanel>
        </Border>
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock FontSize="19" FontWeight="SemiBold">03   Fortnite</TextBlock>
            <TextBlock Margin="0,5,0,0">In Epic Library, install or update Fortnite. Use the three dots &gt; Manage &gt; Verify. Load into a private match and test movement and audio.</TextBlock>
            <Button Name="Epic">Open Epic Games</Button>
          </StackPanel>
        </Border>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@)
    $window.Title = "StationDesk | Games | $seat"
    $window.FindName('Seat').Text = "$seat   /   Game setup"
    if (!(Get-SeatGamesConfigFolder)) {
        $window.FindName('Configs').Content = 'No CS2 config supplied'
        $window.FindName('Configs').IsEnabled = $false
    }
    foreach ($name in 'Steam','Riot','Epic','Configs') {
        $window.FindName($name).Add_Click({
            param($button,$eventArgs)
            $status = [Windows.Window]::GetWindow($button).FindName('Status')
            try {
                $status.Text = Open-SeatGamesItem $button.Name
                $status.Foreground = [Windows.Media.Brushes]::DarkSlateGray
            } catch {
                $status.Text = $_.Exception.Message
                $status.Foreground = [Windows.Media.Brushes]::DarkRed
            }
        })
    }
    return $window
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    if ($PSScriptRoot -ne 'C:\Program Files\StationDesk Field\SeatGames' -or !(Test-SeatGamesPath $PSCommandPath)) {
        throw 'Start the installed Games.cmd in C:\Program Files\StationDesk Field\SeatGames.'
    }
    if ($StartSteam) {Start-SeatSteam}
    else {$null = (New-SeatGamesWindow).ShowDialog()}
}
