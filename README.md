# Backdrop

A menu bar app that plays looping videos as your desktop wallpaper on every display, using as little power as possible.

## How it stays cheap

- **One decoder per video.** Every display showing the same video shares one `AVQueuePlayer` and `AVPlayerLooper`. Four displays still means one hardware decode.
- **Plays only when someone can see it.** A player pauses when none of its displays are visible: covered by full-screen apps, at least 90% covered by other windows (optional), displays asleep, screen locked, another user active, Mac running hot, Low Power Mode, or on battery (optional).
- **No extras.** There is no gallery, no network code, no audio output (players are muted), and no SwiftUI window kept alive.

## Build and run

```bash
./make-app.sh                 # builds build/Backdrop.app (ad-hoc signed)
open build/Backdrop.app
```

On first launch, it asks for a video if none is configured. Quit any other live wallpaper app first, because both would draw at desktop level.

## Menu

The menu bar icon opens:
- Pause or Resume
- Choose Video for All Displays… keeps each override’s resolution if the selected video has a matching file in the same folder (for example, `maze-1920x1080.mp4` and `maze-2560x1440.mp4`). Otherwise that display uses the selected file. Use **Displays → Use Default Video** to remove an override.
- Displays: choose a video for one display, or switch it back to the default
- Pause When Covered by Windows
- Pause on Battery
- Pause in Low Power Mode
- Open at Login
- Show Config File and Reload Config

## Config

`~/Library/Application Support/Backdrop/config.json`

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

Displays are keyed by UUID, so each display keeps its video after reconnects and reboots. The app fills in `name` for you. After editing the file by hand, use **Reload Config**.

## The spike

`spike/` is the benchmark that chose the playback design. It plays one video on every display three ways and reports CPU, memory and decoder count for each:

- `perscreen`: one player per display
- `shared`: one AVPlayer shared by every display's layer
- `fanout`: one AVAssetReader decode, frames handed to every layer as IOSurfaces

```bash
cd spike && ./bench.sh /path/to/video.mp4
```

Measured on an M1 Max with 4 displays and a 4K H.264 clip:

| Strategy | App CPU | Footprint | Decoders |
|---|---|---|---|
| One player per display | 4.6% | 52 MB | 4 |
| Shared AVPlayer | 2.0% | 26 MB | 1 |
| IOSurface fan-out | 2.4% | 23 MB | 1 |

The shared player decodes once for all displays and is the simplest, so Backdrop uses it.

## Debugging

To log every visibility change:

```bash
BACKDROP_DEBUG=1 build/Backdrop.app/Contents/MacOS/Backdrop
```

## Lock screen

App windows can't appear on the lock screen, so macOS draws it through the extension in `Extensions/BackdropWallpaper`. Choose its video in **System Settings → Wallpaper → Backdrop**. That choice is separate from the menu bar app's.

- The extension suspends Apple's video player around each lock and unlock. Without that, ordinary videos break the player at the first unlock and later lock screens are black.
- Launching Backdrop can stop the extension. Backdrop checks 3 seconds after launch and restarts macOS's `WallpaperAgent` if needed.

To test lock and unlock without locking the Mac (about 40 seconds):

```bash
./test-lock-cycle.sh /path/to/video.mp4            # the extension's player
./test-lock-cycle.sh /path/to/video.mp4 original   # Apple's player alone: expected to fail
```

## Known limitations

- While windows cover a display, the sliver of wallpaper still showing, such as behind the menu bar, is a frozen frame.
- macOS doesn't say when a window has a see-through background, so a large one counts as covering. If the video freezes behind one, turn off **Pause When Covered by Windows**.
- The lock screen uses Apple's private wallpaper extension API, so a macOS update could break it.
