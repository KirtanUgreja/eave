<div align="center">

<img src="site/images/icon.png" width="120" alt="Eave icon">

# Eave

**Your trackpad has edges. Use them.**

Slide one finger along an edge to change the volume or brightness, skip through a video, or open an app.

`macOS 15+` · `Apple silicon` · `2.8 MB download` · `Fully offline` · `MIT`

<br>

<img src="docs/images/tour.gif" width="600" alt="The guided tour: sliding up for volume, choosing from the launcher, then double-tapping a corner">

</div>

## Install

Paste this in Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/KirtanUgreja/eave/main/install.sh | sh
```

Press **Allow** when it asks for Accessibility, its only permission. A short guided tour then shows you every move.

Run the same line again to update. To remove it, end the line with `| sh -s -- --remove`.

<sub>Apple has not checked this app, because that needs a paid developer account. [The script](install.sh) checks that the download is complete and signed by this project before it installs anything.</sub>

## What it does

| | |
|---|---|
| **Right edge** | Volume |
| **Left edge** | Brightness |
| **Bottom edge** | Skip through a video |
| **Top edge** | Launcher: slide to choose, lift to open |
| **Corners** | Double-tap to open an app, run a shortcut, mute, take a screenshot and more |

Any edge can do any of these, or nothing. Each app can have its own edges. The middle of the trackpad works as it always has.

<div align="center">
<br>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/edges-dark.webp">
  <img src="docs/images/edges-light.webp" width="49%" alt="The Edges page, with the trackpad drawn to scale">
</picture>
<img src="site/images/corners.webp" width="49%" alt="The top left corner set to open Google Chrome">
<br><br>
<img src="site/images/quick-launcher.webp" width="520" alt="The launcher with Calendar chosen">
</div>

## Private by design

- **No internet.** When it starts, Eave asks macOS to refuse it every network connection until it quits. A shortcut you add runs in Apple's own app, so that can still go online.
- **No keyboard access.** It asks how long ago you last typed, never what.
- **Asleep until you touch an edge.** It uses almost no CPU at rest, and lets go of the trackpad while your Mac is locked.

## Build it yourself

You need the Xcode Command Line Tools and [Blood](https://blood-lang.org) 0.0.28.

```sh
./bundle.sh && open dist/Eave.app
```

## More

[Website](https://eave-one.vercel.app) · [Using Eave](docs/using.md) · [How it works](docs/how-it-works.md)

<div align="center"><sub>

MIT licence. Written in [Blood](https://github.com/anomalyco/blood). Inspired by [Rimlet](https://www.rimlet.app), and not affiliated with it.

</sub></div>
