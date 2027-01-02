# Fire TV launcher: design

Approved in conversation on 2027-01-01.

## Why

Amazon's home screen is full of ads and clutter. The owner wants a clean screen that shows their apps.

## Goals

- One still screen: clock, favorite apps, then All apps, Settings and Amazon home.
- Hold the center button on an app to move or hide it.
- The Home button opens this screen.
- Fire TV Monitor installs it, and "Undo All Changes" removes it.
- It stays tiny: the reference TV has 1.5 GB of memory.

## Non-goals

- Freeing memory. Amazon's home screen stays installed and may keep running.
- Recommendations, search, widgets, themes, video, or any internet access.
- Support in `firefly.py`, for now.

## Anti-goals

- Leaving someone without a working home screen. `com.amazon.tv.launcher` is never turned off.
- Trapping someone in our launcher. "Amazon home" must always reach the original.

## Constraints

- No root. The reference TV is a Toshiba AFTKMST12 on Fire OS 6.7 (Android 7.1, API 25).
- Fire OS blocks replacing the default launcher, and updates may break Home button detection.
- Everything is driven by the remote's arrows and center button.

## Approaches

1. **On top of Amazon's home screen (chosen).** An accessibility service notices Home and opens our
   screen. Reversible and needs no root. Amazon's screen may flash first.
2. **Turn off Amazon's launcher.** No flash, but reported blocked by Fire OS updates, and a failure
   could leave the TV without a home screen. This project already protects that package.
3. **An ordinary app, with no Home button.** Most robust, but the ads return on every Home press.
   This is the fallback if the test below fails.

## First step: a throwaway test

Before building the real launcher, test on the TV: can the Mac enable the accessibility service over
ADB, is Home detected every time, how long is the flash, does it survive a restart, and how much memory
does it use? If Home detection works poorly, stop and ask the owner whether approach 3 is worth having.

## Left to the builder

Language, project layout, colors and spacing, as long as the app stays small.

## Changed by the test (2027-01-01)

The accessibility service in approach 1 is blocked by Fire OS. Instead an ordinary app hears the TV's
own Home announcement and draws over Amazon's screen. Apps picked within 5 seconds of Home open when the
5 seconds are up; the owner accepted that. See `2027-01-01-home-button-test.md`.
