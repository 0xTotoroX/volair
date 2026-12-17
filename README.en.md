<div align="center">
  <img src="Resources/AppIcon.png" alt="Volair" width="96" />
  <h1>Volair</h1>
  <p>A native Mac menu bar panel for input sources, audio devices, fan control, time comparison, and system utilities.</p>
  <p>
    <a href="README.md">简体中文</a> ·
    <strong>English</strong> ·
    <a href="https://volair.0xtotoro.com/?lang=en">Website</a> ·
    <a href="https://github.com/0xTotoroX/volair/releases/latest">Download</a> ·
    <a href="https://github.com/0xTotoroX/volair/issues">Issues</a>
  </p>
  <p>
    <a href="https://github.com/0xTotoroX/volair/actions/workflows/ci.yml"><img src="https://github.com/0xTotoroX/volair/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License" /></a>
  </p>
</div>

## Features

Switch between Information, Tasks, Tools, and System by clicking a tab, scrolling a mouse wheel horizontally, or swiping sideways with two fingers on a trackpad. Toggle and reorder modules under `功能模块…` in the top-right menu. Click the pin beside an enabled module to add a shortcut to the right of the main menu bar icon. You can also choose to show the unattended authorization status only for issues and upcoming expiration. Enable Tasks to open your lists directly from its tab. Built with SwiftUI and AppKit, Volair supports system Liquid Glass on macOS 26+. Optional weather and market modules fetch their own data and require no account.

### Built-in modules

| Category | Module | What it does |
| --- | --- | --- |
| System | Input sources | Switch or lock system input sources quickly, or drag rows to set automatic selection priorities. |
| System | Audio devices | Manage microphone and playback device priorities and locks independently, with automatic fallback on disconnect and restore on reconnect; supported wireless receivers qualify only when a transmitter connects. |
| System | Fan control | Switch across Automatic, Balanced, Enhanced, and Custom profiles with smoothed temperature curves, fixed speeds, and automatic restore on startup and wake. |
| Information | Time comparison | See both time zones in one row. Drag a shared cursor across two aligned time bands, or edit a date and time directly. The scale accounts for daylight saving. |
| System | Quick Shutdown | Choose Shut Down, Restart, or Quit Apps Only. All three share the cancellable 10-second countdown, app selection and force quit setting. Quit Apps Only leaves unselected apps running and preserves window restoration settings. |
| System | Unattended Authorization | Choose which requests to handle. After a restart, an active session resumes with its original deadline once existing permissions and local credentials are verified. |
| System | Keep Awake | Keep the idle display awake. Volair remembers the switch when it relaunches. You can still lock your Mac manually. |

### Optional modules

Disabled by default; enable them from `功能模块…` in the top-right menu.

| Module | What it does |
| --- | --- |
| Weather | Shows current conditions in a selected city. Expand to see today's temperature range and the observation time from Open-Meteo. |
| Markets | Expand to see the Nasdaq-100, Bitcoin in USD, and the USD/CNY reference rate with sources and quote times. Click again to collapse. |
| GitHub Contributions | See the past year's contribution count and calendar in Information. Uses the account already signed in to your local GitHub CLI. Enable it under `功能模块…`. |
| Custom information | Bind a local JSON file under 自定义信息. Expand a source for details, progress and a seven-day history. See the [widget guide and examples](docs/widgets/README.md). |
| Agent quotas | Expand to see remaining quotas and a countdown for each window with a known reset time. Antigravity verifies the account and aligns both model groups by period. Previous readings stay hidden when the account cannot be confirmed. |
| Antigravity | Use Add to sign in to each account once with the official `agy` CLI. Then click an email to switch the desktop app and new CLI sessions, and see five-hour and weekly Gemini and Claude / GPT quotas. Desktop account verification uses Accessibility permission. |
| Image hosting | Upload from the clipboard or a file, check pending jobs, and optionally archive originals in Eagle. Anyone with the URL can view images published to Cloudflare R2. Review the [destination and paste settings](air/images.md) before enabling uploads. |
| Tasks | Browse every Apple Reminders group, ungrouped list and section. Click a name to edit, double-click to open, or click the circle to complete. Drop on a parent or list to move. Tab indents and Shift+Tab outdents. Right-click to copy, cut, paste, undo or paste an image. Choose Open Connector on first use. Native subtasks, ordering and images require Connector 1.4.0 or later. |
| Screenshot & Translation | Trigger window-snapping screen capture by hotkey, annotate with rectangles, arrows, or freehand ink, copy offline OCR text, translate in place via macOS Translation or a custom OpenAI-compatible endpoint, and pin scalable translucent stickers. |
| Window Drag | Grant Volair Accessibility access, then hold Option and drag inside a movable window with the left mouse button. Choose a different modifier under More → Shortcuts. |
| Close windows in Mission Control | Hover over a window thumbnail and click × to close it. Requires Accessibility permission. The app handles its own unsaved documents. |
| System cleanup | Run the default cleanup from an installed Mole CLI. The job continues with the panel closed and reports the space reclaimed. |
| Xiaomi Remote | Place the built `VorsmateRemote.app` beside `Vorsmate.app` to map RC003 buttons to per-app shortcuts, gestures, and hold-to-repeat, with voice input via MiRemoteV 2ch. Use the directional keys and OK to navigate settings while the panel is open. Closing the panel restores the original mappings. |
| Save Cover | Save the original artwork of the playing or selected Apple Music track to Eagle with metadata and duplicate detection. Open Eagle and allow Volair to access Music. |
| OpenList | Mount or stop drives, open your OpenList site, or manage rclone from Tools. Requires a [local connector](docs/tool-integrations.md). |

