<div align="center">

<img src="docs/images/icon.png" width="128" alt="Edgeglide icon">

# Edgeglide

**Put the edges of your trackpad to work.**

Slide one finger along an edge to change the volume or brightness, skip through a video, or open an app.

`macOS 15+` · `Apple silicon` · `4 MB` · `Fully offline`

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/edges-dark.png">
  <img src="docs/images/edges-light.png" width="760" alt="The Edges page: the trackpad drawn to scale, with a named strip on each edge">
</picture>

</div>

## Four edges

| Edge | Slide to |
|---|---|
| **Right** | Change the volume |
| **Left** | Change the brightness |
| **Bottom** | Skip through a video |
| **Top** | Open the launcher |

Any edge can do any of these, or nothing. The middle of the trackpad works as it always has.

## Four corners

Double-tap a corner to open an app, run a shortcut, mute, play or pause, take a screenshot or lock the screen.

<div align="center">
<img src="docs/images/corners.png" width="620" alt="The top left corner set to open Chrome">
</div>

## Different edges for different apps

Give an app its own four edges. They take over while it is in front, and every other app keeps your usual ones.

<div align="center">
<img src="docs/images/apps.png" width="620" alt="Safari with its own edges">
</div>

## Launcher

Slide to choose, lift to open. Fill it with apps, shortcuts and system actions, or let it switch between the apps you have open.

<div align="center">
<img src="docs/images/quick-launcher.png" width="520" alt="The launcher with Calendar chosen">
<br><br>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/launcher-dark.png">
  <img src="docs/images/launcher-light.png" width="49%" alt="Choosing what goes in the launcher">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
  <img src="docs/images/settings-light.png" width="49%" alt="Settings for touch and look">
</picture>
</div>

## Install

You need the Xcode Command Line Tools and [Blood](https://blood-lang.org) 0.0.28. From this folder:

```sh
./bundle.sh
open dist/Edgeglide.app
```

Then press **Allow** when Edgeglide asks for Accessibility. That's it.

## Private by design

No account, no tracking, no network code. Edgeglide notices *when* you type, to ignore stray touches, but never *which* key.

## More

- [Using Edgeglide](docs/using.md): settings and fixes
- [How it works](docs/how-it-works.md): the code, in one page

<div align="center"><sub>

Written in [Blood](https://github.com/anomalyco/blood). Inspired by [Rimlet](https://www.rimlet.app), and not affiliated with it.

</sub></div>
