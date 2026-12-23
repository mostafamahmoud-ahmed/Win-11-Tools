# Network diagnosis. Read-only: it changes nothing. Dot-sourced by Core.psm1.

function New-Check([string]$Check, [string]$Status, [string]$Detail, [string]$Advice = '') {
    [pscustomobject]@{ Check = $Check; Status = $Status; Detail = $Detail; Advice = $Advice }
}

# Turns collected facts into a list of checks. No system calls, so it can be tested.
function Get-NetworkReport($Facts) {
    if (-not $Facts.Adapter) {
        return New-Check 'Network adapter' 'Problem' 'Nothing is connected' 'Turn on Wi-Fi or airplane mode off, or plug in the cable.'
    }
    New-Check 'Network adapter' 'OK' $Facts.Adapter
    $webOk = $Facts.Web -eq 'ok'

    if (-not $Facts.Ip -or $Facts.Ip -like '169.254.*') {
        New-Check 'IP address' 'Problem' "No address from the router $($Facts.Ip)" 'Restart the router, or reconnect the network.'
    } else { New-Check 'IP address' 'OK' $Facts.Ip }

    if ($Facts.Gateway) {
        if ($Facts.GatewayOk) { New-Check 'Router' 'OK' "$($Facts.Gateway) replies" }
        elseif ($webOk) { New-Check 'Router' 'Warning' "$($Facts.Gateway) ignores ping" 'Normal on some networks.' }
        else { New-Check 'Router' 'Problem' "$($Facts.Gateway) does not reply" 'Move closer, check the cable, restart the router.' }
    } else { New-Check 'Router' 'Problem' 'No default gateway' 'Reconnect the network or restart the router.' }

    $loss = [int](100 * ($Facts.Sent - $Facts.Received) / $Facts.Sent)
    $ping = "$loss% lost, $($Facts.AverageMs) ms average"
    if (-not $Facts.Received) {
        if ($webOk) { New-Check 'Internet ping' 'Warning' 'No ping replies' 'This network blocks ping; the web still works.' }
        else { New-Check 'Internet ping' 'Problem' 'Internet not reachable' 'Restart the router, then call your provider.' }
    } elseif ($loss -gt 0) { New-Check 'Internet ping' 'Warning' $ping 'Unstable connection: check Wi-Fi signal or cable.' }
    elseif ($Facts.AverageMs -gt 150) { New-Check 'Internet ping' 'Warning' $ping 'Slow line: pause downloads and video calls.' }
    else { New-Check 'Internet ping' 'OK' $ping }

    if ($Facts.Dns) { New-Check 'Name lookup (DNS)' 'OK' 'Names resolve' }
    else { New-Check 'Name lookup (DNS)' 'Problem' 'Names do not resolve' 'Run: ipconfig /flushdns. If it stays, set DNS to 1.1.1.1.' }

    if ($webOk) { New-Check 'Web access' 'OK' 'Web page loads' }
    elseif ($Facts.Web -eq 'portal') { New-Check 'Web access' 'Problem' 'A sign-in or block page answers instead' 'Open a browser and sign in to the network.' }
    else { New-Check 'Web access' 'Problem' 'Web page does not load' 'Check the proxy, firewall or antivirus.' }

    if ($Facts.Proxy) { New-Check 'Proxy' 'Warning' $Facts.Proxy 'If you did not set it, turn it off in Settings, Network, Proxy.' }
    else { New-Check 'Proxy' 'OK' 'No manual proxy' }

    if ($null -ne $Facts.Signal) {
        if ($Facts.Signal -lt 50) { New-Check 'Wi-Fi signal' 'Warning' "$($Facts.Signal)%" 'Weak signal: move closer to the router.' }
        else { New-Check 'Wi-Fi signal' 'OK' "$($Facts.Signal)%" }
    }
}

function Test-Ping([string]$Address) {
    try {
        $reply = (New-Object System.Net.NetworkInformation.Ping).Send($Address, 1500)
        if ($reply.Status -eq 'Success') { return [int]$reply.RoundtripTime }
    } catch { }
    -1
}

function Get-NetworkFacts {
    $facts = @{ Adapter = ''; Ip = ''; Gateway = ''; GatewayOk = $false; Sent = 10; Received = 0; AverageMs = 0; Dns = $false; Web = 'fail'; Proxy = ''; Signal = $null }
    $up = @(Get-NetIPConfiguration | Where-Object { $_.NetAdapter.Status -eq 'Up' })
    $config = @($up | Where-Object { $_.IPv4DefaultGateway }) + $up | Select-Object -First 1
    if (-not $config) { return $facts }
    $facts.Adapter = "$($config.InterfaceAlias) ($($config.NetAdapter.LinkSpeed))"
    $facts.Ip = [string](@($config.IPv4Address)[0].IPAddress)
    $gateway = [string](@($config.IPv4DefaultGateway)[0].NextHop)
    if ($gateway -and $gateway -ne '0.0.0.0') { $facts.Gateway = $gateway; $facts.GatewayOk = (Test-Ping $gateway) -ge 0 }

    $times = @(1..$facts.Sent | ForEach-Object { Test-Ping '1.1.1.1' } | Where-Object { $_ -ge 0 })
    $facts.Received = $times.Count
    if ($times.Count) { $facts.AverageMs = [int]($times | Measure-Object -Average).Average }

    try { $null = [Net.Dns]::GetHostAddresses('www.microsoft.com'); $facts.Dns = $true } catch { }
    try {
        # The same test page Windows itself uses to detect sign-in pages.
        $page = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 8
        $facts.Web = 'portal'
        if ([string]$page.Content -eq 'Microsoft Connect Test') { $facts.Web = 'ok' }
    } catch { }

    $internet = Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($internet.ProxyEnable -eq 1) { $facts.Proxy = [string]$internet.ProxyServer }

    if ($config.NetAdapter.PhysicalMediaType -match '802\.11') {
        $line = netsh wlan show interfaces | Where-Object { $_ -match ':\s*(\d+)%' } | Select-Object -First 1
        if ($line -match ':\s*(\d+)%') { $facts.Signal = [int]$Matches[1] }
    }
    $facts
}
