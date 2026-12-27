# Guide for AI agents

Om's MacBook Notch is a macOS app in Swift and SwiftUI. It lives in the MacBook notch and opens when the user points at it. It is a modified copy of [Boring Notch](https://github.com/TheBoredTeam/boring.notch) (GPL-3.0).

The person you are helping probably wants to change how their own copy looks or works, and may not write code. Explain results in plain words and offer to install the build for them.

## Commands

| Command | What it does |
|---|---|
| `./test.sh` | Runs the logic tests. The last line is `ALL PASSED` or the number that failed |
| `./build.sh` | Builds `dist/Om's MacBook Notch.app`. On failure it prints the errors, and the full log is `dist/build.log` |
| `./build.sh --install` | Builds, then replaces the copy in `/Applications` and opens it. Ask the user first |
| `./make-signing-key.sh` | Creates a signing key once, so new builds keep their permissions |
| `./package.sh` | Makes a `.dmg` to share. Needs a git copy with everything committed |

You need Xcode 27 and a Mac with Apple silicon. The first build downloads Swift packages, so it needs internet and takes longer. If Xcode isn't at `/Applications/Xcode.app`, set `DEVELOPER_DIR`.

After a change, run `./test.sh` and `./build.sh`. The tests don't draw anything, so ask the user to look at visual changes, or take a screenshot if you can.

## Where things are

| Folder | Contents |
|---|---|
| `boringNotch/` | The original app: window, music, calendar, shelf, settings |
| `boringNotch/ContentView.swift` | The notch itself: open, closed, hover, and which tab is showing |
| `ExtraTabs/` | AI, Battery, Clipboard and Mirror tabs, plus alerts |
| `SoundMixer/` | Sound tab: volume per app, output devices, Bluetooth |
| `TaskManager/` | Task manager on the right half of Home. Home itself is `boringNotch/components/Notch/NotchHomeView.swift` |
| `Shared/` | Types used by more than one of the three programs below |
| `BoringNotchXPCHelper/` | Helper that runs as the user, outside the sandbox |
| `BatteryDaemon/` | Battery helper that runs as root, and its installer |
| `Tests/` | Tests. `./test.sh` runs the `*Tests.swift` files |

New `.swift` files in `ExtraTabs`, `SoundMixer`, `TaskManager`, `Shared` and `BoringNotchXPCHelper` join the build automatically. A new file under `boringNotch/` has to be added to the Xcode project by hand, so put new features in `ExtraTabs/`.

## Three programs

1. The app is sandboxed. It can't read other apps' files or run commands.
2. `BoringNotchXPCHelper` does what the sandbox blocks: process and power readings, AI session status, key presses. The app calls it through `XPCHelperClient`.
3. `BatteryDaemon` runs as root and controls charging. The app never talks to it directly. The XPC helper writes `settings/config.json` and reads `status.json` in `/Library/Application Support/BoringNotchBattery/`.

To add a helper call, edit all four:

1. `boringNotch/XPCHelperClient/BoringNotchXPCHelperProtocol.swift`
2. `BoringNotchXPCHelper/BoringNotchXPCHelperProtocol.swift` (keep it the same as the first)
3. `BoringNotchXPCHelper/BoringNotchXPCHelper.swift`
4. `boringNotch/XPCHelperClient/XPCHelperClient.swift`

## Common changes

