<#
.SYNOPSIS
Talk to a running Halo from PowerShell.

.DESCRIPTION
Every skill in this plugin ends up doing the same four things: find the running Halo, prove it will do
what is about to be asked of it, send one request, and say something useful when it will not. That was
copied into each script once and it drifted immediately, so it lives here.

Nothing here is clever. What it is, is *specific about failure*: an agent that gets "the request failed"
back has no way to tell "Halo is not running" from "Halo is running and notifications are switched off",
and those two need completely different things said to the user.
#>

Set-StrictMode -Version Latest

# Halo's own default. The port is settable in its settings file, so this is only the fallback.
$script:DefaultPort = 7317

# ------------------------------------------------------------------------------------------------
# Finding Halo

function Get-HaloEndpoint {
    <#
    .SYNOPSIS
    Where Halo is listening and what it will let you do. Throws, with a reason, if it will not.

    .DESCRIPTION
    Two settings paths are tried because there are two builds. The unpackaged one writes to
    %LOCALAPPDATA%\Halo; the Store one's writes are redirected into its package LocalCache, and both can
    exist on the same machine at once - this one has had both installed. Whichever has the API actually
    switched on is the live one.

    The result carries the capability list, so a caller can refuse early and explain, instead of sending
    a request that comes back 403 with nothing to say about it.
    #>
    [CmdletBinding()]
    param([switch]$SkipHealth)

    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Halo\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Packages\BoyLabs.HaloDynamicWin_xf6bgmwrws3ej\LocalCache\Local\Halo\settings.json')
    )

    $values = $null
    $seenAny = $false
    foreach ($path in $candidates) {
        if (-not (Test-Path $path)) { continue }
        $seenAny = $true
        try {
            $json = Get-Content $path -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($json.values.'api.enabled' -eq 'on' -and $json.values.'api.token') {
                $values = $json.values
                break
            }
        } catch { }   # a half-written settings file during a save is normal; try the other one
    }

    if (-not $values) {
        if (-not $seenAny) { throw "Halo does not look installed - no settings file under $env:LOCALAPPDATA." }
        throw "Halo's local API is off, or its token has not been generated. Turn it on: Halo settings -> API."
    }

    $port = if ($values.PSObject.Properties['api.port'] -and $values.'api.port') {
        [int]$values.'api.port'
    } else { $script:DefaultPort }

    $endpoint = [pscustomobject]@{
        BaseUri      = "http://127.0.0.1:$port"
        Token        = $values.'api.token'
        Capabilities = @()
    }

    if ($SkipHealth) { return $endpoint }

    $health = $null
    try {
        $health = Invoke-HaloRequest -Endpoint $endpoint -Method GET -Path '/health'
    } catch {
        throw "Halo is not answering on $($endpoint.BaseUri). Is it running?"
    }
    if ($health.Status -ne 200) { throw "Halo answered $($health.Status) to /health." }

    # `capabilities` holds only what is switched ON - Halo builds it by adding rather than by a slot per
    # setting, so an absent name means off rather than null.
    $endpoint.Capabilities = @($health.Body.capabilities)
    return $endpoint
}

function Assert-HaloCapability {
    <#
    .SYNOPSIS
    Refuse early, and say which switch to turn on.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Endpoint,
        [Parameter(Mandatory)][string]$Name
    )
    if ($Endpoint.Capabilities -contains $Name) { return }
    $where = switch ($Name) {
        'notify'   { 'Notifications' }
        'panel'    { 'Panels' }
        'ask'      { 'Questions' }
        'state'    { 'Read state' }
        'control'  { 'Control' }
        'settings' { 'Settings' }
        default    { $Name }
    }
    throw "Halo is listening but '$Name' is switched off for the API (Halo settings -> API -> $where)."
}

# ------------------------------------------------------------------------------------------------
# The wire

# One client, kept. A fresh HttpClient per request is the documented way to run out of sockets: each
# dispose leaves the connection in TIME_WAIT, and after a few dozen calls a request fails to connect even
# though the server is fine. Seen exactly once here and chased down through Halo's own trace, which had
# logged the reply as 200 - written, shut down and drained - while this side reported "not answering".
$script:Clients = @{}

