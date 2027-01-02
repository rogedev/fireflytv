# Home button test: results

Run on 2027-01-01 on the reference TV: Toshiba AFTKMST12, Fire OS 6.7.1.1 (NS6711/5865), API 25.
The test app was throwaway and has been removed.

## Result

Catching Home works, by a different route than planned. Opening apps quickly after Home does not meet
the plan's target. **The gate is not fully passed: the owner decides whether to go on.**

| Check | Target | Measured | |
|---|---|---|---|
| Home presses caught | 20 of 20 | 20 of 20, then 5 of 5 from Settings | pass |
| Our screen appears, as an overlay | 1 s | median 0.14 s; slowest 0.41 s after the first press | pass |
| First press after installing | 1 s | 2.7 s, and 1.4 s in an earlier trial | miss |
| App not running when Home is pressed | 1 s | 0.33 to 0.93 s, 4 tries | pass |
| Our screen appears, as a normal app | 1 s | 5.05 s, 1 try | fail |
| App opens when picked about 1.5 s after Home | 1 s | 3.2 to 3.6 s, 3 tries | fail |
| App opens when picked 7.5 s after Home | 1 s | about 0.02 s, 2 tries | pass |
| Works after a restart, without opening it first | yes | yes, but a press 51 s after starting took 31 s | partly |
| Memory | 40 MB | 25 MB (clock and one button only) | pass |

Times run from Fire OS starting its own home screen to our first frame. App opening runs from the
center press to the app being resumed; Netflix was already in memory.

## What we learned

- **Accessibility is blocked.** Fire OS silently ignores ADB writes to `enabled_accessibility_services`.
  The command reports success and the value stays `null`. We did not try to get around it.
- **The TV announces Home.** An ordinary app can receive `com.amazon.tv.launcher.HOME_PRESSED` with a
  receiver in its manifest. No accessibility access, and Fire OS starts the app if it is not running.
- **Android holds app starts for 5 seconds after Home.** Anything we start opens at 5.0 s, whenever it
  was picked. An overlay window is exempt, so the grid itself is not delayed.
- **Overlay first, then a normal screen** works: the activity took over 5.0 s after Home and the overlay
  was removed about 0.1 to 0.3 s later.
- **The overlay needs "draw over other apps"**, which ADB can grant:
  `appops set PACKAGE SYSTEM_ALERT_WINDOW allow`. It survived the restart and app updates.
- **The overlay must be removed when a picked app opens.** The test app did not, and covered Netflix.
- **`android.settings.SETTINGS` is a dummy** that returns to Amazon's home.
  `com.amazon.device.settings.action.DEVICE` opens the My Fire TV section.

## Not tested

- The physical remote. Every press was sent over ADB.
- Keyboard, volume bar and Alexa on top of the overlay.
- Whether video or sound from Amazon's home keeps playing under the overlay.
- Other models and Fire OS versions.

## If we go on, the plan changes

- Task 2: `HomePolicy` is no longer needed. Home always opens the grid; `Amazon home` closes it.
- Task 3: `Settings` cannot use `android.settings.SETTINGS`.
- Task 4: a manifest receiver, an overlay and the handover replace the accessibility service. Show
  `Opening Netflix…` while an app start is being held.
- Task 5: grant `SYSTEM_ALERT_WINDOW` instead of editing accessibility settings. Undo only uninstalls.
- Build script: compile with `javac -parameters`, or `d8` 33 crashes on classes from Java 27.
