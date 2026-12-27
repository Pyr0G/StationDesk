#Requires -Version 5.1
# Sign only copies in a newly created package. The independently pinned
# Station Maintenance scripts in the Windows reference are never edited.
function Assert-SigningTimestamp4([uri]$Server) {
    # Certum's published RFC 3161 endpoint uses HTTP. The token must verify
    # cryptographically after signing. No arbitrary HTTP server is accepted.
    # https://web.sni.certum.pl/documents/manual_pl/instrukcja-aktywacji-i-podpisywania-PL-w-chmurze-1.0.pdf
    if (!$Server -or !$Server.IsAbsoluteUri -or $Server.UserInfo -or $Server.Fragment -or $Server.Query -or
        $Server.OriginalString -match '[\x00-\x20\\]' -or !$Server.Host -or
        ($Server.Scheme -cne 'https' -and $Server.OriginalString -cnotin 'http://time.certum.pl','http://time.certum.pl/')){
        throw 'Use an approved HTTPS RFC 3161 address without credentials or parameters, or the exact Certum timestamp address.'
    }
}
function Get-ApprovedPublisher4([string]$Thumbprint,[uri]$TimestampServer,[string]$SignToolPath) {
    $ErrorActionPreference='Stop'
    Assert-SigningTimestamp4 $TimestampServer
    if ($Thumbprint -cnotmatch '^[A-Fa-f0-9]{40}\z'){throw 'Supply the thumbprint of the approved certificate.'}
    if (!$SignToolPath -or $SignToolPath -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($SignToolPath) -ine $SignToolPath -or
        [IO.Path]::GetFileName($SignToolPath) -ine 'signtool.exe' -or ![IO.File]::Exists($SignToolPath)){
        throw 'Supply the full path of a Microsoft Windows SDK SignTool.exe.'
    }
    $tool=Get-AuthenticodeSignature -LiteralPath $SignToolPath
    if ($tool.Status -ne 'Valid' -or $tool.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)'){
        throw 'Check the Windows SDK SignTool publisher.'
    }
    $cert=Get-Item -LiteralPath "Cert:\CurrentUser\My\$Thumbprint"
    if (!$cert.HasPrivateKey -or $cert.Subject -eq $cert.Issuer -or $cert.NotBefore -gt (Get-Date) -or $cert.NotAfter -le (Get-Date) -or
        '1.3.6.1.5.5.7.3.3' -notin @($cert.EnhancedKeyUsageList|ForEach-Object {[string]$_.ObjectId})){
        throw 'Use a valid CA-issued code signing certificate with access to the matching private key.'
    }
    return @{Tool=$SignToolPath;Signer=$cert.Thumbprint;Timestamp=$TimestampServer.AbsoluteUri;ToolHash=(Get-FileHash -LiteralPath $SignToolPath).Hash}
}
function Add-PublisherSignature4([string]$File,$Publisher) {
    if ([IO.Path]::GetExtension($File) -notin '.ps1','.exe' -or ([IO.File]::GetAttributes($File) -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Unexpected signing target.'
    }
    if ((Get-FileHash -LiteralPath $Publisher.Tool).Hash -cne $Publisher.ToolHash){throw 'Signing tool changed during build.'}
    & $Publisher.Tool sign /q /sha1 $Publisher.Signer /s My /fd SHA256 /tr $Publisher.Timestamp /td SHA256 $File | Out-Host
    if ($LASTEXITCODE -ne 0){throw "Signing failed for $File."}
    $sig=Get-AuthenticodeSignature -LiteralPath $File
    if ($sig.Status -ne 'Valid' -or !$sig.TimeStamperCertificate -or $sig.SignerCertificate.Thumbprint -cne $Publisher.Signer){
        throw "Unverified signature, signer or timestamp for $File."
    }
    & $Publisher.Tool verify /q /pa /tw $File | Out-Host
    if ($LASTEXITCODE -ne 0){throw "SignTool did not verify the timestamped Authenticode signature on $File."}
}
function Set-StudioScriptSignatures4([string]$Folder,[string]$Role,$Publisher) {
    $ErrorActionPreference='Stop'
    $station="$Folder\Field\Station.ps1"
    if ($Role -eq 'Client'){
        $pins=[ordered]@{
            '12-Management.ps1'='40F6D57A20AEBD6C42336EB422866A0DC9007D13A12FF35CE6D77D4EDD739849'
            'Set-StationSshStartup.ps1'='90EA39AC1D9227053B99F725DB2E9411B127FEFE711A934D1ED0A93E40394723'
        }
        $text=[IO.File]::ReadAllText($station)
        foreach ($name in $pins.Keys){
            $file="$Folder\Station\$name"
            $pin=$pins[$name]
            if ((Get-FileHash -LiteralPath $file).Hash -cne $pin -or [regex]::Matches($text,$pin).Count -ne 1){
                throw 'Station helper changed before signing. Review its dependency pin.'
            }
        }
        $core="$Folder\Station\12-Management.ps1"
        $delay="$Folder\Station\Set-StationSshStartup.ps1"
        $corePin=$pins['12-Management.ps1']
        $delayPin=$pins['Set-StationSshStartup.ps1']
        $delayText=[IO.File]::ReadAllText($delay)
        if ([regex]::Matches($delayText,$corePin).Count -ne 1){throw 'Check the nested station verifier binding.'}
        if ($Publisher){
            # Startup checks the core, then the enrollment wrapper checks both.
            # Bind each dependency only after signing it. Keep the independent image pins.
            Add-PublisherSignature4 $core $Publisher
            $signedCore=(Get-FileHash -LiteralPath $core).Hash
            [IO.File]::WriteAllText($delay,$delayText.Replace($corePin,$signedCore),[Text.UTF8Encoding]::new($true))
            Add-PublisherSignature4 $delay $Publisher
            $signedDelay=(Get-FileHash -LiteralPath $delay).Hash
            $text=$text.Replace($corePin,$signedCore).Replace($delayPin,$signedDelay)
            [IO.File]::WriteAllText($station,$text,[Text.UTF8Encoding]::new($true))
        }
    }
    if (!$Publisher){return}
    foreach($script in Get-ChildItem -LiteralPath $Folder -File -Recurse -Filter '*.ps1'){
        if ($Role -eq 'Client' -and $script.DirectoryName -ieq "$Folder\Station" -and $script.Name -cin $pins.Keys){continue}
        Add-PublisherSignature4 $script.FullName $Publisher
    }
}
