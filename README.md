# FlareUI Formwise

[Formwise](https://www.curseforge.com/projects/1741632)'s druid form bars built into [FlareUI](https://github.com/malkkav/FlareUI)'s player frame, so the standalone Formwise addon isn't needed.

A companion addon: it depends on FlareUI but edits none of its files, so FlareUI updates don't overwrite it. If an update changes something it relies on, it turns itself off and prints one chat line instead of erroring.

## Features

- **Rows under the player frame's power bar** for the resources it isn't showing:
  - Caster form: the Energy you'd have on entering Cat Form, and the Rage on entering Bear Form (Furor's chance-based Rage drawn faint).
  - Cat Form: Mana and Rage.
  - Bear Form: Mana and Energy.
  
  The frame grows to hold them (out of combat; it can't resize in combat), and the cast bar and auras move down with it.
- **Five-second rule spark** on the Mana row in forms, following the player frame's Five-Second Rule option.
- **Shift cost mark**: a tick on the mana bar at the mana a shift costs, lit while you can afford it.
- **Shift icons**: how many shifts into each form your mana pays for. Placed in FlareUI's Edit Mode; can fade and hide with the player frame.
- **Furor**: read from talents, worked out from your shifts, or set by hand.
- A **Formwise** page in the FlareUI panel (Combat group) for all of it.

Safe in combat: secret values only go to `SetValue`/`SetMinMaxValues`/`string.format`.

## Install

1. Install FlareUI.
2. Copy this folder to `World of Warcraft/_forever_/Interface/AddOns/FlareUI_Formwise`.
3. Disable the standalone Formwise addon, and turn off FlareUI's own *Mana on Shapeshift* (or mana shows twice).

## Updating Formwise's logic

`Formwise/Model.lua` and `Formwise/Player.lua` are copied verbatim from Formwise. When Formwise updates, run `./sync.sh [path/to/Formwise]` to copy them over again. `Tracker.lua` is lifted from Formwise's `Core.lua` by hand.

## License

MIT. Formwise's logic is by kragtenb under MIT, see `LICENSE-Formwise.txt`. [FlareUI](https://github.com/malkkav/FlareUI) is by Malkkav under MIT.

## Releasing

Bump `## Version:` in the `.toc` (the build stamps the tag's version in anyway), commit, then tag and push:

```
git tag v1.0.1 && git push origin main v1.0.1
```

The Release workflow builds `FlareUI_Formwise-v1.0.1-forever.zip` and attaches it to a GitHub release, which WowUp installs from.
