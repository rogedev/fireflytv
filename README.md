# fireflytv

Make a slow Fire TV faster from your Mac, see what is using its memory, and undo any of it.

![Fire TV Monitor showing live memory, swap and processor use, and the apps using the most memory](docs/monitor.png)

There are three parts:

- **Fire TV Monitor**, a native Mac app. It finds the Fire TVs on your Wi-Fi, shows live memory use,
  and lets you choose what to turn off.
- **Firefly Home**, an optional launcher for the TV: your apps in a plain grid, without ads. Fire TV
  Monitor installs it.
- **firefly.py**, a command-line version of the cleanup.

None of them needs root. Apps are turned off, not deleted.

## Does it help?

On the TV this was built for, a Toshiba Fire TV with 1.5 GB of memory on Fire OS 6:

| | Before | After cleanup and a restart |
|---|---|---|
| Memory available | 211 MB | 270 MB |
| Swap used | 456 MB | 39 MB |
| Free storage | 617 MB | 935 MB |

That is one TV, and the restart did part of the work. It cannot make the hardware faster.

## Set up the TV

1. Open **Settings → My Fire TV → About**. On some models it is **Device & Software**.
2. Highlight the TV's name and press the center button 7 times.
3. Go back, open **Developer Options** and turn on **ADB Debugging**.
4. When you first connect, choose **Always allow from this computer** on the TV.

Turn ADB Debugging off again when you finish. The changes stay.

## Fire TV Monitor

You need macOS 14 or later, on an Apple silicon or Intel Mac.

1. Install `adb`, which the app uses to talk to the TV. With [Homebrew](https://brew.sh):

   ```bash
   brew install android-platform-tools
   ```

2. **[Download Fire TV Monitor](https://github.com/rogedev/fireflytv/releases/latest/download/Fire-TV-Monitor.zip)**,
   unzip it and move the app to Applications.
3. Open it. macOS blocks it the first time because the app is not notarized by Apple. Go to
   **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. If macOS asks, let it find devices on your local network.

The download is built by [GitHub Actions](.github/workflows/release.yml) from the code in this repository.
To build it yourself instead, you need Xcode, Java 11 or later and the Android SDK (build-tools and a
platform):

```bash
git clone https://github.com/rogedev/fireflytv.git
cd fireflytv
monitor/build.sh
open "monitor/Fire TV Monitor.app"
```

- **TVs** lists the Fire TVs on your Wi-Fi, including ones where ADB Debugging is still off.
- **Clean Up** shows what can be turned off. Tracking, ads and tutorials are selected at first.
  Amazon apps, Alexa and installed apps are left for you to choose.
- **Undo All Changes** turns everything back on and removes the launcher. Each TV has its own record, by serial number, in
  `~/Library/Application Support/Fire TV Monitor`, so undo from the same Mac.

The totals refresh every 2 seconds. The app list refreshes only when you ask, because reading it keeps
the TV busy for several seconds.

## Firefly Home

![Firefly Home showing a grid of apps, with All apps, Settings and Amazon home below](docs/launcher.png)

Press Home and you get your apps instead of Amazon's home screen. To install it, open **Clean Up** in
Fire TV Monitor and click **Install Launcher**. **Remove** in the same place takes it off again.

- **Hold the center button** on an app to move or hide it.
- **All apps** has the rest. Hold the center button there to add one to the front.
- **Amazon home** takes you back to the original screen, which stays on the TV.

What to expect:

- **Apps can take up to 5 seconds to open right after you press Home.** Android does not let an app open
  another one in that time, so you see "Opening…" until it can. After that they open at once.
- **An app opened with the remote's own app button or Alexa in those 5 seconds** ends up behind the grid.
  Pick it again from there.
- **For about a minute after the TV restarts,** Home may show Amazon's screen first.
- **It does not free memory.** Amazon's home screen keeps running. The launcher uses 20 to 40 MB.
- **A Fire OS update may stop it from answering the Home button.** You would get Amazon's screen back.

It asks for no internet access. It can draw over other apps, which is how it covers Amazon's screen.

## Command line

You need Python 3 and `adb`.

```bash
python3 firefly.py scan            # look, change nothing
python3 firefly.py clean           # preview what would be turned off
python3 firefly.py clean --apply   # turn it off
python3 firefly.py speed --apply   # animations off, clear caches, close background apps
python3 firefly.py undo            # put apps and settings back
```

Add `--alexa` to include Alexa, or `--app PACKAGE` for any other app. Unlike the Mac app, `clean`
includes Amazon apps such as Photos, Music, Kids and the Silk browser, so read the preview first.

`undo` needs the `firefly-state.json` file it creates, so keep it. The two tools keep separate records:
use one or the other on a given TV. The command line does not install or remove the launcher.

## Good to know

- **Tested on one model** (AFTKMST12, Fire OS 6.7). Reports from other models are welcome.
- **Fire OS refuses some changes,** such as its main metrics service. Both tools tell you which.
- **A Fire OS update may turn apps back on.** Run the cleanup again.
- **Cleared caches are not restored.** Apps rebuild them.
- **Vega OS devices will not work,** because they do not run Android apps or `adb` the same way.
- Turning off system apps is at your own risk. If something misbehaves, use undo.

## Contributing

What can be turned off is listed in `catalog` in [monitor/Fixes.swift](monitor/Fixes.swift) and in
`BLOAT` in [firefly.py](firefly.py). When you suggest a package, say which model and Fire OS version
you tried it on and what stopped working, if anything.

`monitor/build.sh` runs the tests of the app and the launcher, and `python3 -m unittest` runs the command line's. Neither
needs a TV.

## License

[MIT](LICENSE). This project is not affiliated with or endorsed by Amazon. Fire TV and Alexa are
trademarks of Amazon.com, Inc. or its affiliates.
