# WePlay: Void Beam Equipment (`WePlayVoidBeam`)

![Void Beam in action](https://i.imgur.com/hxgeDlL.gif)

A 3x3 armor module, one per grid, that locks a pitch-black beam onto nearby enemies and tears open a singularity where it lands. An alternative to personal laser defense, built on [WePlay: Beam Library](https://mods.factorio.com/mod/WePlayBeamLib).

## How it plays

- **Sticky targeting.** The beam stays on its target until it dies or leaves range. Then it picks the enemy **closest to its singularity**, not closest to you, so one black hole keeps feeding for as long as there's something to pull in.
- **The singularity** opens where the beam lands. It pulls enemies in (bigger ones resist), holds the ones that reach the core in a slow orbit, damages everything inside (most at the center) and swallows what it kills: no corpses.
- **Feeding.** While the beam feeds it, the singularity crawls toward the target and grows, up to 1.6x its starting size. Every enemy it swallows feeds it a little more.
- **Collapse.** If the beam has to jump somewhere outside the pull, it opens a new singularity there. The old one starves for 2 seconds, fading and slowing, then collapses with a shockwave that flings what it held back out. If the beam comes back to a starving singularity in time, it's fed again.
- **Nests and worms** can't be pulled, so the beam stays on them while the singularity drags in the defenders.

## Numbers (0.2.0)

| | |
|---|---|
| Beam damage | 40 per second on the target |
| Singularity damage | up to 60 per second at the center, fading to 0 at the edge, scaled by its size |
| Pull radius | 5 tiles, growing to 8 |
| Hold radius | 1.6 tiles, growing to 2.6 |
| Range | 25 tiles (map setting) |
| Power | 600 kW while firing (startup setting); the module stores 4 seconds of it |

Damage is multiplied by the map setting and by laser weapon damage research.

## Settings

| Setting | Type | Default | |
|---|---|---|---|
| Power draw (kW) | Startup | 600 | Also sizes the module's buffer (4 s) and charge rate (1.5x). |
| Damage type | Map | Void | Void (no enemy resists it) or Laser (vanilla laser resistances). |
| Damage multiplier | Map | 1 | 0.1 – 10 |
| Range (tiles) | Map | 25 | 10 – 60 |
| Pull big enemies as easily as small ones | Map | Off | |
| Singularity detail | Map | Medium | Low, Medium, High or Ultra: how many orbits are drawn and how smoothly they move. Looks only. |

## How it works

- **Equipment:** a charge-only `battery-equipment` (`output_flow_limit = 0W`). The script does the targeting and spends the energy itself. After running dry it waits for a second's worth of charge before firing again.
- **Wearers:** every 30 ticks, each connected player's driven vehicle grid (if it holds one) or armor grid. A second module placed in a grid is handed back.
- **Beam:** `beamlib.presets.void()`: an opaque black `wp-beamlib-solid` core on `air-entity-info-icon` over additive purple glow on `air-object`, with dark surge beads and sparks spiraling into the tip (the library's inward sparks, 0.19.0).
- **Singularity:** a dark halo (`smoke`), the far half of a tilted accretion swirl (`air-object`), the shaded sphere and then the near half of the swirl (both `light-effect`, in that order, so the sphere also covers the beam's black core). The swirls are 32-frame sheets of a third of a turn, stepped by script (`animation_speed = 0`, `animation_offset`) so they can slow down and spin up. The orbits are a Beam Library ribbon with `split = {front = "light-effect", back = "air-object"}`: each orbit is tipped and projected at the 55° tilt, and segments on the far side go under the sphere. Calm and wild settings per orbit are blended by the singularity's wildness, which eases toward 0 while fed and toward 1 while starving. Pull and hold teleport units every 2 ticks and refresh slow/hold stickers; damage is dealt every 10 ticks; `on_post_entity_died` destroys corpses inside a singularity.
- **Art and sound tools:** `tools/make_singularity.py` draws the singularity sprites, `tools/make_sounds.py` synthesizes the sounds from sine waves and filtered noise, and `tools/cutouts.py` turns the Grok art into the icon, equipment sprite and technology icon. The thumbnail is a close-up render of the singularity.

## Made with AI

AI was used heavily in the production of this mod. The code, documentation and tools were written with Claude (Anthropic's AI assistant). The equipment and technology icons were generated with Grok. The thumbnail, the singularity sprites and the sounds are made by Python scripts rather than drawn or recorded. The design is directed, and every version played, tested and tuned in game, by the author.

## License

Unlicense.
