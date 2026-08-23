---
name: show-in-halo
description: Use when you have made something the user should look at rather than read about - a chart, a screenshot, a rendered page, a demo of a UI you just wrote - and you want it to arrive in Halo's notch on Windows instead of as a wall of text. Also use when the user asks to "show it in Halo", "put it in the notch", or to preview a page you built. Only fires when asked or when there is a real artifact; never announce routine progress this way.
---

# Show it in Halo

Halo is a dynamic island at the top of a Windows screen. This puts something in it: a banner carrying a
picture, where clicking the banner opens the real thing.

The point is that the user does not have to go looking. They asked for a chart and the chart appears above
their work, already drawn.

## Before anything else

```powershell
Import-Module "${CLAUDE_PLUGIN_ROOT}/scripts/Halo.psm1" -Force
Test-Halo
```

`Reachable: False` comes with a `Reason` that is already the sentence to relay - Halo not running, the API
switched off, no token yet. Say that and stop; do not retry, and do not fall back to describing what the
user would have seen.

## A picture

```powershell
Send-HaloNotice -Title 'Latency by region' -Body 'p95, last 24h' -Image .\out\latency.png -Seconds 10
```

The file is read once, at that moment, so a temp file may be deleted straight after. Clicking the banner
opens the image unless you pass `-Launch` something else.

## A page you wrote

This is the interesting one, and it is what to reach for when the thing you made is a *UI* rather than an
image of one. `halo-show.ps1` renders the page to a thumbnail with headless Chrome, raises the banner with
that thumbnail, and makes the click open the page itself - so the buttons and sliders in it are the real
ones.

```powershell
& "${CLAUDE_PLUGIN_ROOT}/scripts/halo-show.ps1" `
    -Html .\demo.html -Title 'Have a look' -Body 'the sliders work' -Seconds 12
```

### Writing a page that survives this

The page opens from `file://`, with no server. That is what makes it instant and dependency-free, and it
is also the whole constraint:

- **Inline every stylesheet and script.** A `<link>` or `<script src>` to a CDN will not load.
- **No ES module imports.** `type="module"` needs an origin; a plain `<script>` does not.
- **No `fetch` to another host.** Anything the page needs, embed - data as a JS literal, images as
  `data:` URIs.
- **Everything else works.** DOM, events, canvas, SVG, CSS animation, `localStorage`. Build the real
  interaction, not a mockup of one.

Do not add a note in the page apologising for these limits. The user is looking at a working thing.

## Choosing what to say

The banner has room for a short title and one line of body. Use the body to say the thing the picture
cannot: the number that matters, what changed, what you want them to check. "Chart ready" in both fields
wastes the only sentence you get.

## When not to use this

- Every build, every test run, every step you complete. A notch that speaks constantly gets switched off.
- Anything the user has not asked to see and would not choose to look at.
- As a substitute for saying the result in your reply. Say it there too; a banner is gone in ten seconds.

## If it fails

Every function throws with a sentence meant to be relayed as-is. The three that actually happen:

| what it says | what it means |
|---|---|
| "Halo is not answering on ..." | it is not running |
| "... 'notify' is switched off for the API" | Halo settings, API, Notifications |
| "Halo's local API is off, or its token has not been generated" | Halo settings, API, main switch |

A local filtering proxy or a VPN's TUN adapter can swallow loopback traffic; the client already turns the
handler's proxy off, so if you see a timeout with Halo plainly running, that is the thing to suspect next.
