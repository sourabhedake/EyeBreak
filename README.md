# Eye Break

Eye Break is a macOS menu-bar app that covers every connected display on a timer and asks you to pause for one minute. The rest screen is a slow Milky Way, with a stopwatch, a skip control, and a short reminder to drink water and take a walk.

By CortexRipper.

![Eye Break covering the screen for one minute](screenshots/break-screen.png)

## Install

Build the disk image, then open it:

```sh
./package.sh
open dist/EyeBreak-2.1.dmg
```

Drag **Eye Break** onto **Applications** and open it. The disk image is Developer ID signed and notarized.

The app has no Dock icon. Look for the eye in the menu bar. The first launch turns on **Start at Login**.

## During a break

The screen says **Pause your work** and **Have a healthy break**. At the top, today and this week each show Done, Skipped, and Snoozed with a number. Beside them, one creative-thinking module changes with each rest. The version is at the top right. A stopwatch counts up to one minute. Under it: **Drink water · Take a walk**, and a reminder to look far away from the screen. With **20-20-20** on, the rest is 20 seconds and the screen says to look 20 feet away.

**Skip** is at the bottom left, with **5 min** and **10 min** snooze beside it. Escape skips too. Snooze closes the rest and asks again after that many minutes, instead of waiting out the full gap. **By CortexRipper** is at the bottom right, with a small **Contribute** link above it. Contribute opens [the repository](https://github.com/sourabhedake/EyeBreak) and skips the break. When the rest ends, a short sound plays and the screen says you can look back.

A live meeting holds the rest back. Eye Break waits while Zoom, Teams, Webex, FaceTime, or Chime is in front, while the camera or the screen is being captured, or while the microphone is in use during one of those calls. Slack and Discord count only when they are the frontmost app. The menu says it is waiting. **Take a Break Now** still covers the screen if you want it to. The rest appears on its own after the meeting ends.

Every connected display gets the same scene. A display plugged in during the rest is covered as well.

## Menu

The eye menu shows the time until the next break. Today's and this week's counts stay on this Mac and appear on the rest screen, labeled Done, Skipped, and Snoozed.

- **Take a Break Now** starts a rest immediately, including during a meeting.
- **Snooze** postpones the next rest by 5 or 10 minutes.
- **Every** sets the gap. Choices are 15, 30, 45, 60, 90, and 120 minutes, or a custom value from 1 to 240 minutes. The default is 1 hour. The rest itself stays one minute.
- **20-20-20** is optional. On, the gap is 20 minutes and the rest is 20 seconds. Off, the previous gap and the one-minute rest return. Choosing a different gap turns this off.
- **Start at Login** opens Eye Break when you sign in.
- **Pause Reminders** stops automatic popups until you resume them.
- **Check for Updates…** looks at [the internal disk image](http://10.172.130.104/public/EyeBreak.dmg). If that copy is newer, Eye Break asks before installing it and reopening.
- **Quit Eye Break** leaves the menu bar.

If the Mac is asleep or the screen is locked when a break is due, the rest waits until you are back. After the computer has been off for longer than one interval, the next break starts a fresh hour instead of appearing at login.

## Build

Requires macOS 14 or later. `./package.sh` builds a universal app (Apple silicon and Intel), signs it with **Developer ID Application: Sourabh Edake (3HZYXA495C)**, installs it to `~/Applications`, and writes `dist/EyeBreak-<version>.dmg`. Notarize and staple that disk image before sharing it. The current version is 2.1. Copy the stapled image to `http://10.172.130.104/public/EyeBreak.dmg` when a newer build should be offered to the team.

`./build.sh` only builds, signs, and installs. `build/` and `dist/` are local output and are not part of this repository.