## iCloud backup and sync

Turn on `iCloud 备份与同步…` in the More menu to sync supported preferences and remote key mappings through iCloud Drive. The settings page also lets you restore earlier versions. See [iCloud backup and sync](docs/icloud.md).

## Installation

### Requirements

macOS 14 or later on Apple Silicon or Intel (Universal binary). The app interface is currently in Simplified Chinese.

### Download installer

1. Download `Volair-<version>.dmg` from the [latest GitHub release](https://github.com/0xTotoroX/volair/releases/latest).
2. Open the disk image and drag `Volair.app` into `Applications`.
3. Launch Volair from Applications and click the gull icon in the menu bar.

### Updates and upgrades

Volair checks a fixed signed update feed one minute after startup and every 12 hours, or manually from the top-right menu. Both the feed and disk image require valid signatures, and in-app updates preserve your settings and fan helper authorization.

Volair is the new name for Vorsmate. To upgrade from Vorsmate v0.8.0, check for updates in the existing app. The first upgrade preserves the installed app location and existing settings.

If upgrading from `v0.3.2` or earlier, install `v0.4.0` or later manually once from GitHub Releases due to the installer filename change. In-app updates work normally after that.

### Build from source

Requires Xcode 26+ and the Swift 6 / macOS SDK.

```sh
git clone https://github.com/0xTotoroX/volair.git
cd volair
swift test
bash scripts/dev.sh
```

The default ad-hoc build supports input sources, audio devices, and fan monitoring. A universal disk image requires the pinned signed ZIP from the independent **Reminders Connector** repository. Builds look in the sibling `../reminders-connector/dist/RemindersConnector.zip` by default. Set `REMINDERS_CONNECTOR_ARCHIVE` for an isolated worktree. Development builds can proceed when the default ZIP is absent. Universal builds download the pinned GitHub release asset in that case.

```sh
VORSMATE_SIGN_IDENTITY='certificate name or fingerprint' bash scripts/build.sh --universal
bash scripts/package.sh
```

Release outputs go to `dist/`. See [CONTRIBUTING.md](CONTRIBUTING.md#本地开发) for development workflows and signing details.

## Usage

- Switching and reordering: Input sources and audio devices support Off, Automatic, and Locked modes. Expand a row to lock an item with a click or drag a row directly to reorder priorities; drop outside or press `Esc` to cancel. Audio apps with their own output or input picker should be set to the system default.
- Panel lifecycle and menu: Moving the pointer away closes the panel while background rules stay active. Launch at Login, `功能模块…`, Check for Updates, About, and Quit live in the top-right menu.
- Permissions and privacy: Fan speed control requires authorizing the bundled helper from the panel. Unattended Authorization requires Accessibility permission, and the admin password stays in the non-syncing local Keychain; Volair never records audio or keystrokes.

## Documentation

- [Wireless microphones](docs/wireless-microphones.md)
- [Fan control rules](docs/fan-control.md)
- [Unattended Authorization](docs/unattended-auth.md)
- [Xiaomi Remote setup (Chinese)](docs/remote.md)
- [Local command-line interface (Chinese)](docs/cli.md)
- [Update mechanism and publishing](docs/updates.md)
- [Volair design system (Chinese)](DESIGN.md) · [Air design subsystem (Chinese)](air/DESIGN.md)
- [Air browser extension and Obsidian plugin (Chinese)](air/README.md)
- [Shared Reminders Connector and `rem` command (Chinese)](docs/updates.md#提醒事项连接器)

## Contributing and license

Issues and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines and report security issues through [SECURITY.md](SECURITY.md).

Licensed under the [MIT License](LICENSE). Third-party notices are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
