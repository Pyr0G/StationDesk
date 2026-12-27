#Requires -Version 5.1
# Operate only on a fresh fixture. None of the copied launchers are executed.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Release,[Parameter(Mandatory)][string]$ReceiptSHA256)
$ErrorActionPreference='Stop'
$check=Join-Path $PSScriptRoot 'Test-StudioRelease.ps1'
$src=(Resolve-Path -LiteralPath $Release).Path
$null=& $check -Release $src -ReceiptSHA256 $ReceiptSHA256
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$copy=Join-Path $temp ('sdreceipt-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($copy)
$receipt="$copy\Release.json"
$utf8=[Text.UTF8Encoding]::new($false)
$archive="$copy\Server.zip"
$listing="$copy\SHA256SUMS.txt"
$original=[IO.File]::ReadAllBytes("$src\Release.json")
function Restore-ReceiptCopy4 {
    [IO.File]::WriteAllBytes($receipt,$original)
    [IO.File]::WriteAllBytes($archive,[IO.File]::ReadAllBytes("$src\Server.zip"))
    [IO.File]::WriteAllBytes($listing,[IO.File]::ReadAllBytes("$src\SHA256SUMS.txt"))
}
function Reject-Receipt4([string]$Why,[string]$Cause,[string]$Pin='',[string]$Publisher=''){
    if (!$Pin){$Pin=(Get-FileHash -LiteralPath $receipt).Hash}
    $opts=@{Release=$copy;ReceiptSHA256=$Pin}
    if ($Publisher){$opts.RequiredPublisher=$Publisher}
    try {$null=& $check @opts}
    catch {
        if ($_.Exception.Message -notlike $Cause){throw}
        "PASS receipt refused $Why"
        return
    }
    throw "Accepted an invalid release. $Why"
}
try {
    foreach ($f in 'Client','Server','Client.zip'){
        Copy-Item -LiteralPath "$src\$f" -Destination $copy -Recurse -ErrorAction Stop
    }
    Restore-ReceiptCopy4
    $null=& $check -Release $copy -ReceiptSHA256 $ReceiptSHA256
    [IO.File]::AppendAllText($receipt,' ',$utf8)
    Reject-Receipt4 'changed release metadata' '*damaged Release.json*' $ReceiptSHA256
    Restore-ReceiptCopy4
    Reject-Receipt4 'a different mandatory signing identity' '*Unapproved Server publisher*' '' ('A'*40)
    [IO.File]::AppendAllText($listing,"`r`nunexpected")
    Reject-Receipt4 'a changed outer checksum list' '*ZIP digests*'
    Restore-ReceiptCopy4
    [IO.File]::AppendAllText($archive,'unexpected')
    Reject-Receipt4 'a changed ZIP' '*damaged Server.zip*'
    Restore-ReceiptCopy4
    $copyRecord=[IO.File]::ReadAllText($receipt)|ConvertFrom-Json
    $serverApp=$copyRecord.Applications|Where-Object Role -ceq Server
    $serverApp.PayloadSHA256='F'*64
    [IO.File]::WriteAllText($receipt,($copyRecord|ConvertTo-Json -Depth 6),$utf8)
    Reject-Receipt4 'an inconsistent payload' '*Unexpected launcher payload*'
    Restore-ReceiptCopy4
    foreach($case in 'duplicate','different','extra','missing'){
        $copyRecord=[IO.File]::ReadAllText($receipt)|ConvertFrom-Json
        $serverApp=$copyRecord.Applications|Where-Object Role -ceq Server
        $zip=[IO.Compression.ZipFile]::Open($archive,[IO.Compression.ZipArchiveMode]::Update)
        try {
            $item=$zip.Entries|Where-Object {$_.FullName.Replace('\','/') -ceq 'Server/Studio/README.md'}|Select-Object -First 1
            if (!$item){throw 'Missing test member.'}
            switch($case) {
                duplicate {$null=$zip.CreateEntry($item.FullName)}
                different {
                    $stream=$item.Open()
                    try {
                        $n=$stream.ReadByte()
                        if ($n -lt 0){throw 'No data in readme.'}
                        $stream.Position=0
                        $stream.WriteByte($n -bxor 1)
                    } finally {$stream.Dispose()}
                }
                extra {$null=$zip.CreateEntry('Server/Unexpected.txt')}
                missing {$item.Delete()}
            }
        } finally {$zip.Dispose()}
        # Give the fixture a consistent outer hash. The archive members must still
        # match the independent role manifest, even when the file length matches.
        $prior=$serverApp.ArchiveSHA256
        $serverApp.ArchiveSHA256=(Get-FileHash -LiteralPath $archive).Hash
        [IO.File]::WriteAllText($listing,[IO.File]::ReadAllText($listing).Replace($prior,$serverApp.ArchiveSHA256),[Text.Encoding]::ASCII)
        [IO.File]::WriteAllText($receipt,($copyRecord|ConvertTo-Json -Depth 6),$utf8)
        $cause=switch($case){different{'*Archive readback mismatch*'};missing{'*Incomplete release archive*'};default{'*Unexpected archive member*'}}
        Reject-Receipt4 "ZIP member $case" $cause
        Restore-ReceiptCopy4
    }
    # Give the copied Client an extra file with consistent file and manifest
    # hashes. The Intel directory must be checked before ZIP readback, even
    # for legacy packages that originally included PresentMon only on Server.
    $client="$copy\Client"
    $extra='Studio\PresentMon\Unexpected.ps1'
    $null=[IO.Directory]::CreateDirectory("$client\Studio\PresentMon")
    [IO.File]::WriteAllText("$client\$extra",'# Inert fixture',$utf8)
    $entry=(Get-FileHash -LiteralPath "$client\$extra").Hash+'  '+$extra
    $payload="$client\Payload.sha256"
    $manifest="$client\SHA256SUMS.txt"
    $copyRecord=[IO.File]::ReadAllText($receipt)|ConvertFrom-Json
    $clientApp=$copyRecord.Applications|Where-Object Role -ceq Client
    [IO.File]::AppendAllText($payload,$entry+[Environment]::NewLine,[Text.Encoding]::ASCII)
    $changed=(Get-FileHash -LiteralPath $payload).Hash
    $listingText=[IO.File]::ReadAllText($manifest).Replace($clientApp.PayloadSHA256,$changed)
    [IO.File]::WriteAllText($manifest,$listingText+$entry+[Environment]::NewLine,[Text.Encoding]::ASCII)
    $clientApp.PayloadSHA256=$changed
    $clientApp.ManifestSHA256=(Get-FileHash -LiteralPath $manifest).Hash
    [IO.File]::WriteAllText($receipt,($copyRecord|ConvertTo-Json -Depth 6),$utf8)
    Reject-Receipt4 'an unapproved file in Client PresentMon' '*Unexpected Client PresentMon contents*'
    $null=& $check -Release $src -ReceiptSHA256 $ReceiptSHA256
    'PASS original verified release is unchanged'
} finally {
    $d=Get-Item -LiteralPath $copy
    if ($d.Parent.FullName.TrimEnd('\') -ine $temp.TrimEnd('\') -or $d.Name -cnotmatch '^sdreceipt-[0-9a-f]{32}\z' -or
        ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid receipt fixture. Cleanup skipped.'}
    Remove-Item -LiteralPath $d.FullName -Recurse -Force
}
