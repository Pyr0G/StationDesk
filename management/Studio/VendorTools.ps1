# A vendor workflow is always assisted. Only the local operator can start a
# reviewed installer. These helpers never execute downloaded or uploaded bytes.
function Get-InstallerSpec4([string]$Tool) {
    # Keep the observed Adrenalin signer and the earlier full publisher spelling. Match product families separately.
    $amdPublishers=@('Advanced Micro Devices, Inc.','Advanced Micro Devices')
    switch -CaseSensitive ($Tool){
        'NVIDIA App' {return @{Id='NVIDIA';Signer='NVIDIA Corporation';Product='\bNVIDIA\s+App\b'}}
        'AMD Software Adrenalin' {return @{Id='AMD';Signer=$amdPublishers;Product='\b(?:AMD Software|AMD Radeon|Adrenalin)\b'}}
        'AMD chipset' {return @{Id='Chipset';Signer=$amdPublishers;Product='\bAMD Chipset\b'}}
        'Intel Driver & Support Assistant' {return @{Id='Intel';Signer='Intel Corporation';Product='\bIntel\s*(?:\u00AE|[(]R[)])?\s*Driver\s*(?:&|and)\s*Support Assistant\b'}}
        default {throw 'Use a supported installer for the detected hardware.'}
    }
}
function Test-VendorIdentity4([string]$Tool,[string]$Signer,[string]$Product,[string]$Version){
    $spec=Get-InstallerSpec4 $Tool
    $trusted=$false
    foreach($name in $spec.Signer){
        if ([string]::Equals($Signer,$name,[StringComparison]::Ordinal)){$trusted=$true;break}
    }
    if (!$trusted -or $Product -notmatch $spec.Product -or $Product -match 'BIOS|UEFI|firmware|flash tool|[\x00-\x1f]' -or
        ($spec.Id -eq 'AMD' -and $Product -match '\bChipset\b') -or
        ($spec.Id -eq 'Chipset' -and $Product -match '\b(?:Radeon|Adrenalin)\b') -or
        $Version -cnotmatch '^[0-9][0-9A-Za-z._ +()-]{0,62}\z'){
        throw 'Publisher, installer name or version did not match. Review the official vendor package locally.'
    }
}
function Confirm-VendorInstaller4([string]$Tool,[string]$Path,[string]$Hash) {
    $ErrorActionPreference='Stop'
    $spec=Get-InstallerSpec4 $Tool
    Assert-StudioGamePath $Path
    if ($Hash -cnotmatch '^[A-F0-9]{64}\z' -or [IO.Path]::GetExtension($Path) -ine '.exe' -or
        [IO.FileInfo]::new($Path).Length -gt 2GB -or (Get-FileHash -LiteralPath $Path).Hash -cne $Hash){
        throw 'Check the vendor installer against its independently approved SHA-256.'
    }
    $sig=Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid' -or !$sig.SignerCertificate){throw 'Windows could not verify the vendor installer.'}
    $name=$sig.SignerCertificate.GetNameInfo('SimpleName',$false)
    $info=[Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    $product="$($info.ProductName) $($info.FileDescription) $($info.OriginalFilename)"
    $version=if ($info.ProductVersion){$info.ProductVersion}else{$info.FileVersion}
    Test-VendorIdentity4 $Tool $name $product $version
    return [pscustomobject]@{Tool=$Tool;Id=$spec.Id;Publisher=$name;Version=$version;Hash=$Hash;Path=$Path}
}
function Copy-VendorInstaller4([string]$Tool,[string]$Path,[string]$Hash,[string]$Destination) {
    $ErrorActionPreference='Stop'
    $row=Confirm-VendorInstaller4 $Tool $Path $Hash
    Assert-StudioGamePath $Destination -Folder
    $final="$Destination\$($row.Id)-Installer.exe"
    Assert-StudioGamePath $final -MissingOK
    $partial="$Destination\Checking-$([guid]::NewGuid().ToString('N')).part"
    [IO.File]::Copy($Path,$partial,$false)
    if ((Get-FileHash -LiteralPath $partial).Hash -cne $Hash){throw 'Vendor installer changed during staging.'}
    [IO.File]::Move($partial,$final)
    return Confirm-VendorInstaller4 $Tool $final $Hash
}
function Get-ImageVendorPin4([string]$Tool) {
    $spec=Get-InstallerSpec4 $Tool
    $parent=[IO.Path]::GetDirectoryName($PSScriptRoot)
    $key="Studio\Vendors\$($spec.Id)-Installer.exe"
    $file=Join-Path $parent $key
    if (![IO.File]::Exists($file)){return}
    $manifest="$parent\Payload.sha256"
    Assert-StudioGamePath $manifest
    if ([IO.FileInfo]::new($manifest).Length -gt 262144){throw 'Invalid installer manifest.'}
    $lines=@([IO.File]::ReadAllLines($manifest)|Where-Object {$_.EndsWith("  $key",[StringComparison]::Ordinal)})
    if ($lines.Count -ne 1 -or $lines[0].Length -ne $key.Length+66 -or $lines[0] -cnotmatch '^([A-F0-9]{64})  '){throw 'No approved embedded installer.'}
    return @{File=$file;Hash=$Matches[1]}
}
function Request-VendorPackage4([string]$Tool) {
    if ($ui.Demo -or (Busy4) -or (!$ui.Server -and !$ui.Admin)){throw 'Use the management server or physical station administrator tools.'}
    $null=Get-InstallerSpec4 $Tool
    $record=$ui.Servicing[(Get-MaintenanceKey4 (Get-Seat4 $ui.Focus))]
    if (!$record.Hardware.Ok -or !@($record.Hardware.Rows|Where-Object {$_.Status -eq 'Vendor' -and $_.Name -ceq $Tool}).Count){
        throw 'Confirm the detected hardware before selecting a vendor tool.'
    }
    $embedded=if (!$ui.Server){Get-ImageVendorPin4 $Tool}
    if ($embedded){
        $path=$embedded.File;$hash=$embedded.Hash
    } else {
        $hash=(FieldText vendorHash).ToUpperInvariant()
        if ($hash -cnotmatch '^[0-9A-F]{64}\z'){throw 'Enter the independently approved installer SHA-256.'}
        $path=Select-PublicFile4 'Official installer|*.exe'
        if (!$path){return}
    }
    if ($ui.Server){
        $target=ChoosePath
        if (!$target){return}
        $message="Prepare $Tool in the selected folder. Confirm you have permission to supply this installer for the event. A signature and SHA-256 check will run before the copy. No installation will run.`r`n`r`n$target`r`n$hash"
        if (!(CheckPrompt 'Prepare vendor installer' $message)){return}
        Run-Job4 VendorPackage @{Tool=$Tool;Path=$path;Hash=$hash;Root=$target}
    } else {
        if (!(CheckPrompt 'Check vendor installer' "Verify $Tool and the detected hardware on $($ui.Focus). Review the file locally before running setup.`r`n`r`n$hash")){return}
        Run-Job4 VendorPackage @{Tool=$Tool;Path=$path;Hash=$hash;Embedded=[bool]$embedded}
    }
    Notice 'Checking installer identity, publisher and SHA-256.' $accent
}
function Draw-VendorTools4($Parent,$Rows){
    $vendors=@($Rows|Where-Object Status -eq Vendor)
    if (!$vendors.Count){return}
    $panel=Card $Parent 'Vendor tools' 'Only detected families are shown. Check the exact model and license first. Setup and updates require local action.'
    Entry $panel vendorHash 'Approved installer SHA-256 for a local file' $ui.VendorHash 0 64
    $ui.Fields.vendorHash.Add_TextChanged({$ui.VendorHash=FieldText vendorHash})
    foreach ($row in $vendors){
        $name=$row.Name
        $null=Get-InstallerSpec4 $name
        $vendor=($name -split ' ')[0]
        Rule $panel
        Txt $panel $name 14 $white SemiBold
        $tools=Panel $panel wrap '0,8,0,0'
        Btn $tools 'Copy support link' service4 @{Key=(Get-MaintenanceKey4 (Get-Seat4 $ui.Focus));Action='Vendor';Vendor=$name} tiny
        if ($ui.Server){
            Btn $tools 'Prepare installer' vendorPackage $name
            if ($name -ne 'AMD chipset'){Btn $tools "Open installed tool on $($ui.Focus)" vendor4 $vendor}
        } elseif ($ui.Admin){
            $embedded=Get-ImageVendorPin4 $name
            Btn $tools $(if($embedded){'Check included installer'}else{'Check local installer'}) vendorPackage $name
        }
    }
}
