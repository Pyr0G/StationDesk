# Native, offline help. Treat Markdown as plain text with a small styling
# vocabulary. No markup loading, shell handlers, links or web requests.
$guideTitles4=[ordered]@{
    'README.md'='Quick start';'Games.md'='Games';'Sensors.md'='Sensors'
    'Maintenance.md'='Servicing';'Transport.md'='Connections';'Packaging.md'='Install and repair'
}
function Get-GuideText4([string]$File){
    if (!$guideTitles4.Contains($File)){throw 'Unknown guide.'}
    $path=Join-Path $PSScriptRoot $File
    Assert-StudioGamePath $path
    if ([IO.FileInfo]::new($path).Length -gt 262144){throw 'Check the bundled guide.'}
    return [IO.File]::ReadAllText($path,[Text.UTF8Encoding]::new($false,$true))
}
function Set-GuideDocument4($State){
    $doc=[Windows.Documents.FlowDocument]::new()
    $doc.PagePadding='18,10,20,20';$doc.FontFamily='Segoe UI';$doc.FontSize=15;$doc.Foreground=$white
    $query=$State.Search.Text.Trim()
    $found=0
    foreach ($line in ($State.Raw -split '\r?\n')){
        if (!$line.Trim()){continue}
        $body=$line.Trim()
        $heading=$body.StartsWith('# ')
        $section=$body.StartsWith('## ')
        $code=$line.StartsWith('    ')
        if ($query -and !$heading -and $body.IndexOf($query,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
        if (!$heading){$found++}
        $p=[Windows.Documents.Paragraph]::new()
        $p.Margin='0,1,0,9';$p.LineHeight=23
        if ($heading -or $section){
            $body=$body.TrimStart('#',' ')
            $p.FontSize=if($heading){23}else{18};$p.FontWeight='SemiBold'
            $p.Foreground=if($heading){$white}else{$accent}
            $p.Margin='0,12,0,9';$p.LineHeight=30
        } elseif ($code){
            $p.FontFamily='Consolas';$p.FontSize=13;$p.Foreground='#D0BDFF';$p.Background='#241D2E'
        } elseif ($body.StartsWith('- ')){
            $body=[char]0x2022+'   '+$body.Substring(2)
            $p.Margin='15,1,0,9';$p.TextIndent=-15
        }
        foreach ($part in [regex]::Split($body,'(\*\*[^*\r\n]+\*\*|`[^`\r\n]+`)')){
            if (!$part){continue}
            $run=[Windows.Documents.Run]::new()
            if ($part.StartsWith('**') -and $part.Length -gt 4){
                $run.Text=$part.Substring(2,$part.Length-4);$run.FontWeight='SemiBold';$run.Foreground=$accent
            } elseif ($part.StartsWith('`') -and $part.EndsWith('`') -and $part.Length -gt 2){
                $run.Text=$part.Substring(1,$part.Length-2);$run.FontFamily='Consolas';$run.Foreground='#D4BEFF'
            }else{$run.Text=$part}
            $p.Inlines.Add($run)
        }
        $doc.Blocks.Add($p)
    }
    if ($query -and !$found){
        $p=[Windows.Documents.Paragraph]::new([Windows.Documents.Run]::new('No matching paragraphs. Clear the search or choose another guide.'))
        $doc.Blocks.Add($p)
    }
    $State.View.Document=$doc
    $State.View.ScrollToHome()
}
function Select-Guide4($State,[string]$File){
    $State.Raw=Get-GuideText4 $File
    $State.File=$File
    foreach ($key in $State.Buttons.Keys){
        $active=$key -eq $File
        $b=$State.Buttons[$key]
        $b.Foreground=if ($active){$accent}else{$muted}
        $b.Background=if ($active){'#402921'}else{'Transparent'}
        $b.BorderBrush=if ($active){'#78462B'}else{'Transparent'}
    }
    $State.Search.Text=''
    Set-GuideDocument4 $State
}
function New-GuideWindow4([string]$File) {
    $popup=[Windows.Window]::new()
    $popup.Title='StationDesk   /   Offline help'
    if ($w.IsVisible){$popup.Owner=$w}
    $popup.Background='#110F18';$popup.Foreground=$white;$popup.FontFamily='Segoe UI'
    $popup.Width=Get-DialogWidth4 940
    $popup.Height=[math]::Min(760.0,[Windows.SystemParameters]::WorkArea.Height-20)
    $popup.MinWidth=520;$popup.MinHeight=360
    $popup.WindowStartupLocation='CenterOwner'
    foreach ($key in $w.Resources.Keys){$popup.Resources[$key]=$w.Resources[$key]}
    $box=Panel $null dock '18,14,18,18';$popup.Content=$box
    $top=Panel $box stack '0,0,0,12'
    [Windows.Controls.DockPanel]::SetDock($top,'Top')
    $buttons=Panel $top wrap '0,0,0,6'
    $line=Panel $top dock
    Txt $line 'Find in guide' 13 $muted SemiBold '0,0,10,0'
    $clear=[Windows.Controls.Button]::new();$clear.Content='Clear';$clear.Margin='8,0,0,0'
    [Windows.Controls.DockPanel]::SetDock($clear,'Right');Put $line $clear
    $search=[Windows.Controls.TextBox]::new();$search.MaxLength=100;Put $line $search
    [Windows.Automation.AutomationProperties]::SetName($search,'Find in guide')
    $view=[Windows.Controls.RichTextBox]::new();$view.IsReadOnly=$true;$view.IsDocumentEnabled=$false
    $view.Background='#191620';$view.BorderBrush='#393440';$view.VerticalScrollBarVisibility='Auto'
    [Windows.Automation.AutomationProperties]::SetName($view,'Offline guide text')
    Put $box $view
    $state=@{View=$view;Search=$search;Buttons=@{}}
    $popup.Tag=$state;$search.Tag=$state;$clear.Tag=$search
    foreach ($key in $guideTitles4.Keys){
        $b=[Windows.Controls.Button]::new();$b.Content=$guideTitles4[$key];$b.Tag=@{File=$key;State=$state}
        $b.Add_Click({param($source,$evt) Select-Guide4 $source.Tag.State $source.Tag.File})
        $state.Buttons[$key]=$b;Put $buttons $b
    }
    $clear.Add_Click({param($source,$evt) $source.Tag.Text='';$null=$source.Tag.Focus()})
    $search.Add_TextChanged({param($source,$evt) Set-GuideDocument4 $source.Tag})
    $popup.Add_PreviewKeyDown({
        param($sender,$eventArgs)
        if ($eventArgs.Key -eq 'Escape'){$eventArgs.Handled=$true;$sender.Close()}
        elseif ($eventArgs.Key -eq 'F' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control'){
            $eventArgs.Handled=$true;$null=$sender.Tag.Search.Focus();$sender.Tag.Search.SelectAll()
        }
    })
    Select-Guide4 $state $File
    return $popup
}
function Show-Guide([string]$File='README.md'){
    $helpWindow=New-GuideWindow4 $File
    [void]$helpWindow.ShowDialog()
}
