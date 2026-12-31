# How it works

```mermaid
flowchart LR
    A[Trackpad] --> B[edge_mac.m<br>touches near an edge] --> C[gesture.blood<br>is it a real slide?] --> D[app.blood<br>what should it do?]
    D --> E[Volume, brightness<br>and arrow keys]
    D --> F[Launcher]
```

| File | Holds |
|---|---|
| `gesture.blood` | Tells a slide from a stray touch. Pure, so it is easy to test. |
| `corner.blood` | Spots a double tap in a corner. Also pure. |
| `tour.blood` | The guided tour |
| `app.blood` | The app's state, and what each slide does |
| `settings.blood` | Settings, and saving them |
| `screens.blood`, `launcher.blood`, `widgets.blood` | The interface |
| `sys.blood`, `native/edge_mac.m` | The macOS side: touches, keys, menu bar |

## Asleep until needed

- Once it has permission, nothing polls and no timer runs. A touch that starts on an edge or a corner in use wakes the app; any other is ignored at once.
- The trackpad is released while gestures are paused, the Mac is locked, its screens sleep, or no edge is on.
- The Edges page follows your finger only while its window is in front.

## Safety

- `seal` in `edge_mac.m` puts the app in a macOS sandbox at startup: no network, no child processes, and no writing in your home folder outside its own settings and caches. It cannot be lifted while the app runs.
- `bundle.sh` turns on the hardened runtime, so other programs cannot load code into the app or attach to it to borrow its Accessibility permission.
- There are no secrets in the app. Anyone can read this code, and that gives them no way in.
- It cannot protect a Mac that already runs malware as you.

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

## Release

`./release.sh` builds `dist/Eave.zip` and its checksum. Attach both to a GitHub release; `install.sh` takes the latest one, and refuses any app not signed with the project's certificate. That certificate is not from Apple, so a zip downloaded in a browser is blocked by macOS, while the script's download opens.

The website is the `site` folder: one page with no dependencies. GitHub publishes it whenever a change to that folder reaches `main`.
