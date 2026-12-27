#Requires -Version 5.1
# Dot-source beside Station.ps1. Use Chrome's own controls for protected
# preferences. Never rewrite a profile or open a browser from an elevated process.
function Assert-FieldChromePath([string]$Path) {
    $part=$Path
    while ($part) {
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Unexpected link in the Chrome installation or profile path.'
        }
        $part=[IO.Path]::GetDirectoryName($part)
    }
}

function Get-FieldChromeExe {
    foreach ($base in 'C:\Program Files','C:\Program Files (x86)') {
        $exe="$base\Google\Chrome\Application\chrome.exe"
        if ([IO.File]::Exists($exe)) {
            Assert-FieldChromePath $exe
            return $exe
        }
    }
    throw 'Check the machine-wide installation of Google Chrome.'
}

function Assert-FieldChromeClosed {
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $running=Get-Process -Name chrome -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session
    if ($running) {throw 'Exit Chrome completely from its menu, wait a few seconds and check again.'}
}

function Get-FieldChromeHomePolicy {
    foreach ($key in 'HKLM:\SOFTWARE\Policies\Google\Chrome','HKCU:\SOFTWARE\Policies\Google\Chrome') {
        if (Test-Path -LiteralPath $key) {
            $value=(Get-Item -LiteralPath $key).GetValue('ShowHomeButton')
            if ($null -ne $value) {return ($value -is [int] -and $value -eq 1)}
        }
    }
}

function Read-FieldChromeValues([string]$Path,[hashtable]$Values,[string]$EventHome,[switch]$LocalState) {
    # Chrome can have empty or case-distinct JSON keys. Avoid WinPS 5.1's
    # ConvertFrom-Json object projection. Inspect only the specified paths.
    $reader=$null
    try {
        Assert-FieldChromePath $Path
        $stream=[IO.File]::Open($Path,'Open','Read','Read')
        try {
            if ($stream.Length -lt 2 -or $stream.Length -gt 16MB) {throw 'Invalid length.'}
            $limits=[Xml.XmlDictionaryReaderQuotas]::new()
            $limits.MaxDepth=128
            $limits.MaxArrayLength=16MB
            $limits.MaxStringContentLength=16MB
            $limits.MaxNameTableCharCount=1MB
            $reader=[Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonReader($stream,$limits)
            $doc=[Xml.XmlDocument]::new()
            $doc.XmlResolver=$null
            $doc.Load($reader)
            if (!$doc.SelectSingleNode('/root[@type="object"]')) {throw 'Expected object.'}
            if ($LocalState) {
                $fields=@{'profile/last_used'='string:Default'}
            } else {
                $fields=@{
                    'homepage'='url'
                    'homepage_is_newtabpage'='boolean:false'
                    'browser/show_home_button'='boolean:true'
                    'session/restore_on_startup'='number:4'
                    'session/startup_urls'='url-list'
                }
            }
            foreach ($key in $fields.Keys) {
                $nodes=$doc.SelectNodes('/root/'+$key)
                if (!$nodes.Count) {continue}
                if ($nodes.Count -ne 1) {throw 'Duplicate preference.'}
                $node=$nodes[0]
                $expected=$fields[$key]
                if ($expected -eq 'url-list') {
                    if ($node.GetAttribute('type') -cne 'array' -or $node.ChildNodes.Count -ne 1) {
                        $Values[$key]=$false
                        continue
                    }
                    $node=$node.FirstChild
                    $expected='url'
                }
                $kind=$node.GetAttribute('type')
                if ($expected -eq 'url') {
                    if ($node.InnerText -match '^http://') {$Values['plainHttp']=$true}
                    # Chrome may drop the root slash. Path trailing slashes are significant.
                    $valid=$kind -ceq 'string' -and ($node.InnerText -ceq $EventHome -or
                        (([uri]$EventHome).AbsolutePath -ceq '/' -and $node.InnerText -ceq $EventHome.TrimEnd('/')))
                } else {$valid=($kind+':'+$node.InnerText) -ceq $expected}
                # Reject conflicting copies across Preferences and Secure Preferences.
                $Values[$key]=$valid -and (!$Values.ContainsKey($key) -or $Values[$key])
            }
        } finally {
            if ($reader) {$reader.Dispose()}
            $stream.Dispose()
        }
    } catch {throw 'Could not verify the saved Chrome settings. Check the local User profile in Chrome.'}
}

function Test-FieldChromeSaved([string]$DataDirectory,[Parameter(Mandatory)][string]$EventHome) {
    Assert-FieldChromeClosed
    Add-Type -AssemblyName System.Runtime.Serialization
    $values=@{}
    $profile=Join-Path $DataDirectory 'Default'
    if (![IO.File]::Exists("$profile\Preferences") -or ![IO.File]::Exists("$DataDirectory\Local State")) {
        throw 'Open Chrome as User and complete first-run setup for the Default profile first.'
    }
    Read-FieldChromeValues "$DataDirectory\Local State" $values $EventHome -LocalState
    if ($values.ContainsKey('profile/last_used') -and !$values['profile/last_used']) {
        throw 'Another Chrome profile was last active. Choose the station Default profile and check again.'
    }
    Read-FieldChromeValues "$profile\Preferences" $values $EventHome
    if ([IO.File]::Exists("$profile\Secure Preferences")) {
        Read-FieldChromeValues "$profile\Secure Preferences" $values $EventHome
    }
    Assert-FieldChromeClosed
    if ($values.plainHttp) {throw "Chrome saved an HTTP address. Use Copy event URL and paste the full $EventHome into Home and startup."}
    $show=Get-FieldChromeHomePolicy
    if ($null -eq $show) {$show=$values['browser/show_home_button']}
    $issues=@()
    if (!$show) {$issues+='show the Home button'}
    if (!$values.homepage -or !$values.homepage_is_newtabpage) {$issues+='set the custom Home address'}
    if (!$values['session/restore_on_startup'] -or !$values['session/startup_urls']) {
        $issues+='set only one startup page'
    }
    if ($issues.Count) {throw ('In Chrome, '+($issues -join ', ')+". Use $EventHome for both addresses.")}
    'PASS Saved Chrome settings for User / Default. Reopen normally and confirm the startup tab and Alt+Home.'
}

function Invoke-FieldChrome {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Home','Startup','Check')][string]$Mode,
        [Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat,
        [Parameter(Mandatory)][string]$EventHome
    )
    $ErrorActionPreference='Stop'
    Assert-FieldConsole $Seat -Player
    $exe=Get-FieldChromeExe
    if ($Mode -eq 'Check') {
        $local=[Environment]::GetFolderPath('LocalApplicationData')
        if ($local -ine 'C:\Users\User\AppData\Local') {throw 'Check the local User profile path.'}
        return Test-FieldChromeSaved "$local\Google\Chrome\User Data" $EventHome
    }
    $page=if ($Mode -eq 'Home') {'chrome://settings/appearance'} else {'chrome://settings/onStartup'}
    # Desktop Chrome filters internal settings URLs passed on the command line.
    # Leave navigation to the interactive User rather than automating keystrokes.
    Start-Process -FilePath $exe -WorkingDirectory ([IO.Path]::GetDirectoryName($exe)) -ArgumentList '--profile-directory=Default'
    "In Chrome press Ctrl+L, enter $page and press Enter. Use $EventHome as the address."
}
