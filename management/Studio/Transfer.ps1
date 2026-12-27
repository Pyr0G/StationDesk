# SFTP batch input uses generated ASCII leaf names. The SSH plan binds the
# already trusted event identity, source address, host pin and physical seat.
function Invoke-StudioUpload4($Plan,[string]$Leaf,[string]$RemoteFolder='/C:/Program Files/StationDesk Data/Incoming') {
    if ($Leaf -cnotmatch '^transfer-[a-f0-9]{32}\.part\z' -or
        $RemoteFolder -cnotin '/C:/Program Files/StationDesk Data/Incoming','/C:/Program Files'){throw 'Invalid staging location.'}
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$Plan.Tool
    $psi.Arguments='-q -b - '+$Plan.Options
    $psi.WorkingDirectory=$Plan.Work
    $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
    $psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true;$psi.RedirectStandardInput=$true
    foreach($envName in 'SSH_AUTH_SOCK','SSH_ASKPASS'){$psi.EnvironmentVariables.Remove($envName)}
    $psi.EnvironmentVariables['SSH_ASKPASS_REQUIRE']='never'
    $p=[Diagnostics.Process]::Start($psi)
    try{
        $out=$p.StandardOutput.ReadToEndAsync();$err=$p.StandardError.ReadToEndAsync()
        $line='put '+$Leaf+' "'+$RemoteFolder+'/'+$Leaf+'"'
        $batch=[Text.Encoding]::ASCII.GetBytes($line+[char]10+'bye'+[char]10)
        $p.StandardInput.BaseStream.Write($batch,0,$batch.Length)
        $p.StandardInput.Close()
        if(!$p.WaitForExit(600000) -or !$out.Wait(1000) -or !$err.Wait(1000) -or $p.ExitCode -ne 0){
            throw 'SFTP upload failed. Verify the approved link and installed client. No apply request sent.'
        }
    } finally {try {if(!$p.HasExited){$p.Kill()}} finally {$p.Dispose()}}
}
function Send-StudioTransfer4($Seat,$Payload,$Approval) {
    $id=[guid]::NewGuid().ToString('N')
    $leaf="transfer-$id.part"
    if (!$Payload -or $Payload.Hash -cnotmatch '^[A-F0-9]{64}\z' -or $Payload.Tag -cnotmatch '^(?:[0-9A-F]{64}|[1-9][0-9]{9}|image|driver|sensor)\z'){throw 'Missing transfer identity.'}
    $plan=New-StudioPlan $Seat SFTP
    $outcome='failed'
    try {
        $path=[IO.Path]::Combine($plan.Work,$leaf)
        if ($Payload['Path']){[IO.File]::Copy($Payload.Path,$path,$false)}
        else {
            $file=[IO.File]::Open($path,'CreateNew','Write','None')
            try {$file.Write($Payload.Bytes,0,$Payload.Bytes.Length)}finally{$file.Dispose()}
        }
        try {
            if ((Get-FileHash -LiteralPath $path).Hash -cne $Payload.Hash){throw 'Source changed after approval. Reopen the package.'}
            if ($Approval.Authority[$Seat.Host] -cne $Approval.Ticket -or [datetime]::UtcNow -ge $Approval.Expires){throw 'Transfer cancelled or approval expired.'}
            Invoke-StudioUpload4 $plan $leaf
            $outcome='uploaded'
            return "$id.$($Payload.Hash).$($Payload.Tag)"
        } finally {[IO.File]::Delete($path)}
    } finally {Close-StudioPlan $plan $outcome}
}
