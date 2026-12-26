# LyricWall

[Русский](README.ru.md)

Synced lyrics and live wallpaper for the Mac desktop. LyricWall reads the current song from Spotify or Apple Music, finds timed lyrics, and draws them over a wallpaper that picks up the colors of the album cover.

![Control panel](docs/panel.png)

## Features

- **Lyrics:** 46 styles, including a cover-and-lines view like Apple Music, karaoke, neon and paper cutouts.
- **Wallpaper:** 24 animated Metal scenes that can react to sound and weather.
- **Touch Bar:** lyrics with a light sweep across the letters, equalizers, backgrounds, and gestures for seeking, volume and lyrics timing.
- **Screen saver:** lyrics, wallpaper or your own video.
- **Clips:** 15-second vertical or horizontal recordings (macOS 15 and later).
- **Languages:** English and Russian.

![Lyrics styles](docs/styles.png)

![Cover and lines style](docs/apple-music-style.png)

## Requirements

| | |
|---|---|
| macOS | 14 Sonoma or later |
| Processor | Apple Silicon or Intel |
| Player | Spotify or Apple Music. YouTube in Firefox and Yandex Music are optional |
| Touch Bar | Optional. Its settings stay hidden on Macs without one |

LyricWall has been run on macOS 15.8 on an Intel MacBook Pro. The Apple Silicon and macOS 14 builds compile, but have not been tested on real machines yet.

## Build

You need the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh             # for this Mac
./build.sh universal   # for Apple Silicon and Intel
open LyricWall.app
```

The app appears as a note icon in the menu bar. Click it to open the control panel, or right-click for a short menu.

Without a signing certificate the build is signed ad hoc, and macOS may ask for permissions again after each build. The app is not notarized, so another Mac will warn about an unknown developer.

## Permissions

| Permission | Why |
|---|---|
| Automation: Spotify, Music | Read the current song and control playback |
| Screen & System Audio Recording | React to sound and record clips |
| Accessibility | Yandex Music only |

## YouTube in Firefox

1. Run `./LyricWall.app/Contents/MacOS/LyricWall --register-firefox`.
2. Open `about:debugging#/runtime/this-firefox` in Firefox.
3. Choose Load Temporary Add-on and select `Firefox/manifest.json`.

Firefox removes a temporary add-on when it restarts.

## Network

- Lyrics come from [LRCLIB](https://lrclib.net). The song title, artist, album and duration are sent to find them.
- Weather comes from [Open-Meteo](https://open-meteo.com), only when you turn it on. The city name is sent.
- Covers are loaded from the player or from the service that is playing.

## Known limits

- Lyrics on the Touch Bar use a private macOS interface that Apple may change.
- With Cover on the lock screen turned on, LyricWall replaces the system wallpaper and puts yours back when it quits. If it is force quit, open it and quit normally.
- Some songs have no timed lyrics.

LyricWall is not affiliated with Apple, Spotify or Yandex.
