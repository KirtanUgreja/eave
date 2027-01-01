# Using Eave

## Forgot a move?

Choose **Guided Tour** from the menu bar icon, or **Settings → Start Tour**. It shows each move and waits for you to make it. The volume and brightness really change; nothing opens.

## Set up an edge

Open **Edges** and click a strip on the trackpad. Choose what it does, then its direction, speed and size. The strips are drawn to scale, so you can see exactly where a slide counts.

## Set up a corner

On **Edges**, click a corner of the trackpad and choose what a double tap does. Tap lightly, twice: pressing the trackpad in still counts as a normal click. Corners do the same thing in every app.

If **Tap to click** is on in System Settings, a double tap also clicks whatever is under the pointer.

## Give an app its own edges

On **Edges**, press **Add App…** and choose it. It starts with a copy of your usual edges, and your changes apply only while that app is in front. **Remove Setup** goes back to the usual ones.

## Update

When there is a new version, Eave offers it once: in its window, or on a small card at the top right of the screen. Press **Update**, and a few seconds later it reopens as the new version, with your settings.

**Later** puts it off. It stays in the menu bar icon's menu and under **Settings → Updates**, where you can also look right away or turn the daily check off.

Versions before 0.4.0 cannot update themselves. For those, [download Eave](../README.md#install) again.

## Fixes

| Problem | Try |
|---|---|
| macOS will not open Eave | Press **Done**. Only then press **Open Anyway** in **System Settings → Privacy & Security**, under **Security**. The button only appears after you try to open Eave, and goes away after about an hour. If it is not there, open Eave again. |
| Nothing happens | Check the switch at the top right, then **Settings → Permission**. If **Only work while I hold** is set, hold that key. |
| It is allowed, but still nothing | In **System Settings → Privacy & Security → Accessibility** (**System & App Protection Override** on some newer versions of macOS), remove Eave with **−**, then press **Allow** in the app again. |
| An edge reacts by accident | Choose **Firm** in Settings, make the edge narrower, or require a key. |
| An edge reacts too late | Lower **Starts after sliding**, or choose **Off** for accidental touches. |
| A video does not skip | Add the player under **Settings → Skip video**. It must use the arrow keys. |
| An update does not work | The card says why. Eave has to be in Applications, not in the DMG. The [README](../README.md#install) always has the newest version. |
| The window is gone | Choose **Settings…** from the menu bar icon, or open the app again. |

## Remove it

Quit Eave and delete it from Applications. If you use Terminal, the [install line](../README.md#install) with `| sh -s -- --remove` at the end does the same. Your settings are in `~/Library/Application Support/Eave`.
