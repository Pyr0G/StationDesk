#Requires -Version 5.1
# Synthetic paths and XML only. No live registry, mounted images or real accounts.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Image18.ps1"
. "$PSScriptRoot\Privacy18.ps1"
function Assert-Mount18([string]$Mount,[string]$Image) {
    if ($Mount -cne $script:dir -or $Image -ine "$script:root\Windows18.wim"){throw 'Wrong test target.'}
}
function Test-OfflineRegistry18([string]$Mount){
    if ($Mount -cne $script:dir){throw 'Wrong test target.'}
    $script:checked=$true
}
function Reject-Privacy18([scriptblock]$Body,[string]$Pattern){
    try {$null=&$Body}catch {
        if ($_.Exception.Message -like $Pattern -and !$_.Exception.Message.Contains('test-content')){return}
        throw
    }
    throw "Expected a rejection $Pattern"
}
$temp=[IO.Path]::GetTempPath().TrimEnd('\')
$root=Join-Path $temp ('sdprivacy-'+[guid]::NewGuid().ToString('N'))
$dir="$root\mounted"
$null=[IO.Directory]::CreateDirectory("$dir\Users\User")
try {
    $script:checked=$false
    $path="$dir\Windows\Panther"
    $null=[IO.Directory]::CreateDirectory($path)
    $file="$path\unattend.xml"
    [IO.File]::WriteAllText($file,'<settings xmlns="urn:fixture"><Password><Value>*SENSITIVE DATA DELETED*</Value><PlainText>true</PlainText></Password></settings>')
    Test-StationPrivacy18 $dir
    if (!$script:checked){throw 'Offline registry guard skipped.'}
    foreach ($node in '<AdministratorPassword><Value>test-content</Value></AdministratorPassword>','<ProductKey>test-content</ProductKey>','<Password><Value>test-content</Value></Password>','<Password>test-content</Password>'){
        [IO.File]::WriteAllText($file,"<settings>$node</settings>")
        Reject-Privacy18 {Test-StationPrivacy18 $dir} '*unredacted*'
    }
    [IO.File]::WriteAllText($file,'<!DOCTYPE settings [<!ENTITY x "test-content">]><settings>&x;</settings>')
    Reject-Privacy18 {Test-StationPrivacy18 $dir} '*validate*'
    [IO.File]::Delete($file)
    'PASS setup markers, redacted placeholders, DTD refusal and no password values in errors'
    $null=[IO.Directory]::CreateDirectory("$dir\Users\User\Downloads")
    [IO.File]::WriteAllText("$dir\Users\User\Downloads\desktop.ini",'fixture')
    Test-StationPrivacy18 $dir
    [IO.File]::WriteAllText("$dir\Users\User\Downloads\test.txt",'test-content')
    Reject-Privacy18 {Test-StationPrivacy18 $dir} '*Downloads*'
    [IO.File]::Delete("$dir\Users\User\Downloads\test.txt")
    $null=[IO.Directory]::CreateDirectory("$dir\Users\Unplanned")
    Reject-Privacy18 {Test-StationPrivacy18 $dir} '*profile*'
    [IO.Directory]::Delete("$dir\Users\Unplanned")
    'PASS extra profiles and downloads refused'
    foreach ($leaf in @(Get-PilotCaches18)){
        $folder="$dir\$leaf"
        $null=[IO.Directory]::CreateDirectory($folder)
        Reject-Privacy18 {Test-StationPrivacy18 $dir} '*cache*'
        [IO.Directory]::Delete($folder)
    }
    foreach ($leaf in 'Users\User\.ssh','Users\Administrator\AppData\Local\StationDesk','Program Files\Riot Vanguard','Program Files\StationDesk Data\Seats'){
        $folder="$dir\$leaf"
        $null=[IO.Directory]::CreateDirectory($folder)
        Reject-Privacy18 {Test-StationPrivacy18 $dir} '*marker*'
        [IO.Directory]::Delete($folder)
    }
    $null=[IO.Directory]::CreateDirectory("$dir\ProgramData\ssh")
    [IO.File]::WriteAllText("$dir\ProgramData\ssh\ssh_host_ed25519_key",'test-content')
    Reject-Privacy18 {Test-StationPrivacy18 $dir} '*saved identity*'
    $null=[IO.Directory]::CreateDirectory("$dir\Users\User\AppData\Local\Steam\htmlcache")
    [IO.File]::WriteAllText("$root\Windows18.wim",'fake')
    Reject-Privacy18 {Clear-PilotCaches18 $dir "$root\Windows18.wim"} '*approved*'
    if (![IO.Directory]::Exists("$dir\Users\User\AppData\Local\Steam\htmlcache")){throw 'Wrong source modified.'}
    'PASS browser caches, enrollment, anti-cheat state, host keys and wrong-image cleanup refusal'
} finally {
    $target=(Resolve-Path -LiteralPath $root).Path
    if ($target -ine $root -or [IO.Path]::GetDirectoryName($target) -ine $temp -or [IO.Path]::GetFileName($target) -cnotmatch '^sdprivacy-[a-f0-9]{32}\z'){throw 'Invalid fixture path.'}
    Remove-Item -LiteralPath $target -Recurse -Force
}
