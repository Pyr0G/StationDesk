#Requires -Version 5.1
# Offline fixtures only. Does not launch Chrome, inspect a local user profile or change the Windows image.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Chrome18.ps1"
function Assert-ChromeCase([bool]$Passed,[string]$Case) {
    if (!$Passed) {throw "Chrome fixture failed - $Case"}
    "PASS $Case"
}
function Assert-ChromeRejected([scriptblock]$Operation,[string]$Case) {
    $rejected=$false
    try {$null=& $Operation} catch {$rejected=$true}
    Assert-ChromeCase $rejected $Case
}
$root=[IO.Path]::GetFullPath($PSScriptRoot)
$folder='Chrome18-fixture-'+[guid]::NewGuid().ToString('N')
$mount=Join-Path $root $folder
$null=New-Item -ItemType Directory -Path $mount
try {
    $app="$mount\Program Files\Google\Chrome\Application"
    $prefs="$app\initial_preferences"
    $null=[IO.Directory]::CreateDirectory($app)
    [IO.File]::WriteAllText("$app\chrome.exe",'fixture')
    Assert-ChromeRejected {Set-ImageChrome18 -Mount $mount} 'missing offline Windows marker'
    $null=[IO.Directory]::CreateDirectory("$mount\Windows\System32\config")
    [IO.File]::WriteAllText("$mount\Windows\System32\config\SOFTWARE",'fixture')
    Assert-ChromeCase (Set-ImageChrome18 -Mount $mount) 'fresh first-run seed'
    $saved=Get-Content -LiteralPath $prefs -Raw -Encoding UTF8 | ConvertFrom-Json
    $url=Get-EventHome4
    Assert-ChromeCase ($url -cmatch '^https://' -and $url -ceq (Get-PlayerChromeSpec4)[0].Value) 'public HTTPS address matches application policy'
    Assert-ChromeCase ($saved.homepage -ceq $url -and $saved.homepage_is_newtabpage -is [bool] -and !$saved.homepage_is_newtabpage -and
        $saved.browser.show_home_button -is [bool] -and $saved.browser.show_home_button) 'custom Home and Home button'
    Assert-ChromeCase ($saved.first_run_tabs -is [array] -and $saved.first_run_tabs.Count -eq 1 -and $saved.first_run_tabs[0] -ceq $url -and
        $saved.session.restore_on_startup -eq 4 -and $saved.session.startup_urls -is [array] -and
        $saved.session.startup_urls.Count -eq 1 -and $saved.session.startup_urls[0] -ceq $url) 'one first-launch and normal startup address'
    $seed='{"variations_compressed_seed":"abc/DEF+123=","browser":{"show_home_button":false,"existing":1},"session":{"restore_on_startup":1,"startup_urls":["a","b"],"extra":null},"distribution":{"skip_first_run_ui":false},"custom":["x"],"Custom":42,"first_run_tabs":[]}'
    [IO.File]::WriteAllText($prefs,$seed)
    Assert-ChromeRejected {Test-ImageChrome18 -Mount $mount} 'read-only check catches drift'
    Assert-ChromeCase (Set-ImageChrome18 -Mount $mount) 'merge existing Chrome setup'
    $doc=Read-Chrome18Json ([IO.File]::ReadAllBytes($prefs))
    Assert-ChromeCase ($doc.SelectSingleNode('/root/variations_compressed_seed').InnerText -ceq 'abc/DEF+123=' -and
        $doc.SelectSingleNode('/root/browser/existing').InnerText -ceq '1' -and
        $doc.SelectSingleNode('/root/session/extra').GetAttribute('type') -ceq 'null' -and
        $doc.SelectSingleNode('/root/distribution/skip_first_run_ui').InnerText -ceq 'false' -and
        $doc.SelectSingleNode('/root/custom/item').InnerText -ceq 'x' -and $doc.SelectSingleNode('/root/Custom').InnerText -ceq '42') 'unrelated defaults preserved'
    $hash=(Get-FileHash -LiteralPath $prefs).Hash
    $null=Set-ImageChrome18 -Mount $mount
    Assert-ChromeCase ((Get-FileHash -LiteralPath $prefs).Hash -ceq $hash) 'repeat is byte stable'
    foreach ($role in 'User','Default') {
        $profile="$mount\Users\$role\AppData\Local\Google\Chrome\User Data"
        $null=[IO.Directory]::CreateDirectory($profile)
        [IO.File]::WriteAllText("$profile\First Run",'unchanged')
        Assert-ChromeRejected {Set-ImageChrome18 -Mount $mount} "$role first-run marker stops build"
        Assert-ChromeCase ([IO.File]::ReadAllText("$profile\First Run") -ceq 'unchanged' -and
            (Get-FileHash -LiteralPath $prefs).Hash -ceq $hash) "$role data and preferences unchanged"
        [IO.File]::Delete("$profile\First Run")
    }
    foreach ($bad in '{','[]','{"session":true}','{"session":{},"session":{}}') {
        [IO.File]::WriteAllText($prefs,$bad)
        Assert-ChromeRejected {Set-ImageChrome18 -Mount $mount} 'invalid Chrome defaults'
        Assert-ChromeCase ([IO.File]::ReadAllText($prefs) -ceq $bad) 'no overwrite on validation failure'
    }
} finally {
    $item=Get-Item -LiteralPath $mount -Force
    if ($item.FullName -cne [IO.Path]::Combine($root,$folder) -or $item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Unexpected Chrome fixture path. Cleanup skipped.'
    }
    Remove-Item -LiteralPath $item.FullName -Recurse -Force
}
