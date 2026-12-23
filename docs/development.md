# Development

```bash
./make-app.sh    # builds and ad-hoc signs build/Underplay.app
swift test       # unit tests
```

| Folder | What's in it |
|---|---|
| `Sources/Underplay` | The menu bar app |
| `Extensions/UnderplayWallpaper` | The extension macOS uses to draw the lock screen |
| `Extensions/LockCycleTest` | Simulated lock and unlock test |
| `spike` | The benchmark that chose the playback design |

## How it works

- **One decoder per video.** Every display showing the same video shares one `AVQueuePlayer` and `AVPlayerLooper`, so four displays can mean one hardware decode.
- **Covered displays.** macOS counts a wallpaper window as visible while any sliver of it shows, and the menu bar strip always does. `CoverageMonitor` compares window frames on a timer instead: every 2 seconds while playing, every 0.5 seconds while covered, and never while playback is paused for another reason.

## The lock screen extension

App windows can't appear on the lock screen, so macOS draws it through a wallpaper extension. It uses Apple's private `WallpaperExtensionKit`, declared by hand in `PrivateSDK`.

- The extension suspends Apple's video player around each lock and unlock. Without that, ordinary videos break the player at the first unlock and later lock screens are black.
- Launching Underplay can stop the extension. Underplay checks 3 seconds after launch and restarts macOS's `WallpaperAgent` if needed.

To test lock and unlock without locking the Mac (about 40 seconds):

```bash
./test-lock-cycle.sh /path/to/video.mp4            # the extension's player
./test-lock-cycle.sh /path/to/video.mp4 original   # Apple's player alone: expected to fail
```

## Why one shared player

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

The shared player decodes once for all displays and is the simplest, so Underplay uses it.

## Debugging

To log every visibility change:

```bash
UNDERPLAY_DEBUG=1 build/Underplay.app/Contents/MacOS/Underplay
```
