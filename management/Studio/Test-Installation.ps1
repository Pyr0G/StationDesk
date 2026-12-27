#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Release,[Parameter(Mandatory)][string]$Previous,[switch]$ClientOnly)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Installation.ps1"
Add-Type -AssemblyName System.IO.Compression.FileSystem
$Release=(Resolve-Path -LiteralPath $Release).Path
$Previous=(Resolve-Path -LiteralPath $Previous).Path
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work=Join-Path $temp ('StationDesk.Setup.'+[guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $work){throw 'Temp directory collision.'}
$null=[IO.Directory]::CreateDirectory($work)
function Expect-Refusal([scriptblock]$Test,[string]$Message){
    $refused=$false
    try {$null=& $Test} catch {$refused=$true}
    if (!$refused){throw "Accepted $Message"}
    "PASS $role refused $Message"
}
function Get-TestBuild([string]$Folder){
    $app=(Get-Content -Raw -LiteralPath "$Folder\Release.json"|ConvertFrom-Json).Applications | Where-Object Role -ceq $role
    if ((Get-FileHash -LiteralPath "$Folder\$role.zip").Hash -cne $app.ArchiveSHA256){throw 'Package checksum mismatch.'}
    return $app.ManifestSHA256
}
try {
    $roles=if ($ClientOnly) {'Client'} else {'Server','Client'}
    foreach ($role in $roles){
        $other=if ($role -eq 'Client'){'Server'}else{'Client'}
        $base="$work\$role"
        $fresh="$base\New\$role"
        $old="$Previous\$role"
        $dest="$base\Installed"
        $desktop="$base\Desktop"
        $menu="$base\Start\StationDesk"
        $approved=Get-TestBuild $Release
        $prior=Get-TestBuild $Previous
        if ($approved -eq $prior){throw 'Use a distinct previous release.'}
        $null=Confirm-AppRelease4 $old $role $prior
        [IO.Compression.ZipFile]::ExtractToDirectory("$Release\$role.zip","$base\New")
        $files=Confirm-AppRelease4 $fresh $role $approved
        if ($files.Count -lt 12){throw 'Incomplete bundle.'}
        "PASS $role extracted ZIP and full inner manifest"
        Expect-Refusal {Confirm-AppRelease4 $fresh $role ('0'*64)} 'another manifest'
        Expect-Refusal {Confirm-AppRelease4 $fresh $other $approved} 'another role'
        [IO.File]::WriteAllText("$fresh\Extra.txt",'example')
        Expect-Refusal {Confirm-AppRelease4 $fresh $role $approved} 'an unexpected file'
        [IO.File]::Delete("$fresh\Extra.txt")
        $null=[IO.Directory]::CreateDirectory("$fresh\Unplanned")
        Expect-Refusal {Confirm-AppRelease4 $fresh $role $approved} 'an unexpected directory'
        [IO.Directory]::Delete("$fresh\Unplanned")
        $junction="$base\Linked"
        try {
            $null=New-Item -ItemType Junction -Path $junction -Target $fresh
            Expect-Refusal {Confirm-AppRelease4 $junction $role $approved} 'a directory junction'
        } finally {
            if ([IO.Directory]::Exists($junction) -and ([IO.File]::GetAttributes($junction) -band [IO.FileAttributes]::ReparsePoint)){
                [IO.Directory]::Delete($junction)
            }
        }
        $apply={Set-AppShortcuts4 $desktop $menu $dest $role}
        Expect-Refusal {Install-AppTree4 $fresh $dest $role $approved $apply -Repair} 'repair of a missing installation'
        $null=Install-AppTree4 $old $dest $role $prior $apply
        $null=Confirm-AppRelease4 $dest $role $prior
        if (@(Get-ChildItem -LiteralPath $base -Recurse -Filter *.lnk).Count -ne 3){throw 'Start or desktop link missing.'}
        if ($role -eq 'Client'){[IO.File]::WriteAllText("$dest\ImageVersion.txt",'Stage18-fixture')}
        [IO.File]::WriteAllText("$base\Event-local.txt",'keep this data')
        "PASS $role first isolated installation and three real shell links"
        $null=Install-AppTree4 $old $dest $role $prior $apply
        if (@(Get-ChildItem -LiteralPath $base -Filter 'Installed.previous-*').Count){throw 'Unnecessary upgrade.'}
        $links=@("$desktop\StationDesk $role.lnk","$menu\StationDesk $role.lnk","$menu\StationDesk $role Preview.lnk")
        # Give each original link a distinct icon. A new link with the same target is not an exact rollback.
        $originalLinks=@{}
        foreach ($link in $links) {
            $args4=if ($link.EndsWith(' Preview.lnk')){'--preview'}else{''}
            New-AppShortcut4 $link "$dest\StationDesk.$role.exe" $args4 $dest "$env:WINDIR\explorer.exe,0"
            $originalLinks[$link]=(Get-FileHash -LiteralPath $link).Hash
        }
        foreach ($locked in $links) {
            $pendingBefore=@(Get-ChildItem -LiteralPath $base -Directory -Filter 'Installed.pending-*'|ForEach-Object {$_.Name})
            $handle=[IO.File]::Open($locked,'Open','Read','Read')
            try {
                Expect-Refusal {Install-AppTree4 $fresh $dest $role $approved $apply} 'an upgrade with an in-use shortcut'
            } finally {$handle.Dispose()}
            $null=Confirm-AppRelease4 $dest $role $prior -Installed
            $reverted=@(Get-ChildItem -LiteralPath $base -Directory -Filter 'Installed.pending-*'|Where-Object {$_.Name -notin $pendingBefore})
            if ($reverted.Count -ne 1){throw 'The installer did not roll back a staged replacement.'}
            $null=Confirm-AppRelease4 $reverted[0].FullName $role $approved -Installed
            if (@(Get-ChildItem -LiteralPath $desktop,$menu -File -Force).Count -ne 3){throw 'Unexpected partial shortcut or temporary file.'}
            foreach ($link in $links){
                if ((Get-FileHash -LiteralPath $link).Hash -cne $originalLinks[$link]){throw 'An original shortcut changed after failed upgrade.'}
            }
        }
        "PASS $role exact rollback with each shortcut locked separately"
        $blocked="$menu\StationDesk $role Preview.lnk"
        New-AppShortcut4 $blocked "$env:WINDIR\explorer.exe" '' $env:WINDIR "$env:WINDIR\explorer.exe,0"
        $before=(Get-FileHash -LiteralPath $blocked).Hash
        Expect-Refusal {Install-AppTree4 $fresh $dest $role $approved $apply} 'shortcut collision'
        if ((Get-FileHash -LiteralPath $blocked).Hash -cne $before){throw 'Unrelated link replaced.'}
        [IO.File]::Delete($blocked)
        $null=Confirm-AppRelease4 $dest $role $prior -Installed
        "PASS $role original installation restored after shortcut failure"
        $null=Install-AppTree4 $fresh $dest $role $approved $apply
        $previousDirs=@(Get-ChildItem -LiteralPath $base -Directory -Filter 'Installed.previous-*')
        if ($previousDirs.Count -ne 1){throw 'Wrong backup count.'}
        $null=Confirm-AppRelease4 $previousDirs[0].FullName $role $prior -Installed
        $null=Confirm-AppRelease4 $dest $role $approved -Installed
        "PASS $role upgrade and retained rollback"
        $null=Install-AppTree4 $old $dest $role $prior $apply
        $null=Confirm-AppRelease4 $dest $role $prior -Installed
        $null=Install-AppTree4 $fresh $dest $role $approved $apply
        $null=Confirm-AppRelease4 $dest $role $approved -Installed
        if (@(Get-ChildItem -LiteralPath $desktop,$menu -File -Force).Count -ne 3){throw 'Unexpected shortcut count after restoration.'}
        "PASS $role rollback from the prior distribution and upgrade again"
        [IO.File]::AppendAllText("$dest\Studio\App.ps1",'# deliberate damage')
        Expect-Refusal {Confirm-AppRelease4 $dest $role $approved -Installed} 'tampered application'
        Expect-Refusal {Install-AppTree4 $old $dest $role $prior $apply -Repair} 'repair with a mismatched release'
        Expect-Refusal {Install-AppTree4 $fresh $dest $role $approved $apply} 'silent replacement of damaged files'
        $null=Install-AppTree4 $fresh $dest $role $approved $apply -Repair
        $null=Confirm-AppRelease4 $dest $role $approved -Installed
        [IO.File]::Delete("$dest\Preview.exe")
        Expect-Refusal {Confirm-AppRelease4 $dest $role $approved -Installed} 'a missing executable'
        $null=Install-AppTree4 $fresh $dest $role $approved $apply -Repair
        $null=Confirm-AppRelease4 $dest $role $approved -Installed
        if ($role -eq 'Client' -and [IO.File]::ReadAllText("$dest\ImageVersion.txt") -cne 'Stage18-fixture'){throw 'Lost image marker.'}
        if ([IO.File]::ReadAllText("$base\Event-local.txt") -cne 'keep this data'){throw 'Changed event data.'}
        "PASS $role exact-release repairs preserved external data and image state"
    }
} finally {
    $target=(Resolve-Path -LiteralPath $work).Path
    if ($target -ine $work -or [IO.Path]::GetDirectoryName($target) -ine $temp -or [IO.Path]::GetFileName($target) -cnotmatch '^StationDesk\.Setup\.[0-9a-f]{32}\z'){throw 'Unexpected setup test path.'}
    if (@(Get-ChildItem -LiteralPath $target -Recurse -Force -Attributes ReparsePoint).Count){throw 'Unexpected reparse point remaining after test.'}
    Remove-Item -LiteralPath $target -Recurse -Force
}
