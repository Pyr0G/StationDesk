# All controls are native WPF. Avoid binding UI work to background runspaces.
$white='#F8F6FB';$muted='#B1AABD';$dim='#91899F';$accent='#FFAE71';$good='#62DFAC';$bad='#FE798B';$violet='#C79AFF'
function Put($parent,$child) { [void]$parent.Children.Add($child) }
function Panel($parent,[string]$type='stack',[string]$margin='0') {
    $panel=switch ($type) {
        'wrap' {[Windows.Controls.WrapPanel]::new()}
        'dock' {[Windows.Controls.DockPanel]::new()}
        'line' {$o=[Windows.Controls.StackPanel]::new();$o.Orientation='Horizontal';$o}
        default {[Windows.Controls.StackPanel]::new()}
    }
    $panel.Margin=$margin
    if($parent){Put $parent $panel}
    return $panel
}
function Tiles($parent,$columns,$margin='0,0,-12,0') {
    $o=[Windows.Controls.Primitives.UniformGrid]::new()
    $o.Columns=$columns;$o.Margin=$margin;Put $parent $o;return $o
}
function Box($parent,$padding='18,15',$background='#E51A1721',$margin='0,0,12,12',$edge='#342E3D') {
    $b=[Windows.Controls.Border]::new()
    $b.Padding=$padding;$b.Background=$background;$b.Margin=$margin;$b.BorderBrush=$edge;$b.BorderThickness='1';$b.CornerRadius='13'
    $p=Panel $null;$b.Child=$p;Put $parent $b;return $p
}
function Card($parent,$title,$desc='') {
    $p=Box $parent '19,16' '#EE191620' '0,0,0,14'
    Txt $p $title 17 $white 'SemiBold' '0,0,0,7'
    if ($desc) {Txt $p $desc 13 $muted 'Normal' '0,0,0,13'}
    return $p
}
function Txt($parent,[string]$value,$size=14,$color=$white,$weight='Normal',$margin='0',$mono=$false) {
    $x=[Windows.Controls.TextBlock]::new();$x.Text=$value;$x.Foreground=$color
    $x.FontSize=$size;$x.FontWeight=$weight;$x.Margin=$margin;$x.TextWrapping='Wrap'
    if ($mono) {$x.FontFamily='Consolas'}
    $x.VerticalAlignment='Center';Put $parent $x
}
function Pair($parent,$left,$right,$color=$white,$size=13,$margin='0,3') {
    $p=Panel $parent dock $margin
    Txt $p $right $size $color 'SemiBold'
    [Windows.Controls.DockPanel]::SetDock($p.Children[0],'Right')
    Txt $p $left $size $muted 'Normal' '0,0,8,0'
}
function CommandButton($title,$cmd,$arg,$kind='normal') {
    $b=[Windows.Controls.Button]::new()
    $b.Content=$title;$b.Tag=@{Key=$cmd;Data=$arg}
    [Windows.Automation.AutomationProperties]::SetName($b, [string]$title)
    switch($kind){
      'primary' {$b.Background=$w.Resources['Sun'];$b.Foreground='#23141B';$b.BorderBrush='#FFBA84'}
      'danger' {$b.Background='#3B1A29';$b.Foreground='#FF91A2';$b.BorderBrush='#773345'}
      'ghost' {$b.Background='Transparent';$b.Foreground=$muted;$b.BorderBrush='Transparent'}
      'selected' {$b.Background='#402921';$b.Foreground=$accent;$b.BorderBrush='#78462B'}
      'tiny' {$b.Padding='9,5';$b.FontSize=12}
    }
    $b.Add_Click({
        param($sender,$eventArgs)
        try {Dispatch $sender.Tag.Key $sender.Tag.Data}
        catch {Notice $_.Exception.Message $bad;Log-Action 'Error' $_.Exception.Message}
    })
    return $b
}
function Btn($parent,$title,$cmd,$arg=$null,$kind='normal') { Put $parent (CommandButton $title $cmd $arg $kind) }
function Entry($parent,$key,$label,$value='',$width=0,[int]$limit=450) {
    if($label){Txt $parent $label 12 $muted 'SemiBold' '0,3,0,6'}
    $x=[Windows.Controls.TextBox]::new();$x.Text=[string]$value;$x.MaxLength=$limit
    $x.Tag=[string]$value
    if ($label){[Windows.Automation.AutomationProperties]::SetName($x,[string]$label)}
    if($width){$x.Width=$width};$x.MinHeight=36
    $ui.Fields[$key]=$x;Put $parent $x
}
function FieldText($key) { if($ui.Fields[$key]) {return $ui.Fields[$key].Text.Trim()};return '' }
function Rule($parent) {
    $b=[Windows.Controls.Border]::new();$b.Background='#352E40';$b.Height=1;$b.Margin='0,12';Put $parent $b
}
function Format-ChartValue4($key,$value) {
    if ($null -eq $value){return 'No sample'}
    if ($key -eq 'PingMs' -and $value -eq 0){return '<1 ms'}
    $unit=if ($key -in 'CpuTempC','TempC'){' '+[char]176+'C'}else{$metrics[$key][1]}
    return ([double]$value).ToString('G',[Globalization.CultureInfo]::CurrentCulture)+$unit
}
function Show-ChartPoint4($canvas,[double]$x) {
    # GetPosition(canvas) already reverses the Viewbox and desktop DPI transforms.
    # Snap to the closest slot, including missed polls, without interpolating.
    $state=$canvas.Tag
    $last=$state.Values.Count-1
    $index=[int][Math]::Round([Math]::Min(1.0,[Math]::Max(0.0,($x-4)/432.0))*$last)
    if ($state.Index -eq $index){return}
    $state.Index=$index
    $xx=if ($last){4+432.0*$index/$last}else{436}
    $state.Guide.X1=$xx;$state.Guide.X2=$xx;$state.Guide.Visibility='Visible'
    $value=$state.Values[$index]
    if ($null -eq $value){$state.Marker.Visibility='Collapsed'}
    else {
        $state.Marker.Data.Center=[Windows.Point]::new($xx,$state.Y[$index])
        $state.Marker.Visibility='Visible'
    }
    $canvas.ToolTip.Content="$($state.Title)    $($state.Times[$index])    $(Format-ChartValue4 $state.Key $value)"
}
function Chart($parent,$values,$color,$height=76,$station='',$key='',[bool]$current=$true) {
    $cv=[Windows.Controls.Canvas]::new();$cv.Height=$height;$cv.Width=440;$cv.ClipToBounds=$true
    $bounds=$values | Where-Object {$null -ne $_} | Measure-Object -Minimum -Maximum
    if (!$bounds.Count){return}
    $min=[double]$bounds.Minimum;$max=[double]$bounds.Maximum
    $range=$max-$min
    $y=[double[]]::new($values.Count)
    $shade=[Windows.Media.LinearGradientBrush]::new()
    $shade.StartPoint='0,0';$shade.EndPoint='0,1'
    $tint=[Windows.Media.Color]$color
    foreach($stop in @(@(102,0.0),@(43,0.55),@(0,1.0))){
        $tint.A=$stop[0]
        $shade.GradientStops.Add([Windows.Media.GradientStop]::new($tint,$stop[1]))
    }
    $shade.Freeze()
    if ($height -gt 40) {
        foreach ($offset in 0.1,0.5,0.9) {
            $r=[Windows.Shapes.Line]::new();$r.X1=0;$r.X2=440;$r.Y1=$offset*$height;$r.Y2=$r.Y1;$r.Stroke='#312C3B';Put $cv $r
        }
    }
    $trace=$null
    for ($i=0;$i -lt $values.Count;$i++){
        if($null -eq $values[$i]) {$trace=$null;continue}
        if(!$trace){
            $trace=[Windows.Shapes.Polyline]::new();$trace.Stroke=$color;$trace.StrokeThickness=2.7;$trace.StrokeLineJoin='Round'
            Put $cv $trace
        }
        $xx=if ($values.Count -gt 1){4+432.0*$i/($values.Count-1)}else{436}
        $yy=if ($range -gt 0){$height*(0.86-0.72*([double]$values[$i]-$min)/$range)}else{$height/2.0}
        $y[$i]=$yy
        $trace.Points.Add([Windows.Point]::new($xx,$yy))
        # Close each contiguous run independently. A missing sample stays empty.
        $end=$i -eq $values.Count-1 -or $null -eq $values[$i+1]
        if ($end -and $trace.Points.Count -gt 1){
            $area=[Windows.Shapes.Polygon]::new();$area.Fill=$shade
            $area.Points=$trace.Points.Clone()
            $area.Points.Add([Windows.Point]::new($xx,$height))
            $area.Points.Add([Windows.Point]::new($trace.Points[0].X,$height))
            [Windows.Controls.Panel]::SetZIndex($area,-1)
            Put $cv $area
        }
        # A lone point has no line segment. Keep a smaller dot when it moves
        # into history so a valid reading between two gaps is still visible.
        $latest=$current -and $i -eq $values.Count-1
        if ($latest -or ($trace.Points.Count -eq 1 -and $end)) {
            $radius=if($latest){3.5}else{2.6}
            $pt=[Windows.Shapes.Ellipse]::new();$pt.Height=$pt.Width=2*$radius;$pt.Fill=$color
            $pt.Tag=if($latest){'Latest'}else{'Isolated'}
            [Windows.Controls.Canvas]::SetLeft($pt,$xx-$radius)
            [Windows.Controls.Canvas]::SetTop($pt,$yy-$radius)
            Put $cv $pt
        }
    }
    $v=[Windows.Controls.Viewbox]::new();$v.Child=$cv;$v.Height=$height;$v.Stretch='Fill';Put $parent $v
    if (!$key){return}
    $font=if($height -lt 40){11}else{12}
    Pair $parent "Min $(Format-ChartValue4 $key $min)" "Max $(Format-ChartValue4 $key $max)" $muted $font
    # Keep the times with this rendering. A later poll can move the queue forward.
    $points=$ui.History[$station].ToArray()
    $times=@(for ($i=$points.Count-$values.Count;$i -lt $points.Count;$i++){$points[$i].At})
    $guide=[Windows.Shapes.Line]::new();$guide.Y2=$height;$guide.Stroke=$color
    $guide.Opacity=0.7;$guide.StrokeDashArray='3,2';$guide.Visibility='Collapsed'
    $marker=[Windows.Shapes.Path]::new()
    $marker.Data=[Windows.Media.EllipseGeometry]::new([Windows.Point]::new(0,0),3.2,3.2)
    $marker.Fill='#191620';$marker.Stroke=$color;$marker.StrokeThickness=1.6;$marker.Visibility='Collapsed'
    $guide.IsHitTestVisible=$false;$marker.IsHitTestVisible=$false
    Put $cv $guide;Put $cv $marker
    $title=$metrics[$key][0]
    if (!$current){$title+=' (history)'}
    $cv.Tag=[pscustomobject]@{Values=$values;Times=$times;Y=$y;Title=$title;Key=$key;Guide=$guide;Marker=$marker;Index=-1}
    $tip=[Windows.Controls.ToolTip]::new();$tip.Placement='Top';$tip.Background='#231F2C'
    $tip.BorderBrush=$color;$tip.Foreground=$white;$tip.Padding='10,6';$tip.FontSize=13
    $cv.Background='Transparent';$cv.ToolTip=$tip
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($cv,0)
    [Windows.Controls.ToolTipService]::SetShowDuration($cv,60000)
    $track={param($sender,$eventArgs) Show-ChartPoint4 $sender ($eventArgs.GetPosition($sender).X)}
    $cv.Add_MouseEnter($track);$cv.Add_MouseMove($track)
    $cv.Add_MouseLeave({
        param($sender,$eventArgs)
        $sender.Tag.Guide.Visibility='Collapsed';$sender.Tag.Marker.Visibility='Collapsed';$sender.Tag.Index=-1
    })
}
function Notice([string]$text,$color=$muted,[string]$Reading='') {
    # Any later warning or action result supersedes the pending read notice.
    $ui.NoticeRead=$Reading
    $text=($text -replace '(?i)\blaptop\b','management server') -replace '[\r\n]+',' '
    $ui.Notice.Text=$text;$ui.Notice.ToolTip=$text;$ui.Notice.Foreground=$color
}
function Get-DialogWidth4([double]$Preferred) {
    return [math]::Min($Preferred,[Windows.SystemParameters]::WorkArea.Width-20)
}
function Add-DialogButtons4($Dialog,$Parent,[string]$Label='Confirm',$InitialFocus=$null,[scriptblock]$Submit=$null) {
    $buttons=Panel $Parent wrap '0,12,0,0'
    $cancel=[Windows.Controls.Button]::new();$cancel.Content='Cancel';$cancel.IsCancel=$true;Put $buttons $cancel
    $ok=[Windows.Controls.Button]::new();$ok.Content=$Label;$ok.IsDefault=$true
    $ok.Background=$w.Resources['Sun'];$ok.Foreground='#15121D';Put $buttons $ok
    if ($Submit){$ok.Add_Click($Submit)}
    else {$ok.Add_Click({param($sender,$eventArgs) [Windows.Window]::GetWindow($sender).DialogResult=$true})}
    if (!$InitialFocus){$InitialFocus=$ok}
    [Windows.Input.FocusManager]::SetFocusedElement($Dialog,$InitialFocus)
    # Holding Enter on the originating command must not also approve its warning.
    $Dialog.Add_PreviewKeyDown({
        param($sender,$eventArgs)
        if ($eventArgs.Key -eq [Windows.Input.Key]::Return -and $eventArgs.IsRepeat){$eventArgs.Handled=$true}
    })
}
function CheckPrompt($label,$message) {
    $dlg=[Windows.Window]::new();$dlg.Title=$label;$dlg.Owner=$w;$dlg.WindowStartupLocation='CenterOwner'
    $dlg.Width=Get-DialogWidth4 545;$dlg.SizeToContent='Height';$dlg.ResizeMode='NoResize';$dlg.Background='#15121D';$dlg.Foreground=$white
    foreach ($key in $w.Resources.Keys) {$dlg.Resources[$key]=$w.Resources[$key]}
    $dlg.MaxHeight=[Windows.SystemParameters]::WorkArea.Height-20
    $scroll=[Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility='Auto';$scroll.HorizontalScrollBarVisibility='Disabled'
    $p=Panel $null stack '23';$scroll.Content=$p;$dlg.Content=$scroll
    Txt $p $label 21 $white 'SemiBold' '0,0,0,10'
    $review=[Windows.Controls.ScrollViewer]::new()
    $review.VerticalScrollBarVisibility='Auto';$review.HorizontalScrollBarVisibility='Disabled'
    $review.MaxHeight=[math]::Max(95.0,[math]::Min(430.0,[Windows.SystemParameters]::WorkArea.Height-290))
    $content=Panel $null
    Txt $content $message 14 $muted 'Normal' '0,0,8,15'
    $review.Content=$content
    Put $p $review
    Add-DialogButtons4 $dlg $p
    return $dlg.ShowDialog() -eq $true
}
function ChoosePath([bool]$file=$false) {
    if ($file) {
        $d=[Microsoft.Win32.OpenFileDialog]::new();$d.Filter='Station identity|PC-*.json'
        if($d.ShowDialog($w)) {return $d.FileName}
    } else {
        $d=[Windows.Forms.FolderBrowserDialog]::new();$d.Description='Choose a trusted local or USB folder'
        try {if($d.ShowDialog() -eq 'OK'){return $d.SelectedPath}}finally{$d.Dispose()}
    }
    return ''
}
