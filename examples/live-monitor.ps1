<#
.SYNOPSIS
A Halo panel that watches the machine, and that you can steer from the notch.

.DESCRIPTION
The point is the loop, not the numbers. Every tick this reads back what you moved on the pill and acts on
it: the segmented control picks how often it refreshes, the switch stops and starts the watching, and the
slider sets the load the alert row complains about. Then it re-posts the panel with your values left
exactly where you put them and only the meters moved.

Re-posting replaces the panel in place - the pill is already open, so nothing flashes and nothing
re-announces. Reading first and writing your values back is what stops the refresh from dragging your own
slider out from under you, which is the whole difficulty with a surface two programs are touching.
#>
[CmdletBinding()]
param([int]$Minutes = 10)

$ErrorActionPreference = 'Stop'

$settings = Get-Content "$env:LOCALAPPDATA\Halo\settings.json" -Raw | ConvertFrom-Json
$token = $settings.values.'api.token'
$port = if ($settings.values.'api.port') { [int]$settings.values.'api.port' } else { 7317 }
if ($settings.values.'api.enabled' -ne 'on') { throw "Halo's API is off - Settings -> API." }

function Halo($method, $path, $body) {
    # UseProxy off explicitly: a local filtering proxy sets a system proxy that applies to loopback too,
    # and the request never reaches Halo
    $handler = [System.Net.Http.HttpClientHandler]::new(); $handler.UseProxy = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(8)
    $client.DefaultRequestHeaders.Add('Authorization', "Bearer $token")
    try {
        if ($method -eq 'GET') { $r = $client.GetAsync("http://127.0.0.1:$port$path").GetAwaiter().GetResult() }
        else {
            $c = [System.Net.Http.StringContent]::new(($body | ConvertTo-Json -Depth 8 -Compress),
                                                      [Text.Encoding]::UTF8, 'application/json')
            $r = $client.PostAsync("http://127.0.0.1:$port$path", $c).GetAwaiter().GetResult()
        }
        return $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
    } finally { $client.Dispose() }
}

# CPU has to be sampled across an interval - a single reading is the counter's lifetime average, which is
# a number that barely moves and would make the meter look broken rather than calm.
$cpuCounter = New-Object System.Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total')
$null = $cpuCounter.NextValue()
$totalRamMb = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB

function Read-Machine {
    $cpu = [Math]::Min(1.0, $cpuCounter.NextValue() / 100)
    $freeMb = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1KB
    $ram = [Math]::Min(1.0, ($totalRamMb - $freeMb) / $totalRamMb)
    $net = (Get-NetAdapterStatistics | Measure-Object ReceivedBytes -Sum).Sum
    return @{ Cpu = $cpu; Ram = $ram; NetBytes = $net }
}

$intervals = @(1, 2, 5)
$state = @{ hue = 1; watching = $true; threshold = 80 }
$lastNet = (Read-Machine).NetBytes
$deadline = (Get-Date).AddMinutes($Minutes)
$id = $null

while ((Get-Date) -lt $deadline) {
    # read FIRST, so whatever was moved on the pill survives this tick instead of being overwritten by it
    if ($id) {
        $live = Halo GET '/panel'
        if (-not $live.open) { Write-Host "panel closed - stopping"; break }
        if ($live.values.rate -ne $null) { $state.hue = [int]$live.values.rate }
        if ($live.values.watch -ne $null) { $state.watching = ([int]$live.values.watch) -eq 1 }
        if ($live.values.threshold -ne $null) { $state.threshold = [int]$live.values.threshold }
    }

    $m = Read-Machine
    $seconds = $intervals[$state.hue]
    $mbps = [Math]::Max(0, ($m.NetBytes - $lastNet) / 1MB / $seconds)
    $lastNet = $m.NetBytes

    $over = [int]($m.Cpu * 100) -ge $state.threshold
    $status = if (-not $state.watching) { 'paused' }
              elseif ($over) { "cpu over $($state.threshold)%" }
              else { 'all quiet' }

    $panel = @{
        seconds = 120
        title = "This machine, every ${seconds}s"
        rows = @(
            @{ type = 'text'; label = $status; text = ('{0:N1} MB/s in' -f $mbps) },
            @{ type = 'meter'; label = ('CPU  {0}%' -f [int]($m.Cpu * 100)); value = $m.Cpu },
            @{ type = 'slider'; id = 'threshold'; label = 'Warn above'; min = 10; max = 100
               value = $state.threshold; unit = '%' },
            @{ type = 'buttons'; id = 'rate'; label = 'Refresh'; options = @('1s', '2s', '5s')
               value = $state.hue }
        )
    }
    $posted = Halo POST '/panel' $panel
    if ($posted.id) { $id = $posted.id }

    Start-Sleep -Seconds ($(if ($state.watching) { $seconds } else { 1 }))
}
Write-Host "done"
