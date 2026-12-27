# Apply only the Chrome enterprise policy values for the loaded station User.
# Existing managed values are never replaced. Protected profile JSON stays intact.
# Set the public landing page here before building either app or seeding Windows.
# Use a canonical HTTPS address without account information, parameters or fragments.
function Get-EventHome4 {
    $url='https://example.org/'
    $page=$null
    if ($url -cnotmatch '^https://[^\s"\\?#@]+\z' -or
        ![uri]::TryCreate($url,[UriKind]::Absolute,[ref]$page) -or !$page.Host -or
        $page.UserInfo -or $page.AbsoluteUri -cne $url) {
        throw 'Set a canonical HTTPS event address in ChromePolicy.ps1. Include the slash after a bare domain.'
    }
    return $url
}
function Get-PlayerChromeSpec4 {
    $url=Get-EventHome4
    return @(
        @{Sub='';Name='HomepageLocation';Value=$url;Type='String'}
        @{Sub='';Name='HomepageIsNewTabPage';Value=0;Type='DWord'}
        @{Sub='';Name='ShowHomeButton';Value=1;Type='DWord'}
        @{Sub='';Name='RestoreOnStartup';Value=4;Type='DWord'}
        @{Sub='\RestoreOnStartupURLs';Name='1';Value=$url;Type='String'}
    )
}
function Get-ChromeSetting4($Path,$Item){
    $key=Get-Item -LiteralPath ($Path+$Item.Sub) -ErrorAction SilentlyContinue
    if (!$key){return 'Absent'}
    if ($Item.Sub -and @($key.GetValueNames()|Where-Object {$_ -ne $Item.Name}).Count){return 'Conflict'}
    if ($key.GetValueNames() -notcontains $Item.Name){return 'Absent'}
    if ($key.GetValueKind($Item.Name) -ne $Item.Type -or $key.GetValue($Item.Name) -cne $Item.Value){return 'Conflict'}
    return 'Match'
}
function Set-PlayerChrome4([bool]$Enable) {
    $dir=Get-StationData4 Chrome
    $state="$dir\managed.json"
    if (!$Enable -and ![IO.File]::Exists($state)){return 'No temporary Chrome policy.'}
    if (Get-Process -Name chrome -ErrorAction SilentlyContinue){throw 'Exit Chrome completely before changing Home and startup.'}
    $sid=Get-StudioPlayerSid
    if (!$sid -or !(Test-Path -LiteralPath "Registry::HKEY_USERS\$sid")){throw 'Sign in to the local User desktop first.'}
    $root="Registry::HKEY_USERS\$sid\Software\Policies\Google\Chrome"
    $machine='HKLM:\Software\Policies\Google\Chrome'
    $spec=Get-PlayerChromeSpec4
    $saved=$null
    if ([IO.File]::Exists($state)){
        $saved=[Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $state 2048))|ConvertFrom-Json
        if ($saved.Sid -cne $sid -or @($saved.Added|Where-Object {$_ -notin $spec.Name}).Count){throw 'Previous Chrome record does not match this User.'}
    }
    $added=@()
    foreach ($item in $spec){
        $local=Get-ChromeSetting4 $root $item
        if ($Enable){
            $globalState=Get-ChromeSetting4 $machine $item
            if ($globalState -eq 'Conflict' -or $local -eq 'Conflict'){throw 'Existing Chrome policy conflicts. Review it in chrome://policy.'}
            if($globalState -eq 'Absent' -and $local -eq 'Absent'){$added+=$item.Name}
        } elseif ($item.Name -in $saved.Added -and $local -eq 'Conflict'){throw 'Chrome policy changed outside StationDesk. Review it before restore.'}
    }
    if ($Enable){
        if ($added.Count) {
            $null=Get-StationData4 Chrome -Create
            $record=@{Sid=$sid;Added=@(@($saved.Added)+$added|Where-Object {$_}|Sort-Object -Unique)}
            Write-StudioGameBytes $state ([Text.Encoding]::ASCII.GetBytes(($record|ConvertTo-Json -Compress))) -Replace:([bool]$saved)
            foreach($item in $spec){
                if ($item.Name -notin $added){continue}
                if ((Get-ChromeSetting4 $root $item) -ne 'Absent'){throw 'Chrome settings changed. Restore the partial operation before retrying.'}
                $key=$root+$item.Sub
                if (!(Test-Path -LiteralPath $key)){$null=New-Item -Path $key -Force}
                $null=New-ItemProperty -LiteralPath $key -Name $item.Name -PropertyType $item.Type -Value $item.Value -ErrorAction Stop
                if ((Get-ChromeSetting4 $root $item) -ne 'Match'){throw 'Could not verify the new policy. Use Restore previous.'}
            }
        }
        return 'Policy values verified for User. Check chrome://policy, Home and startup. Where Chrome ignores policy, follow the User settings guide.'
    }
    foreach($item in $spec){
        if ($item.Name -in $saved.Added -and (Get-ChromeSetting4 $root $item) -eq 'Match'){
            Remove-ItemProperty -LiteralPath ($root+$item.Sub) -Name $item.Name -ErrorAction Stop
            if ((Get-ChromeSetting4 $root $item) -ne 'Absent'){throw 'Could not confirm Chrome policy restoration.'}
        }
    }
    [IO.File]::Delete($state)
    return 'Removed the recorded StationDesk Chrome values. Recheck Home and startup in Chrome.'
}
