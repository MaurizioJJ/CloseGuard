<p align="center"><img src="docs/icon.png" width="128" alt="CloseGuard icon"></p>

<h1 align="center">CloseGuard</h1>

<p align="center">
A small menu-bar app that asks before a window closes.<br>
Choose the apps to protect. A click on their red close button then asks first.
</p>

<p align="center"><img src="docs/settings.png" width="420" alt="CloseGuard settings window"></p>

## Why

The red close button is next to the yellow and green buttons, and it is easy to
click it by mistake. In some apps, a closed window loses work: an editor with a
terminal, a browser window with many tabs, a chat in progress.

CloseGuard asks **"Close this window?"** when you click the close button of a
protected app. Click **Close** to close it, or **Cancel** to keep it open.

> **Disclaimer:** CloseGuard is a hobby project, written with a lot of help
> from AI ("vibe coded"). It is free and comes with no warranty. It watches
> only clicks on the red close button. It does not catch **⌘W** or
> **File › Close**.

## What you need

| | |
| --- | --- |
| Mac | Apple silicon or Intel |
| macOS | 14 Sonoma or later. Real clicks are tested on 15, 26 and 27. |
| Permission | Accessibility. New installs on macOS 27.3 or later: System & App Protection Override |
| Disk space | About 1 MB |

## Install

1. Download [`CloseGuard.dmg`](https://github.com/MaurizioJJ/CloseGuard/releases/latest/download/CloseGuard.dmg)
   (all versions: [Releases page](https://github.com/MaurizioJJ/CloseGuard/releases)), open
   it, and drag **CloseGuard** into **Applications**.
2. Open it from Applications. macOS says it cannot check the app, because the
   app is not notarized by Apple. Click **Done**, then open **System Settings ›
   Privacy & Security**, scroll down, and click **Open Anyway**.
3. CloseGuard needs your permission. Its window shows an orange box with the
   steps until it works, and the menu-bar icon is a warning triangle:
   - **macOS 27.2 and earlier:** open **System Settings › Privacy & Security ›
     Accessibility** and turn on **CloseGuard**.
   - **macOS 27.3 and later:** open **System Settings › Privacy & Security ›
     System & App Protection Override**, click **+**, add **CloseGuard**, and
     allow it for the apps you want to protect. If you gave permission before
     you updated macOS, it stays.

   CloseGuard starts to work within 2 seconds. You do not need to open it again.

**Build from source instead** (needs the Xcode Command Line Tools,
`xcode-select --install`):

```sh
git clone https://github.com/MaurizioJJ/CloseGuard.git
cd CloseGuard
./Scripts/package-app.sh
```

The script builds the app, installs it to `/Applications/CloseGuard.app` and
opens it.

## Use

The settings window opens when you start CloseGuard. To open it again, click
the CloseGuard icon in the menu bar and choose **Settings…**, or open
CloseGuard again from Spotlight or Applications. This also works when a menu
bar tool (for example Bartender) hides the icon.

1. Click **+** and choose a running app, or **Choose from Applications
   folder…**.
2. To remove an app, select it and click **−** (or press Delete).
3. **Open at login** starts CloseGuard with your Mac.
4. **Info** shows a short help text. **Version** opens the releases page.

The question opens on the desktop and the display of the window you are
closing, also in full screen. **Option**-click the close button to close all
windows of the app: CloseGuard asks once. As with any button, move the pointer
away before you let go to cancel the click.

If the permission is lost, the menu-bar icon turns into a warning triangle.

## How it works

- CloseGuard watches left mouse clicks with a macOS event tap.
- When you click in a window of a protected app, it asks the Accessibility API
  which element is under the pointer. Clicks in other apps do not wait for this. If the element is the close button of a protected app, CloseGuard
  holds the click and asks you.
- If you click **Close**, CloseGuard presses the close button for you.
- If an app does not answer in time (at most 0.6 seconds), CloseGuard lets the click
  through, so a frozen app does not block your mouse.
- **Privacy:** CloseGuard sends nothing over the network. It keeps no record
  of your clicks.

| File | Contents |
|------|----------|
| `main.swift` | The whole app |
| `Packaging/Info.plist` | App bundle settings |
| `Scripts/package-app.sh` | Build, sign and install. `CLOSEGUARD_OUTPUT=<folder>` builds the download version. |
| `Scripts/make-icon.swift` | Draws the app icon |
| `Tests/run.sh` | Clicks real windows on GitHub's Macs, on every change |
| `Tests/first-install.sh` | Shows on your Mac what a new user gets |

## Permissions after an update

The download version is signed ad hoc, not with an Apple certificate. Each new
version has a new signature, so macOS may forget the Accessibility permission:

1. Open **System Settings › Privacy & Security › Accessibility** (macOS 27.3 or
   later: **System & App Protection Override**).
2. Select **CloseGuard** and click **−** to remove it.
3. Click **+** and add `/Applications/CloseGuard.app` again.

macOS may also ask again whether the app can run. Click **Open Anyway** in
**System Settings › Privacy & Security**.

## What it puts on your Mac

- The app: `/Applications/CloseGuard.app` (about 1 MB).
- Your list of protected apps: `~/Library/Preferences/io.github.mauriziojj.closeguard.plist`.
- A short log of starts, permission changes and errors, and of which app opened
  CloseGuard again: `~/Library/Logs/CloseGuard.log`.
- If you turn on **Open at login**, macOS lists it under **System Settings ›
  General › Login Items**.

## Uninstall

1. Open the settings window and turn off **Open at login**.
2. Click the menu-bar icon and choose **Quit CloseGuard**.
3. Drag **CloseGuard** from Applications to the Bin.
4. Optional: remove it from **System Settings › Privacy & Security ›
   Accessibility**, and run these commands in Terminal:
   ```sh
   defaults delete io.github.mauriziojj.closeguard
   rm ~/Library/Logs/CloseGuard.log
   ```

## Support

CloseGuard is free. If it helps you, you can buy me a coffee:

<a href='https://ko-fi.com/W2T22BGQGD' target='_blank'><img height='36' style='border:0px;height:36px;' src='https://storage.ko-fi.com/cdn/kofi6.png?v=6' border='0' alt='Buy Me a Coffee at ko-fi.com' /></a>

## License

MIT, Copyright (c) 2026 MaurizioJJ. See [LICENSE](LICENSE). CloseGuard is not affiliated with Apple.
