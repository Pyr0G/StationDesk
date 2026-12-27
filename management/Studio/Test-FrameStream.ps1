#Requires -Version 5.1
# Synthetic byte streams only. No PresentMon, scheduled task or game required.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\FrameStream.ps1"

function Assert-TestFrameStream4([bool]$Pass,[string]$Label) {
    if (!$Pass) {throw "Frame stream failure: $Label"}
}
function Send-TestFrameStream4([IO.Stream]$Pipe,[string]$Text) {
    $data=[Text.Encoding]::ASCII.GetBytes($Text)
    $Pipe.Write($data,0,$data.Length)
    $Pipe.Flush()
}
function Read-TestFrameStream4([string]$Path) {
    # Use the same sharing flags as Read-StudioSensorCsv.
    $f=[IO.File]::Open($Path,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        if ($f.Length -gt 4096) {throw 'Expected a small fixture.'}
        $reader=[IO.StreamReader]::new($f)
        try {return $reader.ReadToEnd()} finally {$reader.Dispose()}
    } finally {$f.Dispose()}
}
function Wait-TestFrameStream4($Task,[string]$Expected) {
    $limit=[Diagnostics.Stopwatch]::StartNew()
    do {
        if ($Task.IsFaulted) {throw $Task.Exception}
        if ([IO.File]::Exists($current) -and (Read-TestFrameStream4 $current) -ceq $Expected) {return}
        Start-Sleep -Milliseconds 20
    } while ($limit.Elapsed.TotalSeconds -lt 4)
    throw 'Timed out waiting for readable complete rows.'
}
function Invoke-TestFrameStream4([string]$Text,[switch]$Fault) {
    $stream=[IO.MemoryStream]::new([Text.Encoding]::ASCII.GetBytes($Text))
    try {
        $task=Start-FrameStream4 $stream $root
        Assert-TestFrameStream4 ($task -is [Threading.Tasks.Task]) 'single Task result'
        try {$done=$task.Wait(5000)} catch {if (!$Fault -or !$task.IsFaulted) {throw};return}
        Assert-TestFrameStream4 ($done -and !$Fault) 'unexpected completion or timeout'
        Assert-TestFrameStream4 $stream.CanRead 'caller retains the source'
    } finally {$stream.Dispose()}
}

