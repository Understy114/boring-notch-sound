<img src="Design/icon.png" width="128" alt="App icon: a glowing sound wave under a black notch">

# Om's MacBook Notch

A modified version of [Boring Notch](https://github.com/TheBoredTeam/boring.notch) by TheBoredTeam, changed in December 2026. Versions before 3.1 were called Boring Notch Sound. It keeps the original music, calendar and shelf features and adds these tabs:

- Home: now playing beside a task manager you can sort by processor, memory or power
- Sound: a volume slider for each app, plus speakers and Bluetooth devices
- AI: your Claude sessions and ChatGPT coding tasks, with an alert when a Claude session finishes or needs you
- Battery: a charge limit, top up, drain, sailing, heat protection, schedules, live power flow and power use by app
- Clipboard: your last 20 copies, kept in memory only
- Mirror: your camera in a square

## What you need

- A Mac with Apple silicon and macOS 14.2 or later
- macOS 26 for charge control. It has only been tested on a MacBook Air (M3) with macOS 26.7

## Install

1. Open the `.dmg` and drag the app to Applications.
2. Open the app. macOS will say it can't check who made it, because the app isn't signed with a paid Apple developer account.
3. Go to System Settings, Privacy & Security, scroll down and click Open Anyway.
4. For charge control, open the Battery tab and click "Set up battery control". It asks for your password once.

macOS asks for other permissions (audio, Bluetooth, calendar, camera) when a feature first needs them. Pasting from the Clipboard tab needs Accessibility.

## Remove

If you set up battery control, run this first. It removes the helper and puts your earlier charge limit back:

```bash
sudo bash "/Applications/Om's MacBook Notch.app/Contents/Resources/BatteryHelper/install.sh" --remove
```

Then quit the app and move it to the Trash.

## Privacy

Everything stays on your Mac. The AI tab reads session names, status and token counts. To count tokens it scans Claude Code's log files, but it doesn't keep or show any chat text.

## Build

You need Xcode 27.

- `./test.sh` runs the tests
- `./build.sh` builds the app into `dist/`, and `./build.sh --install` also puts it in Applications
- `./package.sh` makes a `.dmg` to share, from a git copy with everything committed

## Customize it with an AI agent

Open this folder in Claude Code, Codex, Cursor or another coding agent and say what you want, for example "make the Sound tab open first" or "add a tab with a timer". [AGENTS.md](AGENTS.md) tells the agent where things are, how to test and what to be careful with.

## License

GPL-3.0, the same as Boring Notch. See [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES). If you pass the app on, include the source code too. The `.dmg` already contains it.
