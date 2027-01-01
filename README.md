<div align="center">

<a href="https://eave.byku.dev"><img src="docs/images/banner.png" width="1000" alt="4 edges. Slide along your trackpad for volume, brightness and more. Eave is free and open source, for your Mac. Try it online."></a>

# Eave

Slide along the edges of your Mac's trackpad to change the volume or brightness, skip through a video, or open an app.

Free, open source and written in [Blood](https://blood-lang.org). A 2.5 MB download for Apple silicon Macs with macOS 15 or later. There are [test versions](#windows-and-intel-macs) for Windows and Intel Macs.

<a href="https://eave.byku.dev"><img src="docs/images/film.webp" width="800" alt="The Eave film. A finger slides along each edge of a trackpad to change the volume and brightness, skip ahead and open an app."></a>

[Watch with sound](https://eave.byku.dev) &nbsp;·&nbsp; [User guide](docs/using.md) &nbsp;·&nbsp; [Get help](SUPPORT.md) &nbsp;·&nbsp; [**♥ Sponsor**](#help-me-make-more-free-apps)

</div>

## Install

### [Download Eave.dmg](https://github.com/KirtanUgreja/eave/releases/latest/download/Eave.dmg)

1. Open `Eave.dmg` and drag Eave to **Applications**.
2. Open your Applications folder and double-click Eave. macOS blocks it the first time. Press **Done**, not Move to Trash.
3. Now open **System Settings → Privacy & Security**, scroll down to **Security** and press **Open Anyway**.
4. Enter your Mac's password. If macOS asks once more, press **Open**.
5. Press **Allow** when Eave asks for Accessibility, its only permission. macOS 27.3 and later may call it **System & App Protection Override**.

**No Open Anyway button?** It only appears after you try to open Eave and macOS blocks it, and it goes away after about an hour. Do step 2 again, then look again. Leave **Allow applications from** as it is.

You approve Eave once. After that it opens normally, and a short guided tour shows you every move.

> [!NOTE]
> macOS blocks Eave at first because Apple has not checked it. That needs a paid developer account. Only approve apps you trust: all of Eave's code is here to read.

<details>
<summary>Install with Terminal instead</summary>

```sh
curl -fsSL https://raw.githubusercontent.com/KirtanUgreja/eave/main/install.sh | sh
```

[The script](install.sh) checks that the download is complete and signed by this project before it installs anything, and you can skip steps 1 to 4. macOS 26.4 and later may warn you about pasting into Terminal.

</details>

To remove Eave, quit it and delete it from Applications.

### Windows and Intel Macs

These are test versions. **Nobody has tried either on real hardware yet.** If you're the first, please test it on your machine and [open an issue](https://github.com/KirtanUgreja/eave/issues/new/choose) to say how it went, even if everything worked.

- **[Eave.exe](https://github.com/KirtanUgreja/eave/releases/download/v0.7.0/Eave.exe)** for 64-bit Windows 11 and a precision touchpad. Open it; there is nothing to install. It isn't signed, so Windows may warn you: press **More info**, then **Run anyway**. It has only been tested with pretend touches. [What is different on Windows](https://github.com/KirtanUgreja/eave/blob/windows/docs/how-it-works.md#on-windows).
- **[Eave-Intel-test.dmg](https://github.com/KirtanUgreja/eave/releases/download/v0.7.0/Eave-Intel-test.dmg)** for Intel Macs with macOS 15 or later. Follow the steps above.

There is no Linux version.

## Help me make more free apps

> [!IMPORTANT]
> **I want to keep making small, free Mac apps, and I want anyone to be able to open them.**
>
> Today macOS blocks Eave the first time you open it, and you have to approve it in System Settings. That puts many people off.
>
> An Apple developer account would fix that. It costs $99 a year, and one account covers every app I make. Each one would simply open: download it, drag it, done.
>
> If Eave makes your day a little easier, you can help make the next app easier for everyone. Sponsorship is by email only: **[ugrejakirtan0@gmail.com](mailto:ugrejakirtan0@gmail.com)**.

## What each edge does

Your fingers are already on the trackpad, so there is no key to look for and no icon to aim at.

| Move | Result |
|---|---|
| Slide on the **right** edge | Changes the volume |
| Slide on the **left** edge | Changes the brightness |
| Slide on the **bottom** edge | Skips through a video |
| Slide on the **top** edge, then lift | Opens the app you stopped on |
| Double-tap a **corner** | Opens an app, runs a shortcut, mutes, takes a screenshot and more, once you choose what |

Away from the edges, your trackpad behaves normally. You can give any edge a different job or none, and give each app its own set.

<div align="center">
<br>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/edges-dark.webp">
  <img src="docs/images/edges-light.webp" width="49%" alt="The Edges page, with the trackpad drawn to scale and a finger on the volume edge">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/apps-dark.webp">
  <img src="docs/images/apps-light.webp" width="49%" alt="Maps, Calendar and Notes, each with edges of its own">
</picture>
<br>
<sub>Left: what the right edge does. Right: Maps, Calendar and Notes with edges of their own.</sub>
<br><br>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/launcher-dark.webp">
  <img src="docs/images/launcher-light.webp" width="520" alt="The launcher, with Calendar chosen">
</picture>
<br>
<sub>The launcher, on the top edge.</sub>
</div>

## Privacy

- **Eave never goes online.** It asks macOS to refuse it every network connection. A shortcut you add runs in Apple's app, so that can still go online.
- **A separate helper looks for updates.** Once a day it asks GitHub for the newest version's number, and sends nothing about you. You can turn it off under **Settings → Updates**.
- **It cannot see what you type.** It only asks macOS how long ago you last typed, to ignore stray touches.
- **It rests until you touch an edge.** It lets go of the trackpad while your Mac is locked.

[How it works](docs/how-it-works.md) shows where each of these is in the code.

## Small, and written in Blood

Eave is written in [Blood](https://blood-lang.org), a new language from the makers of [OpenCode](https://opencode.ai). The app is about 3,100 lines of it, with some Objective-C to reach the trackpad.

| Mac download | Size |
|---|---|
| **Eave** 0.6.0 | **2.5 MB** |
| [Rimlet](https://www.rimlet.app) 1.0.5, the app that inspired it | 14.9 MB |

<sub>Checked on 1 January 2027. Rimlet also runs on Intel Macs, which accounts for some of the difference.</sub>

## Where the project stands

Eave is new, and one person looks after it. Two things could cause trouble:

- It reads touches through a private part of macOS. A macOS update could break that until there is a fix.
- It is written in [Blood](https://blood-lang.org), a young language that still changes between versions.

What comes next:

- **Windows and Intel Macs.** Both have a [test version](#windows-and-intel-macs). They need people to try them on real hardware.

The [changelog](CHANGELOG.md) lists what is new in each release.

## Build it yourself

You need the Xcode Command Line Tools and Blood 0.0.28.

```sh
git clone https://github.com/KirtanUgreja/eave.git
cd eave
./bundle.sh
open dist/Eave.app
```

## Help and contribute

- [Get help](SUPPORT.md) if something does not work.
- [Contribute](CONTRIBUTING.md) a bug report, an idea or a change.
- [Report a security problem](SECURITY.md) in private.

Eave has an [MIT licence](LICENSE). It is inspired by [Rimlet](https://www.rimlet.app), and not affiliated with it.
