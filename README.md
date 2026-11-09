# Eye Break

Eye Break is a macOS menu-bar app that covers every connected display on a timer and asks you to pause for one minute. The rest screen is a slow Milky Way, with a stopwatch, a skip control, and a short reminder to drink water and take a walk.

By CortexRipper.

![Eye Break covering the screen for one minute](screenshots/break-screen.png)

## Install

Build the disk image, then open it:

```sh
./package.sh
open dist/EyeBreak-1.0.dmg
```

Drag **Eye Break** onto **Applications** and open it once. The app is signed with a Developer ID and is not notarized, so the first open is from the right-click menu: **Open**, then **Open** again.

The app has no Dock icon. Look for the eye in the menu bar. The first launch turns on **Start at Login**.

## During a break

The screen says **Pause your work** and **Have a healthy break**. A stopwatch counts up to one minute. Under it: **Drink water · Take a walk**, and a reminder to look far away from the screen.

**Skip** is at the bottom left. Escape skips too. **By CortexRipper** is at the bottom right, with a small **Contribute** link above it. Contribute opens [the repository](https://git.pubmatic.com/sourabh-edake/EyeBreak) and skips the break. When the minute ends, a short sound plays and the screen says you can look back.

Every connected display gets the same scene. A display plugged in during the minute is covered as well.

## Menu

The eye menu shows the time until the next break.

- **Take a Break Now** starts a rest immediately.
- **Every** sets the gap. Choices are 15, 30, 45, 60, 90, and 120 minutes, or a custom value from 1 to 240 minutes. The default is 1 hour. The rest itself stays one minute.
- **Start at Login** opens Eye Break when you sign in.
- **Pause Reminders** stops automatic popups until you resume them.
- **Quit Eye Break** leaves the menu bar.

If the Mac is asleep or the screen is locked when a break is due, the rest waits until you are back. After the computer has been off for longer than one interval, the next break starts a fresh hour instead of appearing at login.

## Build

Requires macOS 14 or later. `./package.sh` builds a universal app (Apple silicon and Intel), signs it with **Developer ID Application: Sourabh Edake (3HZYXA495C)**, installs it to `~/Applications`, and writes `dist/EyeBreak-1.0.dmg`.

`./build.sh` only builds, signs, and installs. `build/` and `dist/` are local output and are not part of this repository.