| The user wants | Change |
|---|---|
| Tabs in another order, or one removed | The `tabs` list in `boringNotch/components/Tabs/TabSelectionView.swift` |
| Another tab icon | `icon` in the same list. Names come from Apple's SF Symbols |
| A bigger or smaller open notch | `openNotchSize` in `boringNotch/sizing/matters.swift`. Check every tab afterwards |
| Another app name | `PRODUCT_NAME` and `INFOPLIST_KEY_CFBundleDisplayName` in `boringNotch.xcodeproj/project.pbxproj`, `name` in `build.sh` and `package.sh`, `file` in `package.sh`, and the password prompt in `BatteryBridge.swift`. The app's own screens use `appName`. Leave the bundle ID alone and settings and permissions carry over |
| Another app icon | Draw it in `Design/icon.swift`, then replace the images in `AppIcon.appiconset` and `logo2.imageset`, both in `boringNotch/Assets.xcassets` |
| Accent color | Already in the app's Settings, no code needed |
| Different alert limits | The constants at the top of `ExtraTabs/AlertPolicy.swift` |
| Session alerts for shorter or longer work | `shortest` in `ExtraTabs/SessionPolicy.swift` |
| Alerts that stay longer | The 8 seconds in `show` in `ExtraTabs/SmartAlerts.swift` |
| More or fewer clipboard items | `most` in `ExtraTabs/ClipboardStore.swift` |
| Temperature colors | `temperatureColor` in `ExtraTabs/BatteryTabView.swift` |
| Default battery options | `BatteryConfig` in `Shared/BatteryPolicy.swift`. Saved settings win over defaults |
| A slower or faster task manager | `interval` in `TaskManager/TaskMonitor.swift` |

### Add a tab

1. Add a case to `NotchViews` in `boringNotch/enums/generic.swift`.
2. Create the view in `ExtraTabs/`, for example `ExtraTabs/TimerView.swift`.
3. Add a `TabModel` to `tabs` in `TabSelectionView.swift`.
4. Add the case to `switch coordinator.currentView` in `ContentView.swift`.

Seven tabs fill the space beside the notch (about 183 points on a 15-inch MacBook Air, at 26 points each). For an eighth, remove one or make the buttons narrower in `TabButton.swift`.

The notch opens to 640 by 190 points, and the header uses part of that height. Design for a short, wide space and scroll long lists with `FadingScroll`.

### Add an alert

1. Add a case to `SmartAlert.Kind` in `ExtraTabs/AlertPolicy.swift`.
2. Give it an icon and color in `SmartAlertView`, in `ExtraTabs/SmartAlerts.swift`.
3. Choose which tab it opens in `doOpen` in `ContentView.swift`.
4. Show it with `SmartAlerts.shared.show(...)`.

## House style

- Keep decisions in plain types with no UI or system calls, like `AlertPolicy`, and test them. New tests are functions called from the end of `Tests/MixerModelTests.swift`. If they need another source file, add it to `test.sh`.
- Explain a control with `QuestionMark("...")` beside it, and put `.explanationBubbles()` on the tab's outer view.
- Use white and gray text on black. Color is for state, such as green for working and orange for a warning.
- Keep it light. Start timers when a tab appears and stop them when it disappears. Anything that runs all the time should be cheap and wait seconds between checks.
- Avoid `TimelineView` for constant motion. It used a full processor core here. `LiquidBattery.swift` uses Core Animation instead.

## Be careful with

- **The battery helper.** It runs as root on a real battery. Don't raise its limits, remove the checks in `BatteryConfig.sanitized`, or write new power controller keys without telling the user what could go wrong. Changes to `BatteryDaemon/` or `BatteryPolicy.swift` only reach the helper after it's installed again, which needs the user's password. Let the user type it.
- **`Tests/battery-check.sh` and `Tests/battery-live.py`.** They change how the real Mac charges. Don't run them unless the user asks.
- **Privacy.** The AI tab reads session names, status and token counts, and never shows or keeps chat text. The clipboard stays in memory and skips passwords from password managers. Keep both that way unless the user asks for something else.
- **The bundle ID.** `local.boringnotch.sound` appears in the Xcode project, `XPCHelperClient.swift` and `build.sh`. If you change it, change all of them, or the helper won't connect. Saved settings and permissions start over.
- **Permissions.** macOS ties permissions to the app's signature. Without a signing key, every new build counts as a new app and macOS asks again. `./make-signing-key.sh` creates a free key on this Mac, and `./build.sh` then uses it for every build. Ask the user before running it. Never commit the key.
- **The license.** Anyone who gets a changed copy must also get its source code under GPL-3.0. Keep `LICENSE` and `THIRD_PARTY_LICENSES`. `./package.sh` puts the source in the `.dmg`.