$root=Join-Path ([IO.Path]::GetTempPath()) ('frame-stream-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($root)
$current="$root\Current.csv"
$previous="$root\Previous.csv"
$nl=[Environment]::NewLine
$header='Application,ProcessID,SwapChainAddress,CPUStartQPC,MsBetweenPresents'+$nl
$first='cs2.exe,1832,0xF5,400500,5.0'+$nl
$second='cs2.exe,1832,0xF5,401000,6.0'+$nl
try {
    Invoke-TestFrameStream4 ($header+$first+'cs2.exe,1832')
    Assert-TestFrameStream4 ((Read-TestFrameStream4 $current) -ceq ($header+$first) -and ![IO.File]::Exists($previous)) 'first chunk and incomplete final row'
    Invoke-TestFrameStream4 ($header+'cs2.exe,1832')
    Invoke-TestFrameStream4 ($header+'missing,columns'+$nl)
    Invoke-TestFrameStream4 ('invalid,header'+$nl+$first) -Fault
    Invoke-TestFrameStream4 ('x'*4096) -Fault
    Invoke-TestFrameStream4 ($header+('x'*16384)) -Fault
    Invoke-TestFrameStream4 ($header+'bad'+[char]0+$nl) -Fault
    Assert-TestFrameStream4 ((Read-TestFrameStream4 $current) -ceq ($header+$first) -and ![IO.File]::Exists($previous)) 'restart without usable rows leaves last good capture intact'
    'PASS First chunk, incomplete rows, invalid header, oversized and malformed input'

    $target=Join-Path $root 'Original'
    $link=Join-Path $root 'Redirected'
    $null=[IO.Directory]::CreateDirectory($target)
    try {
        $null=New-Item -ItemType Junction -Path $link -Target $target -ErrorAction Stop
        $src=[IO.MemoryStream]::new([Text.Encoding]::ASCII.GetBytes($header+$first))
        try {
            $task=Start-FrameStream4 $src $link
            try {$null=$task.Wait(5000)} catch {if (!$task.IsFaulted) {throw}}
            Assert-TestFrameStream4 ($task.IsFaulted -and ![IO.Directory]::GetFileSystemEntries($target).Count) 'refuse redirected output directory'
        } finally {$src.Dispose()}
    } finally {
        if ([IO.Directory]::Exists($link)) {[IO.Directory]::Delete($link,$false)}
        [IO.Directory]::Delete($target,$false)
    }
    'PASS Refuse linked output directory without touching its target'

    $outPipe=[IO.Pipes.AnonymousPipeServerStream]::new([IO.Pipes.PipeDirection]::Out)
    $inPipe=[IO.Pipes.AnonymousPipeClientStream]::new([IO.Pipes.PipeDirection]::In,$outPipe.ClientSafePipeHandle)
    try {
        $writer=Start-FrameStream4 $inPipe $root
        Send-TestFrameStream4 $outPipe $header.Substring(0,10)
        Start-Sleep -Milliseconds 30
        Send-TestFrameStream4 $outPipe ($header.Substring(10)+$second.Substring(0,9))
        Start-Sleep -Milliseconds 30
        Assert-TestFrameStream4 (!$writer.IsCompleted -and ![IO.File]::Exists($previous)) 'partial row should not rotate'
        Send-TestFrameStream4 $outPipe ($second.Substring(9)+$first.Substring(0,8))
        Wait-TestFrameStream4 $writer ($header+$second)
        Assert-TestFrameStream4 ((Read-TestFrameStream4 $previous) -ceq ($header+$first)) 'preserve latest capture on restart'
        Send-TestFrameStream4 $outPipe ($first.Substring(8)+'unfinished')
        Wait-TestFrameStream4 $writer ($header+$second+$first)
        $outPipe.Dispose()
        Assert-TestFrameStream4 ($writer.Wait(5000) -and (Read-TestFrameStream4 $current) -ceq ($header+$second+$first)) 'flush and drain pending partial record'
    } finally {$outPipe.Dispose();$inPipe.Dispose()}
    'PASS Split header, delayed writes, concurrent readers and restart retention'

    # Feed exactly 64 MiB of fixed-width rows plus the header. The boundary
    # falls inside a row and both files must have their own complete header.
    $row=('cs2.exe,1832,0xF5,400500,5.'.PadRight(62,'0'))+$nl
    $block=[Text.Encoding]::ASCII.GetBytes($row*1024)
    $inputData=[IO.MemoryStream]::new(64MB+$header.Length)
    $reader=[IO.File]::Open($current,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        Send-TestFrameStream4 $inputData $header
        for ($i=0;$i -lt 1024;$i++) {$inputData.Write($block,0,$block.Length)}
        $inputData.Position=0
        $task=Start-FrameStream4 $inputData $root
        Assert-TestFrameStream4 ($task.Wait(20000)) 'rotation timeout'
        Assert-TestFrameStream4 ($reader.Length -eq ($header+$second+$first).Length) 'concurrent reader retained its open file during rotation'
    } finally {$inputData.Dispose();$reader.Dispose()}
    $before=[IO.FileInfo]::new($previous).Length
    $after=[IO.FileInfo]::new($current).Length
    Assert-TestFrameStream4 ($before -le 64MB -and $before+$row.Length -gt 64MB -and
        ($before-$header.Length)%$row.Length -eq 0 -and $before+$after -eq (64MB+2*$header.Length)) '64 MiB limit and row boundary'
    $f=[IO.File]::OpenRead($previous)
    try {
        $buf=[byte[]]::new($header.Length)
        $n=$f.Read($buf,0,$buf.Length)
        Assert-TestFrameStream4 ($n -eq $buf.Length -and [Text.Encoding]::ASCII.GetString($buf) -ceq $header) 'previous header'
        $f.Position=$before-1
        Assert-TestFrameStream4 ($f.ReadByte() -eq 10) 'previous final newline'
    } finally {$f.Dispose()}
    Assert-TestFrameStream4 ((Read-TestFrameStream4 $current) -ceq ($header+($row*(($after-$header.Length)/$row.Length))) -and
        [IO.Directory]::GetFileSystemEntries($root).Count -eq 2) 'new header, complete rows and only two files'
    'PASS 64 MiB rotation with a concurrent reader and exactly two complete chunks'
} finally {
    $dir=[IO.DirectoryInfo]::new($root)
    if ($dir.Parent.FullName.TrimEnd('\') -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        $dir.Name -cnotmatch '^frame-stream-[0-9a-f]{32}\z' -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected frame stream fixture path.'
    }
    foreach ($path in $current,$previous) {if ([IO.File]::Exists($path)) {[IO.File]::Delete($path)}}
    [IO.Directory]::Delete($root,$false)
}