function Get-HaloClient {
    param([Parameter(Mandatory)][string]$BaseUri)
    if ($script:Clients.ContainsKey($BaseUri)) { return $script:Clients[$BaseUri] }

    # UseProxy off explicitly, and that is not tidiness. A local filtering proxy - AdGuard, a VPN client's
    # TUN adapter - sets a system proxy that applies to loopback as well, and the request never reaches
    # Halo at all. `-NoProxy` on Invoke-RestMethod was not enough on the machine this was written on.
    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.UseProxy = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(20)
    $script:Clients[$BaseUri] = $client
    return $client
}

function Invoke-HaloRequest {
    <#
    .SYNOPSIS
    One request. Returns the status and the parsed body; does not throw on a non-200.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Endpoint,
        [Parameter(Mandatory)][ValidateSet('GET', 'POST', 'PATCH')][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        $Body,
        [int]$Retries = 2
    )

    $client = Get-HaloClient -BaseUri $Endpoint.BaseUri
    $uri = "$($Endpoint.BaseUri)$Path"
    $last = $null

    # Retried because loopback is not the same thing as reliable: a connection can still be refused while
    # the listener is between accepts. Only the transport failure is retried - a 4xx is an answer and
    # sending it again would just annoy Halo, and POSTs here are idempotent enough for two goes.
    for ($attempt = 0; $attempt -le $Retries; $attempt++) {
        $message = [System.Net.Http.HttpRequestMessage]::new(
            [System.Net.Http.HttpMethod]::new($Method), $uri)
        # per-request rather than on DefaultRequestHeaders, so one cached client can serve two endpoints
        $message.Headers.Add('Authorization', "Bearer $($Endpoint.Token)")
        if ($Method -ne 'GET') {
            # Depth 12: a panel spec is rows of options of labels, and ConvertTo-Json's default of 2
            # silently turns everything below it into the literal string "System.Object[]" - a spec that
            # looks right in the shell and arrives at Halo as nonsense.
            $json = if ($null -eq $Body) { '{}' } else { $Body | ConvertTo-Json -Compress -Depth 12 }
            $message.Content = [System.Net.Http.StringContent]::new($json, [Text.Encoding]::UTF8, 'application/json')
        }

        try {
            $response = $client.SendAsync($message).GetAwaiter().GetResult()
            $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $parsed = $null
            if ($text) { try { $parsed = $text | ConvertFrom-Json } catch { $parsed = $text } }
            return [pscustomobject]@{
                Status = [int]$response.StatusCode
                Body   = $parsed
                Raw    = $text
            }
        } catch {
            $last = $_
            if ($attempt -lt $Retries) { Start-Sleep -Milliseconds (120 * ($attempt + 1)) }
        } finally {
            $message.Dispose()
        }
    }
    throw $last
}

function Assert-HaloOk {
    param([Parameter(Mandatory)]$Response, [Parameter(Mandatory)][string]$What)
    if ($Response.Status -ge 200 -and $Response.Status -lt 300) { return $Response }
    $detail = if ($Response.Raw) { " - $($Response.Raw)" } else { '' }
    throw "Halo answered $($Response.Status) to $What$detail"
}

# ------------------------------------------------------------------------------------------------
# What a skill actually wants to do

function Send-HaloNotice {
    <#
    .SYNOPSIS
    Raise a banner. Optionally carrying a picture, and optionally opening something when clicked.

    .PARAMETER Image
    A path on this machine. Halo shows it as the banner's wide thumbnail - the file is read once at that
    moment, so it may be deleted afterwards.

    .PARAMETER Launch
    What a click opens. Defaults to the image, when there is one, because that is almost always what the
    click is for.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Title,
        [string]$Body = '',
        [string]$App = 'Halo',
        [string]$Image = '',
        [string]$Launch = '',
        [double]$Seconds = 8,
        $Endpoint
    )

    if (-not $Endpoint) { $Endpoint = Get-HaloEndpoint }
    Assert-HaloCapability -Endpoint $Endpoint -Name 'notify'

    $payload = @{ app = $App; title = $Title; body = $Body; seconds = $Seconds }
    if ($Image) {
        $full = (Resolve-Path -LiteralPath $Image).Path
        $payload.image = $full
        if (-not $Launch) { $Launch = $full }
    }
    if ($Launch) {
        # not resolved: a launch target is often a URL or a shell verb rather than a file on disk
        $payload.launch = $Launch
    }

    $r = Invoke-HaloRequest -Endpoint $Endpoint -Method POST -Path '/notify' -Body $payload
    Assert-HaloOk -Response $r -What 'POST /notify' | Out-Null
    return $r.Body
}

