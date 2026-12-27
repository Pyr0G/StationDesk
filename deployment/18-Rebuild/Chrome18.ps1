#Requires -Version 5.1
# Dot-source from the offline image builder. This file never opens Chrome or edits a browser profile.
# https://support.google.com/chrome/a/answer/187948
# https://www.chromium.org/developers/design-documents/first-run-customizations/

. "$PSScriptRoot\..\..\management\Studio\ChromePolicy.ps1"

function Test-WimLeaf18([string]$Path) {
    # DISM backs untouched files with IO_REPARSE_TAG_WIM. Reject all links and other tags.
    if (![IO.File]::Exists($Path)) {return $false}
    if (!([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint)) {return $true}
    $detail=& "$env:SystemRoot\System32\fsutil.exe" reparsepoint query $Path 2>&1
    if (!([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint)) {return $true}
    return ($LASTEXITCODE -eq 0 -and $detail.Count -gt 0 -and $detail[0] -match '0x80000008\s*$')
}

function Get-ImageChrome18File([string]$Mount) {
    $ErrorActionPreference='Stop'
    if ($Mount -notmatch '^[A-Za-z]:[\\/]' -or $Mount.Substring(2).Contains(':')) {throw 'Use an absolute local offline mount path.'}
    $root=[IO.Path]::GetFullPath($Mount).TrimEnd('\')
    if ($root.Length -le 3) {throw 'Use an offline image subdirectory, never a drive root.'}
    $part=$root
    while ($part) {
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected link in the image mount path.'}
        $part=[IO.Path]::GetDirectoryName($part)
    }
    if (![IO.File]::Exists("$root\Windows\System32\config\SOFTWARE")) {throw 'Expected an offline Windows image.'}
    foreach ($profile in 'User','Default') {
        $path=$root
        foreach ($child in 'Users',$profile,'AppData','Local','Google','Chrome','User Data') {
            $path=Join-Path $path $child
            if (!(Test-Path -LiteralPath $path)) {break}
            $attr=[IO.File]::GetAttributes($path)
            if (!($attr -band [IO.FileAttributes]::Directory) -or ($attr -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Unexpected Chrome profile path. Inspect the offline image.'
            }
            if ($child -eq 'User Data' -and [IO.Directory]::GetFileSystemEntries($path).Length) {
                throw "Existing Chrome data under Users\$profile could prevent first-run setup. Prepare a clean image copy. Profiles were left untouched."
            }
        }
    }
    $apps=@(foreach ($base in 'Program Files','Program Files (x86)') {
        $app=$root
        foreach ($child in $base,'Google','Chrome','Application','chrome.exe') {
            $app=Join-Path $app $child
            if (!(Test-Path -LiteralPath $app)) {break}
            if (([IO.File]::GetAttributes($app) -band [IO.FileAttributes]::ReparsePoint) -and
                ($child -ne 'chrome.exe' -or !(Test-WimLeaf18 $app))) {throw 'Unexpected link in the Chrome installation.'}
            if ($child -eq 'chrome.exe' -and [IO.File]::Exists($app)) {[IO.Path]::GetDirectoryName($app)}
        }
    })
    if ($apps.Count -ne 1) {throw 'Expected exactly one offline machine-wide Chrome installation.'}
    $file=Join-Path $apps[0] 'initial_preferences'
    if (Test-Path -LiteralPath (Join-Path $apps[0] 'master_preferences')) {throw 'Review legacy master_preferences before building.'}
    if (Test-Path -LiteralPath $file) {
        $item=Get-Item -LiteralPath $file -Force
        if ($item.PSIsContainer -or !(Test-WimLeaf18 $file) -or $item.Length -gt 16MB) {
            throw 'Unexpected Chrome initial_preferences file.'
        }
    }
    $file
}

function Read-Chrome18Json([byte[]]$Bytes) {
    # The framework JSON reader preserves case-sensitive property names, arrays
    # and scalar types without WinPS 5.1 ConvertFrom-Json's member projection.
    Add-Type -AssemblyName System.Runtime.Serialization
    $limits=[Xml.XmlDictionaryReaderQuotas]::new()
    $limits.MaxDepth=96
    $limits.MaxStringContentLength=16MB
    $limits.MaxArrayLength=16MB
    $limits.MaxNameTableCharCount=1MB
    $reader=[Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonReader($Bytes,$limits)
    $doc=[Xml.XmlDocument]::new()
    $doc.XmlResolver=$null
    try {$doc.Load($reader)} finally {$reader.Dispose()}
    if (!$doc.SelectSingleNode('/root[@type="object"]')) {throw 'Expected a Chrome defaults object.'}
    foreach ($obj in $doc.SelectNodes('//*[@type="object"]')) {
        $keys=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($entry in $obj.ChildNodes) {
            $key=if ($entry.HasAttribute('item')) {$entry.GetAttribute('item')} else {$entry.LocalName}
            if (!$keys.Add($key)) {throw 'Duplicate key in Chrome initial_preferences.'}
        }
    }
    return $doc
}

function Set-Chrome18Defaults([Xml.XmlDocument]$Document) {
    # first_run_tabs affects the first launch. session.startup_urls applies on subsequent normal starts.
    $url=Get-EventHome4
    $json=[ordered]@{
        homepage=$url
        homepage_is_newtabpage=$false
        first_run_tabs=@($url)
        browser=@{show_home_button=$true}
        session=[ordered]@{restore_on_startup=4;startup_urls=@($url)}
    } | ConvertTo-Json -Compress -Depth 4
    $defaults=Read-Chrome18Json ([Text.Encoding]::UTF8.GetBytes($json))
    foreach ($field in $defaults.DocumentElement.ChildNodes) {
        $current=$Document.DocumentElement.SelectSingleNode($field.LocalName)
        if (!$current) {
            $null=$Document.DocumentElement.AppendChild($Document.ImportNode($field,$true))
        } elseif ($field.GetAttribute('type') -eq 'object') {
            if ($current.GetAttribute('type') -cne 'object') {throw 'Invalid Chrome browser or session defaults.'}
            foreach ($child in $field.ChildNodes) {
                $existing=$current.SelectSingleNode($child.LocalName)
                $copy=$Document.ImportNode($child,$true)
                if ($existing) {$null=$current.ReplaceChild($copy,$existing)}
                else {$null=$current.AppendChild($copy)}
            }
        } else {
            $null=$Document.DocumentElement.ReplaceChild($Document.ImportNode($field,$true),$current)
        }
    }
}

function Test-ImageChrome18 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Mount)
    $ErrorActionPreference='Stop'
    $file=Get-ImageChrome18File $Mount
    $doc=Read-Chrome18Json ([IO.File]::ReadAllBytes($file))
    $before=$doc.OuterXml
    Set-Chrome18Defaults $doc
    if ($before -cne $doc.OuterXml) {throw 'Chrome first-launch, Home or normal startup defaults differ from the event settings.'}
    return $true
}

function Set-ImageChrome18 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Mount)
    $ErrorActionPreference='Stop'
    $file=Get-ImageChrome18File $Mount
    $existing=[IO.File]::Exists($file)
    $inputBytes=if ($existing) {[IO.File]::ReadAllBytes($file)} else {[Text.Encoding]::UTF8.GetBytes('{}')}
    $doc=Read-Chrome18Json $inputBytes
    $before=$doc.OuterXml
    Set-Chrome18Defaults $doc
    if ($before -cne $doc.OuterXml) {
        $stream=[IO.MemoryStream]::new()
        try {
            $writer=[Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonWriter($stream,[Text.UTF8Encoding]::new($false),$false)
            try {$doc.WriteTo($writer)} finally {$writer.Dispose()}
            $bytes=$stream.ToArray()
        } finally {$stream.Dispose()}
        if ((Read-Chrome18Json $bytes).OuterXml -cne $doc.OuterXml) {throw 'Chrome defaults failed JSON round-trip validation.'}
        $tmp=$file+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
        $output=[IO.File]::Open($tmp,'CreateNew','Write','None')
        try {
            try {$output.Write($bytes,0,$bytes.Length)} finally {$output.Dispose()}
            if ($existing) {[IO.File]::Replace($tmp,$file,[NullString]::Value)}
            else {[IO.File]::Move($tmp,$file)}
        } finally {if ([IO.File]::Exists($tmp)) {[IO.File]::Delete($tmp)}}
    }
    Test-ImageChrome18 -Mount $Mount
}
