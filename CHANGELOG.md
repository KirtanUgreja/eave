# Changelog

What is new in each release, newest first. Every change raises the version, but only some versions are released, so numbers can be missing here.

## 0.7.0, for testing

1 January 2027 · [Download](https://github.com/KirtanUgreja/eave/releases/tag/v0.7.0)

A test release. Eave does not offer it as an update, and the normal download is still 0.6.0.

- **Windows, for the first time.** It has the edges, corners, launcher, per-app edges and tour. It has only been tested with pretend touches, never on a real touchpad. [What is different there](docs/how-it-works.md#on-windows).
- **Intel Macs.** The Mac app now runs on both kinds of Mac. Nobody has tried it on a real Intel Mac yet.

If you try either, [say how it went](https://github.com/KirtanUgreja/eave/issues/new/choose), also when everything works.

## 0.6.0

1 January 2027 · [Download](https://github.com/KirtanUgreja/eave/releases/tag/v0.6.0)

- **A DMG.** Download it, drag Eave to Applications, and allow it once in System Settings. You no longer need Terminal. The [README](README.md#install) has the steps.
- **Fixed:** an update could wait for ever if macOS did not answer when Eave started its update helper.

## 0.4.0

31 December 2026 · [Download](https://github.com/KirtanUgreja/eave/releases/tag/v0.4.0)

- **New look.** Every screen is redrawn, in light and dark, and each action has its own colour. For one colour everywhere, pick Ember in **Settings → Color**.
- **Updates.** Eave offers a new version, and installs it when you press **Update**. A small separate helper asks GitHub once a day. You can turn that off in **Settings → Updates**.
- **Easier to read.** Text keeps its contrast over any background.
- **Reduce Motion** is followed everywhere, not only in the guided tour.
- **Fixed:** a setting changed just before you closed the window was not saved until you quit Eave, and neither was anything you changed after it.

To come from 0.3.0, run the [install line](README.md#install) once more. From 0.4.0 on, Eave can update itself.

## 0.3.0

31 December 2026 · [Download](https://github.com/KirtanUgreja/eave/releases/tag/v0.3.0)

The first public version.

- Slide along an edge for volume, brightness, skipping video or the launcher
- Double-tap a corner to open an app or run an action
- Give each app its own edges
- Learn every move in a guided tour, and replay it at any time
