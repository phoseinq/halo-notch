<#
.SYNOPSIS
Show something in the Halo notch: a live page, or a picture.

.DESCRIPTION
Takes an HTML file the model wrote, renders a thumbnail of it with headless Chrome, and raises a Halo
banner carrying that thumbnail. Clicking the banner opens the HTML itself, so the buttons, sliders and
scripts in it are the real thing rather than a picture of one.

No server: a self-contained page opens straight from file:// and stays fully interactive. Anything that
would need an origin - fetch to another host, ES module imports - will not work there, so pages meant for
this should keep their CSS and JS inline.
#>
[CmdletBinding()]
param(
    # the page to show. Its own file is what a click opens.
    [Parameter(ParameterSetName = 'Page', Mandatory)][string]$Html,
    # or just a picture, with nothing to open beyond itself
    [Parameter(ParameterSetName = 'Picture', Mandatory)][string]$Image,
    [string]$Title = 'Preview ready',
    [string]$Body = '',
    # what a click opens; defaults to the page (or the picture) itself
    [string]$Launch = '',
    [int]$Seconds = 10,
    [int]$Width = 1280,
    [int]$Height = 720
)

$ErrorActionPreference = 'Stop'

function Fail([string]$why) { Write-Error $why; exit 1 }

# ---- the client ------------------------------------------------------------------------------------
# Finding Halo, proving it will do this, and the request itself all live in Halo.psm1. They were written
# here first and then copied into the next script, which is exactly how two copies of a workaround drift
# apart - the loopback-proxy one in particular is the sort of thing that gets fixed in one place only.
Import-Module (Join-Path $PSScriptRoot 'Halo.psm1') -Force

try {
    $halo = Get-HaloEndpoint
    Assert-HaloCapability -Endpoint $halo -Name 'notify'
} catch { Fail $_.Exception.Message }

# ---- the thumbnail ---------------------------------------------------------------------------------
function Find-Chrome {
    $paths = @(
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
    )
    foreach ($p in $paths) { if (Test-Path $p) { return $p } }
    return $null
}

if ($PSCmdlet.ParameterSetName -eq 'Picture') {
    $picture = (Resolve-Path $Image).Path
    $target = if ($Launch) { $Launch } else { $picture }
} else {
    $page = (Resolve-Path $Html).Path
    $target = if ($Launch) { $Launch } else { $page }

    $browser = Find-Chrome
    if (-not $browser) { Fail 'No Chrome or Edge found to render the thumbnail with.' }

    $picture = Join-Path $env:TEMP ("halo-preview-" + [guid]::NewGuid().ToString('N') + ".png")
    # a throwaway profile: without it a Chrome that is already running just hands the job to the live
    # instance and exits, and no screenshot is ever written
    $profile = Join-Path $env:TEMP ("halo-shot-" + [guid]::NewGuid().ToString('N'))
    $uri = ([Uri]$page).AbsoluteUri
    $args = @(
        '--headless=new', '--disable-gpu', '--hide-scrollbars', '--no-first-run',
        "--user-data-dir=$profile",
        "--window-size=$Width,$Height",
        "--screenshot=$picture",
        $uri
    )
    & $browser @args 2>$null | Out-Null
    if (-not (Test-Path $picture)) { Fail "Chrome wrote no screenshot for $page." }
    try { Remove-Item $profile -Recurse -Force -ErrorAction SilentlyContinue } catch { }
}

# ---- the banner ------------------------------------------------------------------------------------
try {
    Send-HaloNotice -Endpoint $halo -Title $Title -Body $Body -App 'Claude Code' `
                    -Image $picture -Launch $target -Seconds $Seconds | Out-Null
} catch { Fail $_.Exception.Message }

[pscustomobject]@{
    Shown     = $Title
    Thumbnail = $picture
    Opens     = $target
}
