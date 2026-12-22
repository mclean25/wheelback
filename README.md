<img src="Wheelback.png" width="112" alt="Wheelback logo">

# Wheelback

Menu bar utility for Alex's Bluetooth Logitech MX Master 3S. The filled mouse means
reversal is enabled. Open the menu for the status, a count since launch, Pause and Quit.
Scroll with the top wheel to increase the count. Trackpad gestures and the thumb
wheel alone should leave it unchanged.

`main.blood` matches the mouse and reverses vertical deltas. `Mac.m` connects the
Blood static library to CoreGraphics, IOKit and AppKit. It subscribes only to
scroll events. It uses two undocumented macOS functions to identify the sender;
if the OS omits that information, it leaves the event alone. No keyboard hooks,
network client, analytics, updater or persistent event logs. Accessibility is a
broad macOS permission. Review both source files before granting it.

## Build

On Apple silicon with Blood 0.0.19 and Xcode Command Line Tools:

```sh
bash build.sh
```

This checks and tests Blood, builds `build/Wheelback.app`, signs it locally and
tests synthetic line and pixel scrolling without posting input. To test device
matching, pass the current mouse **service** RegistryID from `hidutil list`:

```sh
build/Wheelback.app/Contents/MacOS/Wheelback --test 0xYOURID
```

Quit before replacing `/Applications/Wheelback.app`. A rebuild can require removing
and re-adding Wheelback in System Settings → Privacy & Security → Accessibility.
The login agent opens the app once at login. Quit persists until the next login.

## Remove

Quit Wheelback, revoke its Accessibility permission, then run:

```sh
launchctl bootout "gui/$UID/sh.mclean.Wheelback"
rm ~/Library/LaunchAgents/sh.mclean.Wheelback.plist
```

Move the app to Trash. To restore the previous LinearMouse setup on this Mac:

```sh
cd ~/Library/LaunchAgents
mv local.alex.linearmouse.plist.disabled local.alex.linearmouse.plist
launchctl bootstrap "gui/$UID" "$PWD/local.alex.linearmouse.plist"
```
