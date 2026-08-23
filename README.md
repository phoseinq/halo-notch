# halo-notch

A Claude Code plugin. Show your work in [Halo](https://apps.microsoft.com/detail/9N9RS278CWK2)'s notch —
as a picture, as a live page, or as a small UI drawn in the pill that the user can actually move.

Halo is a Windows "dynamic island". It has a loopback HTTP API; this is the layer that lets a model use it
without re-learning the API each time, plus the skills that tell it when to.

## Install

```
/plugin marketplace add phoseinq/halo-notch
/plugin install halo-notch@halo-notch
```

Then ask for it: "show me that chart in the notch", "put a slider in the pill for the quality setting".

## What is here

| | |
|---|---|
| `skills/show-in-halo` | when to put a picture or a page in the notch, and how to write a page that survives being opened from `file://`. |
| `skills/halo-panel` | a live UI in the pill: rows, what reads back, and the four-row ceiling. |
| `scripts/Halo.psm1` | the client. Finds Halo, checks it will do the thing, sends the request, explains the refusal. |
| `scripts/halo-show.ps1` | render an HTML file with headless Chrome and raise a banner carrying it. Clicking opens the page itself. |
| `examples/` | pages built to be shown this way, plus a live monitor that drives the pill from a loop. |

## Quick start

```powershell
Import-Module .\scripts\Halo.psm1

Test-Halo          # is it reachable, and what will it do?

Send-HaloNotice -Title 'Build finished' -Body '312 tests, all green' -Seconds 8

# a picture, and a click that opens it
Send-HaloNotice -Title 'Chart ready' -Image .\out\latency.png

# a whole page: rendered to a thumbnail, and the click opens the real thing
.\scripts\halo-show.ps1 -Html .\examples\notch-playground.html -Title 'Have a look'
```

### A live UI in the pill

Rows of text, sliders, toggles, buttons and meters, drawn natively in the notch — not a picture of a UI,
the actual controls.

```powershell
$panel = [pscustomobject]@{
    title = 'Encoder'
    rows  = @(
        @{ type = 'text';    label = 'ffmpeg, 4 files' },
        @{ type = 'meter';   id = 'done'; label = 'progress'; value = 0.4 },
        @{ type = 'slider';  id = 'crf';  label = 'quality'; value = 23; min = 14; max = 34 },
        @{ type = 'buttons'; id = 'when'; label = 'run'; options = @('now', 'idle', 'later') }
    )
}
Show-HaloPanel -Spec $panel -Seconds 60
Get-HaloPanel          # what the user moved
Close-HaloPanel
```

The whole body is the panel — there is no `spec` wrapper. Halo hands the request object straight to its
parser so nothing describes a panel's shape twice.

## Things worth knowing before you debug something else

**Self-contained pages only.** A page opened from `file://` stays fully interactive with no server, but it
has no origin: `fetch` to another host and ES module imports will not work. Keep CSS and JS inline.

**Turn the capability on.** `Test-Halo` lists what is enabled. Each of notify / panel / ask / state /
control / settings is a separate switch in Halo's settings, and a request to a switched-off one comes back
403. The client refuses before sending and names the switch.

**A local proxy eats loopback.** AdGuard, or a VPN client's TUN adapter, sets a system proxy that applies
to 127.0.0.1 as well, and the request never arrives. The client turns the handler's proxy off explicitly;
`-NoProxy` on `Invoke-RestMethod` was not enough on the machine this was written on.

**One client, kept.** A fresh `HttpClient` per request is the documented way to run out of sockets - each
dispose leaves the connection in TIME_WAIT. It failed exactly once here, and Halo's own trace had logged
the reply as 200 while this side reported "not answering", which is what sent the search to the right
place. 240 requests now leave 3 sockets behind instead of 240.

**Two Halos, two settings files.** The unpackaged build writes to `%LOCALAPPDATA%\Halo`; the Store build's
writes are redirected into its package `LocalCache`. Both can be installed at once. The client reads both
and takes whichever has the API actually switched on.

## Requirements

Windows, PowerShell 7+, Halo running with its API enabled. Chrome or Edge, for `halo-show.ps1`'s
thumbnails only.
