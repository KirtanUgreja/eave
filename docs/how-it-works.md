# How it works

```mermaid
flowchart LR
    A[Trackpad] --> B[edge_mac.m<br>touches near an edge] --> C[gesture.blood<br>is it a real slide?] --> D[app.blood<br>what should it do?]
    D --> E[Volume, brightness<br>and arrow keys]
    D --> F[Launcher]
```

| File | Holds |
|---|---|
| `gesture.blood` | Decides whether a touch is a real slide. Pure, so it is easy to test. |
| `corner.blood` | Spots a double tap in a corner. Also pure. |
| `tour.blood` | The guided tour |
| `app.blood` | The app's state, and what each slide does |
| `settings.blood` | Settings, and saving them |
| `screens.blood`, `launcher.blood`, `widgets.blood` | The interface |
| `news.blood` | Offering a newer version |
| `sys.blood`, `native/edge_mac.m` | The macOS side: touches, keys, menu bar, and putting an update in place |
| `host.blood`, `native/edge_win.c` | What differs on Windows, and the Windows side |
| `native/updates_mac.m` | The helper that goes online |

## Asleep until needed

- Once it has permission, nothing polls, and the only timer rings once a day to look for a newer version. A touch that starts on an edge or a corner in use wakes the app; any other is ignored at once.
- The trackpad is released while gestures are paused, the Mac is locked, its screens sleep, or no edge is on.
- The Edges page follows your finger only while its window is in front.

## Safety

- `seal` in `edge_mac.m` puts the app in a macOS sandbox at startup: no network, no child processes, and no writing in your home folder outside its own settings and caches (and its own app, if you keep it there). It cannot be lifted while the app runs.
- `updates_mac.m` is the only part that goes online. It is an app of its own inside Eave.app, so it has none of Eave's permissions. macOS keeps it from reading your home folder, from writing outside one cache folder, and from starting anything but the unzipper. It sends no cookies and nothing about you, though GitHub sees your IP address, as any website does.
- Eave itself puts an update in place, and only if it is whole, signed with this project's certificate, newer than what is running, and able to run on your macOS.
- `bundle.sh` turns on the hardened runtime, so other programs cannot load code into the app or attach to it to borrow its Accessibility permission.
- There are no secrets in the app. Anyone can read this code, and that gives them no way in.
- It cannot protect a Mac that already runs malware as you.

## On Windows

The Windows build is young. It has the edges, corners, launcher, per-app edges and tour. It differs in this:

- It reads a precision touchpad's own reports through Raw Input, which is public and documented. Other touchpads do not work.
- **There is no seal.** Windows has nothing like `seal` that an app can put on itself, so nothing but its own code keeps Eave offline there.
- To ignore touches just after typing, it is told that a key was pressed. It reads the time, and never fetches which key.
- Volume goes through the volume keys. Brightness goes through WMI, and only works on a built-in screen.
- It cannot act while an app that runs as administrator is in front, because Windows forbids it.
- It has no updates, Apple shortcuts or haptics, and its windows are solid, not glass.

```sh
docker build --build-arg ACCEPT_MS_LICENSE=yes -f windows/build.Dockerfile -t eave-win-build windows   # once
./windows/build.sh    # dist/windows/Eave.exe
./windows/test.sh     # runs it under Wine
```

The first line downloads Microsoft's libraries, and accepts their license. Wine cannot draw Eave, and so cannot test slides either, so GitHub also builds and tests each push to the `windows` branch on a real one. Neither has a touchpad: both pretend the touches.

## Work on it

```sh
blood check
./test.sh                           # the Blood tests and the native ones
EG_SHOTS=/some/folder ./test.sh     # also saves every screen as a PNG
```

## The interface

- Every control has its name in words. Icons only support them.
- The trackpad is drawn to scale. Its strips are exactly where a slide counts.
- Liquid Glass is for the window and its top bar. Text sits on nearly solid cards.
- The icon is `icon/AppIcon.icon`, made for Icon Composer. After changing it, run `icon/build.sh`.

## Good to know

- Touches come from Apple's private MultitouchSupport framework. A macOS update could break it, and the App Store does not accept it.
- `bundle.sh` signs with a certificate named **Edgeglide Signing** if your keychain has one, so macOS keeps the permission between builds. Without it, macOS asks again after each rebuild.

## Version

It is written once, in `app.blood`, and every change raises it: `./version.sh patch`, `minor` or `major`. `./test.sh` checks that. So does a commit hook, once you turn it on with `git config core.hooksPath .githooks`.

## Release

First add what is new to `CHANGELOG.md`. `./release.sh` builds `dist/Eave.dmg` for people, `dist/Eave.zip` with its checksum for `install.sh` and updates, and prints the line that publishes them. The release's tag must be `v` and the version, such as `v0.4.0`: once a day, Eave compares it with its own and offers the update. Both that and `install.sh` take the latest release, and refuse any app not signed with the project's certificate. That certificate is not from Apple, so macOS blocks a download from a browser until you press **Open Anyway**, while the script's download opens. `dmg.sh` makes the DMG, and can be tried without a release.

The website, https://eave.byku.dev, is kept in a repository of its own.
