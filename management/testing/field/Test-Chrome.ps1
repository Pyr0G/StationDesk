#requires -Version 5.1
# Synthetic files only. No installed browser, live profile, policy or clipboard access.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\..\Field\Chrome.ps1"
. "$PSScriptRoot\..\..\Studio\ChromePolicy.ps1"
$url=Get-EventHome4
function Assert-ChromeCase([bool]$Valid,[string]$Label) {
    if (!$Valid) {throw "FAIL $Label"}
    "PASS $Label"
}
function Reject-ChromeCase([scriptblock]$Test,[string]$Reason) {
    try {$null=& $Test}
    catch {
        if ($_.Exception.Message -notlike "*$Reason*" -or $_.Exception.Message -match 'private.example') {throw}
        "PASS rejected $Reason"
        return
    }
    throw "Expected rejection for $Reason"
}
function Assert-FieldConsole([string]$Seat,[switch]$Player) {
    if (!$Player -or $Seat -cne 'PC-01') {throw 'Expected User on PC-01.'}
}
function Get-FieldChromeExe {'C:\Program Files\Google\Chrome\Application\chrome.exe'}
function Get-FieldChromeHomePolicy {return $script:show}
function Assert-FieldChromeClosed {if ($script:busy) {throw 'Exit Chrome completely.'}}
function Start-Process($FilePath,$WorkingDirectory,$ArgumentList) {
    if ($FilePath -cne (Get-FieldChromeExe) -or $WorkingDirectory -cne 'C:\Program Files\Google\Chrome\Application') {throw 'Unexpected launcher'}
    $script:launched=$ArgumentList -join ' '
}
$workspace=Join-Path ([IO.Path]::GetTempPath()) ('chrome-test-'+[guid]::NewGuid().ToString('N'))
$profile=Join-Path $workspace 'Default'
$null=New-Item -ItemType Directory -Path $profile
try {
    $policies=Get-PlayerChromeSpec4
    Assert-ChromeCase ($policies[0].Value -ceq $url -and $policies[4].Value -ceq $url) 'policy uses same event address'
    $script:show=$null
    $script:busy=$false
    $hint=Invoke-FieldChrome -EventHome $url -Mode Home -Seat PC-01
    Assert-ChromeCase ($script:launched -ceq '--profile-directory=Default' -and $hint -clike '*chrome://settings/appearance *') 'Home page launch'
    $script:launched=''
    $hint=Invoke-FieldChrome -EventHome $url -Mode Startup -Seat PC-01
    Assert-ChromeCase ($script:launched -ceq '--profile-directory=Default' -and $hint -clike '*chrome://settings/onStartup *') 'Startup page launch'
    Reject-ChromeCase {Invoke-FieldChrome -EventHome $url -Mode Home -Seat PC-02} 'Expected User'
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'first-run'
    $front='"homepage":"'+$url+'","homepage_is_newtabpage":false'
    $startup='"session":{"restore_on_startup":4,"startup_urls":["'+$url+'"]}'
    $button='"browser":{"show_home_button":true}'
    $normal='{'+$button+',"":{"site":"private.example","TEST":5,"test":2}}'
    $secure='{'+$front+','+$startup+'}'
    $local="$workspace\Local State"
    $pref="$profile\Preferences"
    $protected="$profile\Secure Preferences"
    [IO.File]::WriteAllText($local,'{"profile":{"last_used":"Profile 2"}}')
    [IO.File]::WriteAllText($pref,$normal)
    [IO.File]::WriteAllText($protected,$secure)
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'Another Chrome profile'
    [IO.File]::WriteAllText($local,'{"profile":{"last_used":"Default"}}')
    Assert-ChromeCase ((Test-FieldChromeSaved $workspace $url) -like 'PASS Saved*') 'normal and secure stores'
    Assert-ChromeCase (([IO.File]::ReadAllText($pref) -ceq $normal) -and ([IO.File]::ReadAllText($protected) -ceq $secure)) 'files unchanged'
    [IO.File]::WriteAllText($protected,$secure.Replace($url,$url.Replace('https://','http://')))
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'saved an HTTP'
    [IO.File]::WriteAllText($protected,$secure)
    $custom='https://example.net/event/'
    [IO.File]::WriteAllText($protected,$secure.Replace($url,$custom))
    Assert-ChromeCase ((Test-FieldChromeSaved $workspace $custom) -like 'PASS Saved*') 'custom event URL'
    [IO.File]::WriteAllText($protected,$secure.Replace($url,$custom.TrimEnd('/')))
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $custom} 'custom Home address'
    [IO.File]::WriteAllText($protected,$secure)
    $script:busy=$true
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'Exit Chrome'
    $script:busy=$false
    $script:show=$false
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'Home button'
    $script:show=$true
    [IO.File]::WriteAllText($pref,'{}')
    Assert-ChromeCase ((Test-FieldChromeSaved $workspace $url) -like 'PASS Saved*') 'policy provides Home button'
    [IO.File]::WriteAllText($pref,'{"homepage":"https://private.example"}')
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'custom Home address'
    [IO.File]::WriteAllText($pref,'{}')
    [IO.File]::WriteAllText($protected,$secure.Replace('false','true'))
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'custom Home address'
    [IO.File]::WriteAllText($protected,$secure.Replace('4,','1,'))
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'one startup page'
    [IO.File]::WriteAllText($protected,$secure.Replace('["https:','["https://private.example","https:'))
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'one startup page'
    [IO.File]::WriteAllText($protected,'{"homepage":"private.example","homepage":"duplicate"}')
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'Could not verify'
    [IO.File]::WriteAllText($protected,'{private.example')
    Reject-ChromeCase {Test-FieldChromeSaved $workspace $url} 'Could not verify'
    Remove-Item -LiteralPath $protected
    [IO.File]::WriteAllText($pref,$secure)
    Assert-ChromeCase ((Test-FieldChromeSaved $workspace $url) -like 'PASS Saved*') 'preferences only'
} finally {
    $dir=Get-Item -LiteralPath $workspace -Force
    if ($dir.FullName -ne $workspace -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected Chrome fixture folder. Review manually.'
    }
    Remove-Item -LiteralPath $workspace -Recurse -Force
}
