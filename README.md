<div align="center">

<img src="docs/hero.png" alt="LyricWall on a Mac, a phone and a TV" width="100%">

<br><br>

![macOS](https://img.shields.io/badge/macOS-14%2B-8A5CF6?style=flat-square&logo=apple&logoColor=white) ![Android](https://img.shields.io/badge/Android-5.0%2B-3DDC84?style=flat-square&logo=android&logoColor=white) ![Android Auto](https://img.shields.io/badge/Android%20Auto%20%7C%20TV-4C6EF5?style=flat-square&logo=androidauto&logoColor=white) ![Swift](https://img.shields.io/badge/Swift-5-F05138?style=flat-square&logo=swift&logoColor=white) ![Metal](https://img.shields.io/badge/Metal-24%20scenes-E0457B?style=flat-square) ![Processors](https://img.shields.io/badge/Apple%20Silicon%20%7C%20Intel-3B2A6B?style=flat-square) ![Languages](https://img.shields.io/badge/EN%20%7C%20RU-FF8A5C?style=flat-square)

**Lyrics that move with the music: live wallpaper and Touch Bar on the Mac, an app for your phone, car and TV**

[Download for Mac (.dmg)](https://github.com/gormazhinyan/LyricWall/releases/latest/download/LyricWall.dmg) · [Download for Android (.apk)](https://github.com/gormazhinyan/LyricWall/releases/latest/download/LyricWall.apk)

English · [Русский](README.ru.md)

[Install](#install-on-mac) · [What it does](#what-it-does) · [Android, car, TV](#phone-car-and-tv) · [Words follow the voice](#words-follow-the-voice)

</div>

<br>

<div align="center"><img src="docs/demo.gif" alt="Lyrics scrolling next to the album cover" width="760"></div>

## What it does

LyricWall reads the current song from Spotify or Apple Music, finds its timed lyrics, and draws them on your desktop. The wallpaper, the panel and the Touch Bar all take their colors from the album cover.

<table>
<tr>
<td width="50%" valign="top">

### 🎤 Lyrics
46 styles: a cover with scrolling lines like Apple Music, karaoke, neon, paper tickets, a fisheye lens and more. Light moves through each word as it is sung.

</td>
<td width="50%" valign="top">

### 🌌 Wallpaper
24 live Metal scenes. They can react to the music, follow the weather in your city, or be replaced with your own video.

</td>
</tr>
<tr>
<td valign="top">

### 🎹 Touch Bar
Lyrics on the bar with equalizers, backgrounds and gestures. It draws on its own thread, so it stays smooth while the desktop is busy.

</td>
<td valign="top">

### 🌙 Screen saver and clips
Turn the lyrics or a video into a screen saver, and record clips with sound: 10, 15, 30 or 60 seconds, vertical or horizontal.

</td>
</tr>
</table>

## Phone, car and TV

<div align="center"><img src="docs/devices.png" alt="LyricWall on Android TV, a phone and a car head unit" width="100%"></div>

One 0.6 MB file installs on a phone, an Android head unit or Android TV, starting with Android 5.0. It follows any player that shows its song to the system.

- **Android Auto:** large lyrics across the car screen, or a line in the player next to the map.
- **Android TV:** works entirely from the remote.
- **Three styles:** the cover with lyrics, lines only, or big text. The colors come from the cover.
- **Sharp covers:** with Spotify the app loads the large version of the cover, so it stays clear on a TV.
- **Smoothness:** 60 fps on a Redmi Note 10S, including in Android Auto. If a device cannot keep up, the app simplifies the picture by itself.

<div align="center"><img src="docs/android-styles.png" alt="Three lyrics styles on Android: Cover, Lines and Big" width="100%"></div>

[Download the APK](https://github.com/gormazhinyan/LyricWall/releases/latest) · [Setup and Android Auto](Android/README.md)

| | Mac | Android |
|---|:---:|:---:|
| Lyrics by line and word | ✓ | ✓ |
| Exact word timing from LRCLIB | ✓ | ✓ |
| Word timing from the song's sound | ✓ | — |
| Your own `.lrc` or `.txt` file | ✓ | ✓, except TV |
| Lyrics styles | 46 | 3 |
| Wallpaper, Touch Bar, screen saver, clips | ✓ | — |
| Android Auto | — | ✓ |

## Words follow the voice

<div align="center"><img src="docs/words.svg" alt="The voice, an estimate from line timing, and real word timing" width="860"></div>

Lyrics databases usually store only when a line starts, so the highlight moves evenly even when the singer holds the first word. LyricWall fixes this in two ways:

1. **It uses the timing of each word from LRCLIB** when it is available.
2. **It listens to the song** when it is not. Play the song to the end once, and about a minute later the words are in place. This needs an [extra setup step](#word-timing-from-the-song).

The Lyrics tab in the panel shows where the text came from and whether its words are exact.

### When lyrics are missing or wrong

- If LRCLIB has no timing, LyricWall searches NetEase and lyrics.ovh.
- Lyrics without timing scroll along the length of the song.
- Timing from a different version of the song is not used.
- You can add your own `.lrc` or `.txt` file.
- Found lyrics stay on your Mac and open offline.

## Lyrics styles

<div align="center"><img src="docs/styles.gif" alt="Lyrics styles" width="860"></div>

## Touch Bar

<div align="center"><img src="docs/touchbar.gif" alt="Touch Bar" width="860"></div>

| Gesture | Action |
|---|---|
| Tap | Pause or resume |
| Double tap | 10 seconds back or forward |
| Swipe | Next or previous track |
| Hold and drag | Seek under your finger |
| Two-finger drag | Volume |
| Two-finger tap | Shift the lyrics by 0.1 s |

## Wallpaper

Twelve of the 24 scenes, all colored by the same cover:

<div align="center"><img src="docs/wallpapers.png" alt="Wallpaper" width="860"></div>

## Control panel

Click the note icon in the menu bar. Wallpaper previews are rendered live from the current song, and lyrics styles move when you point at them.

<div align="center"><img src="docs/panel.png" alt="Control panel" width="860"></div>

## Install on Mac

Requires macOS 14 or later (one universal file for both Apple Silicon and Intel).

**One command (no Gatekeeper warning):** open Terminal and run:

```bash
curl -fsSL https://raw.githubusercontent.com/gormazhinyan/LyricWall/main/install.sh | bash
```

It downloads `LyricWall.dmg` from the latest release, installs **LyricWall** into **Applications**, and opens it. Run the same command again to update.

**Or install manually from `.dmg`:**
1. Download [`LyricWall.dmg`](https://github.com/gormazhinyan/LyricWall/releases/latest/download/LyricWall.dmg) from [Releases](https://github.com/gormazhinyan/LyricWall/releases/latest).
2. Open it and drag **LyricWall** into **Applications**.
3. The app is not notarized with a paid Apple Developer account, so after a browser download run `xattr -dr com.apple.quarantine /Applications/LyricWall.app` in Terminal, then open **LyricWall** from Applications.

<details>
<summary><b>Build from source</b></summary>

You need macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/gormazhinyan/LyricWall.git
cd LyricWall
./build.sh
open LyricWall.app
```

For a universal app (Apple Silicon and Intel), run `./build.sh universal`. To build the drag-to-Applications installer image (`LyricWall.dmg`), run `./dmg.sh`.

</details>

### Word timing from the song

Optional. It needs `cmake` and 190 MB for the model. Run it once and build the app again:

```bash
./Aligner/build.sh
./build.sh
```

The script builds a small tool based on [whisper.cpp](https://github.com/ggml-org/whisper.cpp). Then turn on React to sound in the Wallpaper tab. Accuracy depends on the song: some words can still be off in a loud mix or fast rap. In a test on one song, the share of words lit on time (within 0.3 s) rose from 33 to 63%.

<details>
<summary><b>Permissions</b></summary>

| Permission | Why |
|---|---|
| Automation: Spotify, Music | Read the current song and control playback |
| Screen & System Audio Recording | React to sound, time words from the song and record clips |
| Accessibility | Yandex Music only |

Without a signing certificate the build is signed ad hoc, and macOS may ask for permissions again after each build. The app is not notarized, so another Mac will warn about an unknown developer.

</details>

<details>
<summary><b>Compatibility</b></summary>

| | Status |
|---|---|
| macOS 15, Intel | Works, tested on a 2016 MacBook Pro. Apple does not officially support macOS 15 on that model |
| Apple Silicon | Builds, not tested on a real Mac yet |
| macOS 14 | Builds, not tested on a real Mac yet |
| macOS 13 and earlier | Not supported |

Touch Bar settings stay hidden on Macs without one.

</details>

<details>
<summary><b>YouTube and Yandex Music</b></summary>

One extension works in Chrome, Edge, Brave, Opera, Yandex Browser, other Chromium browsers, and Firefox 140 or later. It lets the Touch Bar pause, seek and skip YouTube videos. YouTube Music is supported in the code but has not been tested yet.

1. In LyricWall, open the More tab and choose YouTube browser extension. The Browser Extension folder opens in Finder.
2. **Chromium browsers:** open `chrome://extensions`, turn on Developer mode, choose Load unpacked, and select that folder. It stays installed after a restart.
3. **Firefox:** open `about:debugging#/runtime/this-firefox`, choose Load Temporary Add-on, and select `manifest.json` in that folder. Firefox removes unsigned add-ons when it restarts, so a permanent install needs a copy signed by Mozilla.

The extension talks only to LyricWall on the same Mac, at `127.0.0.1:47831`. Websites cannot use that address.

For Yandex Music, open the More tab and choose Connect Yandex Music.

</details>

<details>
<summary><b>Network and privacy</b></summary>

- Lyrics come from [LRCLIB](https://lrclib.net). The song title, artist, album and duration are sent to find them. If it has no synced lyrics, the title and artist are sent to NetEase and then to [lyrics.ovh](https://lyrics.ovh). Found lyrics are kept on your Mac in `~/Library/Application Support/LyricWall/Lyrics`.
- When LyricWall listens to a song, the audio is processed on your Mac and the recording is deleted right after.
- Your own lyrics are in the `My Lyrics` folder there. You can put files named `Artist - Title.lrc` into it.
- Weather comes from [Open-Meteo](https://open-meteo.com), only when you turn it on. The city name is sent.
- Covers are loaded from the player or from the service that is playing.

</details>

<details>
<summary><b>Known limits</b></summary>

- Lyrics on the Touch Bar use a private macOS interface that Apple may change.
- With Cover on the lock screen turned on, LyricWall replaces the system wallpaper and puts yours back when it quits. If it is force quit, open it and quit normally.
- Some songs have no timed lyrics.
- A clip records all sound from the Mac, including notifications.
- A vertical clip cuts out the middle of the screen, so a style with centered text works best.

</details>

<div align="center">
<br>
<img src="docs/icon.png" alt="" width="72">
<br>
<sub>The cover, song and lyrics in the pictures were made for this page. LyricWall is not affiliated with Apple, Spotify or Yandex.</sub>
</div>
