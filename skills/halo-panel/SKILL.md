---
name: halo-panel
description: Use when you want a small live UI in Halo's notch that the user can actually move - a slider they set, a toggle they flip, a choice they press, a meter you drive while something runs - and then read their answer back. Use for "show me a control for this", "let me tune it from the notch", progress you want visible without a terminal, or a short choice that does not deserve a chat round-trip. Not for prose questions, and not for anything longer than a few rows.
---

# A panel in the notch

Rows drawn natively in the pill: text, a slider, a toggle, buttons, a meter. Not a picture of controls -
the user drags the slider and you read the number.

Use it when the interaction is *small and physical*. A quality setting, a yes/no, a three-way choice, a
progress bar for a job that is running. Anything with sentences in it belongs in the conversation.

## The shape

```powershell
Import-Module "${CLAUDE_PLUGIN_ROOT}/scripts/Halo.psm1" -Force

$panel = [pscustomobject]@{
    title = 'Encode'
    rows  = @(
        @{ type = 'text';    label = '4 files, 1.2 GB' },
        @{ type = 'slider';  id = 'crf';  label = 'quality'; value = 23; min = 14; max = 34 },
        @{ type = 'toggle';  id = 'gpu';  label = 'use the GPU'; value = $true },
        @{ type = 'buttons'; id = 'when'; label = 'run'; options = @('now', 'idle', 'later') }
    )
}

Show-HaloPanel -Spec $panel -Seconds 90
```

Then, when the user has had a moment:

```powershell
(Get-HaloPanel).values     # -> @{ crf = 19; gpu = 1; when = 0 }
Close-HaloPanel
```

A toggle reads back `1` or `0`. `buttons` reads back the index of the one pressed.

## The rules the parser enforces

- **The body IS the spec.** No `spec` wrapper - `Show-HaloPanel` handles that, but if you ever build the
  request by hand, that is the trap. Wrapping it fails with a message about rows, which sends you looking
  in the wrong place.
- `type` is the field name. Not `kind`.
- **Anything interactive needs an `id`** - slider, toggle, buttons. Without one it is dropped, because
  there would be nowhere to report its value.
- **Four rows.** That is what fits; more are refused rather than drawn off the bottom.
- **Five options** on a `buttons` row.
- Unknown row types are dropped and the rest still draws. A panel where *nothing* was drawable comes back
  400 - the rows are the request, so an empty one has to be an error rather than a blank pill.
- Labels are clipped at the door, not squeezed on screen. Keep them to a few words.

## Driving a meter

A `meter` row takes `value` from 0 to 1. Republish the whole panel to move it - the panel is a value, not
a handle:

```powershell
foreach ($i in 1..10) {
    $panel.rows[1].value = $i / 10
    Show-HaloPanel -Spec $panel -Seconds 30 | Out-Null
    Start-Sleep -Seconds 1
}
```

Do not do this faster than about twice a second. It is a progress bar in a pill, not an animation, and
each republish is a full redraw.

## Never invent the number

A meter with a made-up position is worse than no meter. If you cannot get real progress out of what you
are running, use a `text` row that says what stage it is at, and leave the meter out. Halo's own rule, and
it holds here: a fake percentage has been rejected twice.

## When it does not apply

- More than a handful of controls. That is a window, not a notch.
- A question with prose in it - ask in the conversation.
- Anything the user has to read carefully. The pill is glanced at.

## If it fails

`Test-Halo` first; `panel` has to be in the capability list. The refusal names the switch:
"'panel' is switched off for the API (Halo settings -> API -> Panels)". Relay it and stop.
