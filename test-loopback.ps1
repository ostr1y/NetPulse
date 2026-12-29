$ErrorActionPreference = "Stop"
$ping = [System.Net.NetworkInformation.Ping]::new()
try {
    $r = $ping.Send("127.0.0.1", 400, [byte[]](78,80,48,49))
    if ($r.Status -ne 'Success') { throw "Loopback: $($r.Status)" }
    Write-Host "Windows ICMP loopback: $($r.RoundtripTime) ms"
} catch {
    $err = $_.Exception.GetBaseException()
    if ($err -is [ComponentModel.Win32Exception]) {
        throw "Loopback unavailable: Win32 $($err.NativeErrorCode) - $($err.Message)"
    }
    throw "Loopback unavailable: $($err.GetType().Name) ($($err.HResult))"
} finally {
    $ping.Dispose()
}