function Show-HaloPanel {
    <#
    .SYNOPSIS
    Put a small live UI in the pill: rows of text, sliders, toggles, buttons and meters.

    .PARAMETER Spec
    The panel, as a hashtable or as JSON. Halo refuses rows it does not understand rather than failing the
    whole request, so a spec with one bad row still shows the rest.

    .OUTPUTS
    The panel id, which Close-HaloPanel takes.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Spec,
        [double]$Seconds = 0,
        $Endpoint
    )

    if (-not $Endpoint) { $Endpoint = Get-HaloEndpoint }
    Assert-HaloCapability -Endpoint $Endpoint -Name 'panel'

    if ($Spec -is [string]) { $Spec = $Spec | ConvertFrom-Json }

    # The whole body IS the spec - there is no `spec` wrapper. Halo hands the request object straight to
    # PanelSpec rather than picking arguments out of it, so that nothing has to describe a panel's shape
    # twice. Wrapping it produces a 400 whose message is about rows, which is a confusing place to land.
    $payload = @{}
    foreach ($prop in $Spec.PSObject.Properties) { $payload[$prop.Name] = $prop.Value }
    if ($Seconds -gt 0) { $payload.seconds = $Seconds }

    $r = Invoke-HaloRequest -Endpoint $Endpoint -Method POST -Path '/panel' -Body $payload
    Assert-HaloOk -Response $r -What 'POST /panel' | Out-Null
    return $r.Body
}

function Get-HaloPanel {
    <#
    .SYNOPSIS
    Read back what the user moved - the whole point of a panel that is not a picture.
    #>
    [CmdletBinding()]
    param($Endpoint)
    if (-not $Endpoint) { $Endpoint = Get-HaloEndpoint }
    Assert-HaloCapability -Endpoint $Endpoint -Name 'panel'
    $r = Invoke-HaloRequest -Endpoint $Endpoint -Method GET -Path '/panel'
    return (Assert-HaloOk -Response $r -What 'GET /panel').Body
}

function Close-HaloPanel {
    [CmdletBinding()]
    param([string]$Id = '', $Endpoint)
    if (-not $Endpoint) { $Endpoint = Get-HaloEndpoint }
    Assert-HaloCapability -Endpoint $Endpoint -Name 'panel'
    $payload = if ($Id) { @{ id = $Id } } else { @{} }
    $r = Invoke-HaloRequest -Endpoint $Endpoint -Method POST -Path '/panel/close' -Body $payload
    return (Assert-HaloOk -Response $r -What 'POST /panel/close').Body
}

function Get-HaloState {
    <#
    .SYNOPSIS
    What the pill is showing right now: which widgets are live, what is playing, which agents are working.
    #>
    [CmdletBinding()]
    param(
        [ValidateSet('state', 'media', 'agents', 'tray')][string]$Of = 'state',
        $Endpoint
    )
    if (-not $Endpoint) { $Endpoint = Get-HaloEndpoint }
    Assert-HaloCapability -Endpoint $Endpoint -Name 'state'
    $r = Invoke-HaloRequest -Endpoint $Endpoint -Method GET -Path "/$Of"
    return (Assert-HaloOk -Response $r -What "GET /$Of").Body
}

function Test-Halo {
    <#
    .SYNOPSIS
    One line saying whether Halo is reachable and what it will do. For a skill to run before it promises
    the user anything.
    #>
    [CmdletBinding()]
    param()
    try {
        $e = Get-HaloEndpoint
        return [pscustomobject]@{
            Reachable    = $true
            BaseUri      = $e.BaseUri
            Capabilities = $e.Capabilities
            Reason       = ''
        }
    } catch {
        return [pscustomobject]@{
            Reachable    = $false
            BaseUri      = ''
            Capabilities = @()
            Reason       = $_.Exception.Message
        }
    }
}

Export-ModuleMember -Function `
    Get-HaloEndpoint, Assert-HaloCapability, Invoke-HaloRequest, Assert-HaloOk, Get-HaloClient, `
    Send-HaloNotice, Show-HaloPanel, Get-HaloPanel, Close-HaloPanel, Get-HaloState, Test-Halo
