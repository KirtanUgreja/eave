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
| `app.blood` | The app's state, and what each slide does |
| `settings.blood` | Settings, and saving them |
| `screens.blood`, `launcher.blood`, `widgets.blood` | The interface |
| `sys.blood`, `native/edge_mac.m` | The macOS side: touches, keys, menu bar |

Touches in the middle of the trackpad never wake the app, unless the Edges page is open, which shows your finger.

## Work on it

```sh
blood check
blood test
EG_SHOTS=/some/folder blood test    # also saves every screen as a PNG
```

## The interface

- Every control has its name in words. Icons only support them.
- The trackpad is drawn to scale. Its strips are exactly where a slide counts.
- Liquid Glass is for the window and its top bar. Text sits on nearly solid cards.
- The icon is `icon/AppIcon.icon`, made for Icon Composer. After changing it, run `icon/build.sh`.

## Good to know

- Touches come from Apple's private MultitouchSupport framework. A macOS update could break it, and the App Store does not accept it.
- `bundle.sh` signs the app for your own Mac only. To share a build, set `SIGN_ID` to a Developer ID certificate and notarize the app.
