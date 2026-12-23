<p align="center">
  <img src="docs/hero.svg" width="100%" alt="One looping video plays on three monitors and a MacBook. App windows cover the displays and the video pauses. The windows move away and it plays again.">
</p>

# Underplay

**Live video wallpaper for your Mac.**

Pick a video and it plays on every display and on the lock screen. When your windows cover it, it stops.

[Install](#install) · [Lock screen](#lock-screen) · [Settings](#settings) · [Good to know](#good-to-know) · [Development](docs/development.md)

## What you get

- **Every display.** Play one video everywhere or choose one per display. Each display keeps its video when you unplug it or restart.
- **The right size for each screen.** Keep `sea-1920x1080.mp4` and `sea-2560x1440.mp4` in one folder, and each display stays on its own size when you change video.
- **The lock screen too.** Your video keeps playing when you lock your Mac.
- **No wasted work.** Video pauses behind your windows, in full-screen apps, when displays sleep, in Low Power Mode and when your Mac runs hot. It can pause on battery too.
- **Nothing extra.** No account, no network code, no sound and no third-party packages. The app is under 500 KB.

## What it costs to run

Four displays, two videos (1440p and 1080p) and the same windows open, on an M1 Max. Figures are shares of one CPU core.

| | Playing | Covered by windows |
|---|---|---|
| Underplay and its video decoder | 9–10% | **0.2%** |
| WindowServer, which draws everything on screen | 49–54% | **8–13%** |

## Install

You need a Mac with Apple silicon, and Xcode. There's no ready-made download yet, so you build it yourself:

```bash
git clone https://github.com/Snitzle/underplay.git
cd underplay
./make-app.sh
ditto build/Underplay.app ~/Applications/Underplay.app
open ~/Applications/Underplay.app
```

Underplay asks for a video the first time it opens, then lives in your menu bar. Quit any other live wallpaper app first.

It's built and tested on macOS 27. The lock screen needs macOS 26 or later, and older versions are untested.

## Lock screen

1. Put your videos in `~/Movies/Wallpapers`.
2. Open **System Settings → Wallpaper**.
3. Choose a video under **Underplay** for each display.

The lock screen video is separate from the one you choose in the menu bar.

## Settings

Everything is in the menu bar icon:

| Menu item | What it does |
|---|---|
| **Choose Video for All Displays…** | Changes the video everywhere and keeps each display's size when a matching file exists |
| **Displays** | Sets a video for one display, or puts it back on the default |
| **Pause When Covered by Windows** | Pauses a video when windows hide at least 90% of every display using it |
| **Pause on Battery** | Off unless you turn it on |
| **Pause in Low Power Mode** | On unless you turn it off |
| **Open at Login** | Starts Underplay with your Mac |

<details>
<summary><b>Edit the config file instead</b></summary>

<br>

Choose **Show Config File** to find `~/Library/Application Support/Underplay/config.json`, then **Reload Config** after you edit it.

```json
{
  "defaultVideo": "~/Movies/Wallpapers/loop.mp4",
  "displays": {
    "<display UUID>": { "name": "External Display", "video": "~/Movies/Wallpapers/other.mp4" }
  },
  "pauseOnBattery": false,
  "pauseInLowPowerMode": true,
  "pauseWhenCovered": true,
  "manuallyPaused": false
}
```

Underplay fills in each display's UUID and name for you.

</details>

## Good to know

- While windows cover a display, any wallpaper still showing, such as behind the menu bar, is a frozen frame.
- macOS doesn't say when a window has a see-through background. If the video freezes behind one, turn off **Pause When Covered by Windows**.
- The lock screen uses a private Apple API, so a macOS update could break it.
