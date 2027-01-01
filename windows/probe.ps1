$ErrorActionPreference = 'Stop'
foreach ($p in 'Microsoft-Windows-DXGI', 'Microsoft-Windows-D3D9', 'Microsoft-Windows-DxgKrnl') {
    "=== $p"
    $m = Get-WinEvent -ListProvider $p
    $m.Keywords | Where-Object { $_.Name -match 'present|event' } | ForEach-Object { '{0} 0x{1:X}' -f $_.Name, $_.Value }
    $m.Events | Where-Object { $_.Id -in 1, 42, 43, 55, 56, 166, 168, 171, 184, 215, 252 } | ForEach-Object {
        "--- id $($_.Id) v$($_.Version) task $($_.Task.Name) op $($_.Opcode.Name) level $($_.Level.Value) keywords $(($_.Keywords | % { $_.Name + ':' + ('{0:X}' -f $_.Value) }) -join ',')"
        $_.Template
    }
}
cd windows/sensors
Set-Content u.exe ''
dotnet build NetMetSensors.csproj -c Release --verbosity quiet -p:IsService=true -p:PawnIO=x -p:Uninstaller=u.exe -o "$env:ProgramFiles\probe"
if ($LASTEXITCODE) { exit 1 }
cd ../..
& sc.exe create NetMetProbe binPath= "\`"$env:ProgramFiles\probe\NetMetSensors.exe\`" service" start= demand
& sc.exe privs NetMetProbe SeChangeNotifyPrivilege
Start-Service NetMetProbe
. windows/frames.ps1
$values = 'HKLM:\SOFTWARE\NetMet\Sensors'
$window = [Test.Drawing]::Start()
"window $window error $([Test.Drawing]::Error) pid $PID"
Start-Sleep 4
"before: $((Get-ItemProperty $values).FrameRatesUpdated)"
& logman query -ets | Select-String NetMet
$wish = [Threading.EventWaitHandle]::new($false, 'ManualReset', 'Global\NetMetFrameRate')
foreach ($i in 1..8) {
    Start-Sleep 1
    $v = Get-ItemProperty $values
    "$i frames $([Test.Drawing]::Frames) age $([Environment]::TickCount64 - $v.FrameRatesUpdated): $($v.FrameRates -join ' | ')"
}
& logman query NetMetFrameRate -ets
Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'NetMetSensors' } -ErrorAction Ignore | Format-List Message
& logman stop NetMetFrameRate -ets
foreach ($i in 1..5) { Start-Sleep 1; "after stop: $((Get-ItemProperty $values).FrameRates -join ' | ')" }
# What the kernel says about the same program.
'"Microsoft-Windows-DXGI" 0xffffffffffffffff 0xff', '"Microsoft-Windows-DxgKrnl" 0x8000000 0xff' | Set-Content providers.txt
$first = [Test.Drawing]::Frames
& logman start probe -pf providers.txt -o probe.etl -ets
Start-Sleep 3
& logman stop probe -ets
"frames meanwhile: $([Test.Drawing]::Frames - $first)"
Get-WinEvent -Path probe.etl -Oldest | Where-Object { $_.ProcessId -eq $PID } | Group-Object { "$($_.ProviderName) $($_.Id) $($_.OpcodeDisplayName) $($_.TaskDisplayName)" } | Format-Table Count, Name -AutoSize | Out-String -Width 200
$wish.Dispose()
Start-Sleep 3
"without wish: $((Get-ItemProperty $values).FrameRatesUpdated)"
& logman query -ets | Select-String NetMet
[Test.Drawing]::Stop()
$wish = [Threading.EventWaitHandle]::new($false, 'ManualReset', 'Global\NetMetFrameRate')
Start-Sleep 3
Stop-Service NetMetProbe
& logman query -ets | Select-String NetMet
"gone: $(Test-Path $values)"
exit 0
