# Dynamic Damage

A World of Warcraft addon for the Forever client that shows the damage you take on your player frame, styled by its
school: fire scorches it, frost rimes it, nature drips, shadow creeps in, arcane missiles strike the portrait.

The default UI says little about incoming damage beyond a falling health bar and a red flash. Dynamic Damage adds
short, readable effects on the frame itself, so you can tell at a glance what hit you, how hard, and whether it is
still going on, without a combat log (which Forever addons don't get).

## Focus

One thing: feedback for damage taken, on the frame you already watch. It adds no meters, no floating combat text
across the screen and no sounds. It never moves, hides or re-scripts the game's frames or other addons' frames; its
effects are drawn in its own frames, laid over yours.

## Compatibility

Dynamic Damage finds the player frame that is actually on screen and fits its effects to it:

| Player frame | Notes |
|---|---|
| Blizzard's | The default. Any Edit Mode size. |
| EasyFrames | Its taller bars are read directly. |
| EllesmereUI | Default, Blizzard and Classic styles. Its Forever preset uses Blizzard's frame. |
| FlareUI | The ring style and Modern (with or without the portrait). |
| DaylightUI | |
| EnhanceQoL | No portrait: the effects run along the bar. |

**Auto** (the default) picks the look by itself. If the effects don't fit, set **Player frame type** in the options,
or point it at any frame with `/dd pick`.

Made for WoW Forever (`## Interface: 16001`). It has not been tested on Retail or the Classic clients.

## Installation

1. Download `DynamicDamage-v<version>-forever.zip` from the
   [latest release](https://github.com/Talotan/DynamicDamage/releases/latest).
2. Unpack it into `World of Warcraft\_forever_\Interface\AddOns\`, which gives you a `DynamicDamage` folder there.
3. Restart the game.

## Usage

Nothing needs setting up: take a hit and the frame reacts. To change how it looks, open the options with `/dd`, the
minimap button, the addon compartment, or Esc > Options > AddOns > Dynamic Damage > **Open Dynamic Damage options**.
The window can be dragged by its title and closes with Esc or the X. It closes by itself when combat starts.

### Options

| Section | Option | What it does |
|---|---|---|
| Damage types | **Show** per school | Turn the effects for one school off (its hits still show a number). **Test** plays one hit. |
| | **Test all**, **Fire + Frost**, **Big hit** | Every school in turn with a small progress panel; a mixed hit; a heavy one. |
| Look | **Strength** | How bold the effects are, 50% to 300%. |
| | **Duration** | How long they linger, 50% to 200%. |
| | **Melee pulse** | How long a physical hit's pulse lasts. |
| | **Melee slash** | A red cut across the frame on each physical hit. |
| | **Bar flash** | A flash at the end of the health bar, where your health just dropped. Off by default. |
| | **Style** | Glow and effects, glow only, or effects only. |
| | **Minimap button** | Show or hide the minimap button. |
| Background shade | **Show**, **Always on**, **Intensity** | Darkens the ground behind the frame on a hit, so the effects read on bright ground; Always on keeps a light shade between hits too. |
| Player frame | **Player frame type** | Auto, or force one of the looks above. |
| | **Hide combat glow** | Hides the frame's own red combat pulse and threat glow, so only these effects light it in a fight. The gold resting glow stays. |
| Hit numbers | **Show**, **Scrolling**, **Colours**, font, size, outline | The damage number on the portrait, in place of the frame's own. |

### Commands

| Command | What it does |
|---|---|
| `/dd` or `/dynamicdamage` | Open or close the options |
| `/dd test <school>` | A test hit: `physical`, `holy`, `fire`, `nature`, `frost`, `shadow`, `arcane`, `mix`, or `all` (the default: every school in turn). Add `big` for a heavy hit or `burst` for five in a row; `/dd test frost bolt` or `slash` forces frost's frostbolt or its strike |
| `/dd pick` | Fit the effects to another frame: hover it, then `/dd pick` again |
| `/dd frame <FrameName>` | Fit the effects to a frame by its global name |
| `/dd minimap on` or `off` | Show or hide the minimap button (Shift + right-click on it also hides it) |
| `/dd status` | A report to copy into a bug report: version, the frame it found, settings and any errors |
| `/dd debug on` or `off` | Keep a short log of hits and fits for a bug report (off by default) |
| `/dd help` | The list of commands |

The minimap button: left-click opens or closes the options, right-click plays every school in turn, Shift +
right-click hides the button (the **Minimap button** tickbox brings it back).

## How it works

- **No combat log.** Forever addons can't read the combat log, so Dynamic Damage listens to `UNIT_COMBAT` for the
  player: the kind of hit, a critical flag, the amount and a school mask. A hit with several schools plays each.
- **Secret values.** In some situations the client hides numbers from addons. A hidden amount is still shown as the
  hit number (the client can draw it), and every effect that would need to measure it falls back to a standard size.
- **Overlay, not modification.** The effects are textures in Dynamic Damage's own frames, masked to the portrait and
  the health bar and layered just above the player frame (a suite's own strata included), so windows that cover the
  frame cover the effects too. The game's frames are never moved, re-anchored or re-scripted. The two optional hides
  (combat glow, the frame's own hit number) only hide textures the game shows and hides itself, and only while their
  option is on.
- **Frame providers.** For each supported frame a small provider reads where the portrait, health bar and power bar
  are, converts them to one scale, and caches the last good reading in case the bar's position becomes unreadable.
  Effects are drawn relative to the portrait's size, so they fit any frame scale.
- **Light at rest.** Between hits nothing animates: the per-frame update runs only while an effect is playing. With
  **Always on**, a timer four times a second keeps the resting shade with the frame.

## Limitations

- Only the player frame. Target and party frames are not covered.
- Frames other than those listed above work through `/dd pick` only if they have a recognisable portrait and health
  bar; unusual layouts (vertical bars, a portrait far from its bar) get a plainer fit.

## Troubleshooting

- **Effects in the wrong place:** check **Player frame type** (Auto names the look it found). Moving or resizing the
  frame in Edit Mode is followed automatically; `/dd status` shows what was found.
- **Nothing at all:** `/dd test fire`. If that shows, check that the school isn't turned off under Damage types.
- **Anything else:** `/dd debug on`, reproduce it, then `/dd status` and copy the report.

## Reporting bugs

Open an issue on [GitHub](https://github.com/Talotan/DynamicDamage/issues) with the `/dd status` report, the player
frame or UI suite you use, and a screenshot if it's visual.

## Development

The repository holds the addon plus its tests and tools (none of which are in the release zip):

- `tests/`: pytest over the real Lua 5.1 (`lupa`) with a strict stand-in for the WoW API that emulates Forever's
  restrictions. `uv run pytest -q`.
- `dev/preview.py`: renders the effects to PNG frames without the game, for visual checks.
- `tools/make_textures.py`: generates every texture in `media/` from code, so all the art is original and reproducible.

Checks: `uv run pytest -q`, `luacheck . -q`, `uv run forever-lint . --fail-on error`, `stylua --check .`. CI runs the
same on every push; a `v*` tag builds the release with the BigWigs packager.

## Licence

GPL-3.0-or-later; see `LICENSE`. The libraries in `Libs/` (LibStub, CallbackHandler-1.0, LibDataBroker-1.1,
LibDBIcon-1.0) are bundled unmodified for the minimap button and keep their own licences; see `Libs/README.md`.
