# Cursor Stamina Bar for Queen's Domain

A UE4SS Lua mod for **Queen's Domain**. The stamina bar sits in the top-left corner, under the health bar, so in a fight you have to look away from the action to check it. Cursor Stamina Bar draws a copy of it as a half circle around the crosshair.

## What it does

- A half-circle stamina bar around the crosshair, filled exactly like the original one.
- Same colours as the original bar, including the attack charge.
- A thin stone frame made from the game's own bar texture.
- Shows and hides together with the game's HUD.
- Size, thickness, position, direction and opacity are set in the config.
- F7 hides or shows the arc.

## Install

1. Install [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS/releases) (v4.0.0 or later) into `QueensDomain\Binaries\Win64`, next to `QueensDomain-Win64-Shipping.exe`.
2. Put the `CursorStaminaBar` folder into `QueensDomain\Binaries\Win64\ue4ss\Mods\`.

From a clone of this repository you can run `install.ps1` instead of step 2: it finds the game in your Steam libraries (or takes `-GameDir`, or `GameDir` from `local.psd1`) and keeps an existing `config.lua`.

## Configuration

`ue4ss\Mods\CursorStaminaBar\Scripts\config.lua`. Sizes are in UI units: at 1920×1080 one unit is one pixel. Restart the game after editing.

| Key | Default | Meaning |
|---|---|---|
| `Radius` | `33` | distance from the crosshair to the middle of the bar |
| `BarThickness` | `7` | thickness of the bar itself |
| `FrameThickness` | `3` | thickness of the stone frame, `0` = no frame |
| `ArcDegrees` | `180` | length of the arc in degrees |
| `ArcCenterAngle` | `90` | where the arc is: `90` below, `270` above, `180` left, `0` right |
| `Reverse` | `false` | fill direction |
| `OffsetX`, `OffsetY` | `0` | offset of the arc, if the crosshair is not exactly centred |
| `Opacity` | `0.8` | opacity of the arc, `0`..`1` |
| `Segments` | `48` | number of slices the arc is made of (smoothness) |
| `ToggleKey` | `"F7"` | key that hides or shows the arc, `nil` = none |
| `Debug` | `false` | write service messages and the bar's values to `ue4ss\UE4SS.log` |

## How it works

The original bar is two images in the HUD: a stone background and a fill drawn by a material that the game drives every frame. The mod cuts the bar into thin slices (`FSlateBrush.UVRegion`), puts each slice on a circle and turns it along the curve. The fill uses its own instances of the game's material with the game's parameters copied every frame, and the amount of fill is drawn by geometry, so the edge stays clean. The frame comes from the health bar's texture. The arc is rendered inside a `RetainerBox`, so the opacity applies to it as a whole.

Errors always go to `ue4ss\UE4SS.log` with the prefix `[CursorStaminaBar]`; with `Debug = true` service messages and the bar's values go there too. When reporting a problem, please attach that log.

## License

MIT © absurdmane, see [LICENSE](LICENSE).
