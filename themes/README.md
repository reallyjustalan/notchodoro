# Themes

<img src="../assets/themes.png" width="820" alt="All built-in themes">

A theme is a small JSON file ending in `.notchodoro-theme`. To use one, double-click it,
drag it onto **Settings → Themes**, or use the share button there (Import Theme…).

## Make your own

The easiest way: in **Settings → Themes**, duplicate a theme (+), tweak it, then use the share button
(Export…). Or write one by hand:

```json
{
  "format": "notchodoro-theme",
  "version": 1,
  "name": "Sunset",
  "author": "your-github-name",
  "colors": {
    "focus": "#FF8800",
    "short_break": "#38C3FF",
    "long_break": "#5647FF",
    "finished": "#FFD60A",
    "overtime": "#FF3399",
    "idle": "#9E9E9E"
  },
  "ring": { "thickness": 5, "glow": 10, "track_opacity": 0.55, "blend": "direct" },
  "alerts": {
    "focus_end": { "ring_ease": 0, "edges": "steady", "fade_in": 0.8, "brightness": 0.7,
                   "sound": "default", "sound_name": "Submarine", "repeat": "three" },
    "break_end": "gentle"
  },
  "edge_glow": { "size": 1.0, "strength": 0.9 },
  "card": { "background": "clear" }
}
```

Use your palette's own colours; there's no need to make focus red or finished green.
Everything except `format` is optional. Anything missing or invalid falls back to Classic.

| field | values |
|---|---|
| `colors.*` | `#RRGGBB` (or `#RGB`). The ring fades from the phase colour to `finished` as it fills. `overtime` is used once focus runs past time. |
| `ring.thickness` | 1–12 (points) |
| `ring.glow` | 0–24 (points) |
| `ring.track_opacity` | 0–1, the unfilled part of the ring |
| `ring.blend` | `hue` (around the colour wheel, e.g. red → yellow → green) or `direct` (straight between the two colours; best for palettes) |
| `alerts.focus_end`, `alerts.break_end` | a preset name (`minimal`, `gentle`, `standard`, `maximal`, `flashing`) or an object: |
| `…ring_ease` | seconds for the ring to ease into the overtime colour, 0–300 (0 = instant) |
| `…edges` | screen edges: `off`, `brief`, `steady`, `pulse` |
| `…fade_in` | seconds for the edge glow to appear, 0.2–120 |
| `…brightness` | edge glow level, 0.1–1 |
| `…pulse_every` | seconds per pulse, 0.6–4 |
| `…sound` | volume: `default` (Settings → General), `off`, `soft`, `loud` |
| `…sound_name` | which sound, by name: a built-in Mac sound (`Basso`, `Blow`, `Bottle`, `Frog`, `Funk`, `Glass`, `Hero`, `Morse`, `Ping`, `Pop`, `Purr`, `Sosumi`, `Submarine`, `Tink`) or one the user added. Omit for the default; unknown names fall back to it |
| `…repeat` | `once`, `three`, `until_act` |
| `edge_glow.size` | 0.5–2 |
| `edge_glow.strength` | 0.2–1 |
| `card.background` | `clear`, `glass`, `frosted` |

## Share it

Open a pull request adding your `.notchodoro-theme` file to this folder.
