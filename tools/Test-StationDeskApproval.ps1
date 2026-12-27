#Requires -Version 5.1
<#
.SYNOPSIS
Test the six release entry points once with --verify under the current Windows policy.
.DESCRIPTION
Use a trusted local copy of this project and a separately verified release receipt.
This check never starts a live dashboard, performs setup, requests elevation or changes policy.
An integrity pass is not approval for distribution or evidence of normal window operation.
The optional report is new, contains no machine, account or directory names, and records each failure.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Release,
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$ReceiptSHA256,
    [ValidatePattern('^[0-9A-Fa-f]{40}\z')][string]$RequiredPublisher,
    [string]$Report)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Use 64-bit Windows PowerShell 5.1.'}
if ([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
    throw 'Test under the intended standard account.'
}
$root=(Resolve-Path -LiteralPath $Release).Path.TrimEnd('\')
if ($root -notmatch '^[A-Za-z]:\\' -or [IO.DriveInfo]::new($root[0]).DriveType -ne 'Fixed'){throw 'Use a trusted local release.'}
$verify=@{Release=$root;ReceiptSHA256=$ReceiptSHA256}
if ($RequiredPublisher){$verify.RequiredPublisher=$RequiredPublisher}
$verified=@(& "$PSScriptRoot\Test-StudioRelease.ps1" @verify)
if ($verified.Count -ne 2){throw 'Expected two verified archives.'}
if ($Report){
    if ($Report -notmatch '^[A-Za-z]:\\' -or $Report.Substring(2).Contains(':') -or
        [IO.Path]::GetFullPath($Report) -ine $Report -or [IO.DriveInfo]::new($Report[0]).DriveType -ne 'Fixed' -or
        $Report.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -or $Report -notmatch '\.json\z' -or (Test-Path -LiteralPath $Report)){
        throw 'Use a new local JSON path outside the release.'
    }
    $dir=[IO.Path]::GetDirectoryName($Report)
    while($dir){
        if ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint){throw 'Use a report folder without links.'}
        $dir=[IO.Path]::GetDirectoryName($dir)
    }
}
$start=[datetime]::UtcNow
$policy=Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name VerifiedAndReputablePolicyState -ErrorAction SilentlyContinue
$rows=@(foreach($app in $verified){
    $role=$app.Role
    $folder="$root\$role"
    $list=[IO.File]::ReadAllLines("$folder\SHA256SUMS.txt")
    foreach ($name in "StationDesk.$role.exe",'Install.exe','Preview.exe'){
        $path=Join-Path $folder $name
        $hash=(Get-FileHash -LiteralPath $path).Hash
        if ($list -cnotcontains ($hash+'  '+$name) -or (Get-FileHash -LiteralPath "$folder\SHA256SUMS.txt").Hash -cne $app.Manifest){throw 'Launcher changed.'}
        $sign=Get-AuthenticodeSignature -LiteralPath $path
        if ($app.PublisherSigned){
            if($sign.Status -ne 'Valid' -or !$RequiredPublisher -or $sign.SignerCertificate.Thumbprint -ine $RequiredPublisher){throw 'Publisher mismatch.'}
        } elseif ($sign.Status -ne 'NotSigned' -or $RequiredPublisher){throw 'Check the unsigned candidate.'}
        $p=$null;$exitCode=$null;$reason=$null
        try{
            $p=Start-Process -FilePath $path -ArgumentList '--verify' -WorkingDirectory $folder -PassThru -WindowStyle Hidden
            if ($p.WaitForExit(45000)){$exitCode=$p.ExitCode}else{$reason='Timed out'}
        }catch{$reason='Launch refused'}
        finally{if($p){$p.Dispose()}}
        if ((Get-FileHash -LiteralPath $path).Hash -cne $hash){throw 'Executable changed during verification.'}
        if (!$reason){$reason=if ($exitCode -eq 0){'Integrity passed'}else{'Integrity failed'}}
        [pscustomobject][ordered]@{Role=$role;File=$name;SHA256=$hash;Signature=[string]$sign.Status;Result=$reason;ExitCode=$exitCode;CodeIntegrity=@()}
    }
})
if (@($rows|Where-Object Result -eq 'Launch refused').Count){
    Start-Sleep -Seconds 2
    $events=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-CodeIntegrity/Operational';ID=3077,3033;StartTime=$start.ToLocalTime()} -ErrorAction SilentlyContinue)
    foreach ($row in $rows|Where-Object Result -eq 'Launch refused'){
        $suffix=$root.Substring(2)+'\'+$row.Role+'\'+$row.File
        foreach($item in $events){
            $event=[xml]$item.ToXml()
            $matchesFile=@($event.Event.EventData.Data|Where-Object {
                $_.Name -ceq 'File Name' -and ([string]$_.'#text').EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)})
            if ($matchesFile.Count -and $item.Id -notin $row.CodeIntegrity){$row.CodeIntegrity+=[int]$item.Id}
        }
        if ($row.CodeIntegrity -contains 3077){$row.Result='Blocked by Windows'}
    }
}
$null=& "$PSScriptRoot\Test-StudioRelease.ps1" @verify
$good=($rows.Count -eq 6 -and !@($rows|Where-Object Result -ne 'Integrity passed').Count)
$result=[pscustomobject][ordered]@{Schema='StationDesk.WindowsChecks.1';StartUTC=$start.ToString('o');FinishUTC=[datetime]::UtcNow.ToString('o')
    ReceiptSHA256=$ReceiptSHA256.ToUpperInvariant();ApplicationControlState=$policy;Passed=$good;Files=$rows}
if ($Report){
    $fs=[IO.File]::Open($Report,'CreateNew','Write','None')
    try{
        $bytes=[Text.Encoding]::UTF8.GetBytes(($result|ConvertTo-Json -Depth 6)+[Environment]::NewLine)
        $fs.Write($bytes,0,$bytes.Length)
    }finally{$fs.Dispose()}
}
$rows
if (!$good){throw 'One or more launchers failed. Keep the release on hold and review the Windows results.'}
