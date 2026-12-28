# LyricWall for Android

English · [Русский](README.ru.md)

<img src="../docs/devices.png" alt="LyricWall on Android TV, a phone and a car head unit" width="100%">

Lyrics that move with the music on your phone, Android head unit, Android Auto and Android TV. Works on Android 5.0 and newer and takes about 0.6 MB. One file fits every device.

It follows any player that shows its song to the system: Spotify, Yandex Music, VK Music, YouTube Music and others. Lyrics come from the same places as on the Mac: LRCLIB, NetEase and lyrics.ovh. They are kept on the device and open without internet. Tested with Spotify; other players should work the same way.

## Install

1. Download `LyricWall.apk` from [Releases](https://github.com/gormazhinyan/LyricWall/releases/latest), copy it to the device and open it.
2. Tap “Open settings” and turn on notification access for LyricWall. Without it Android does not say which song is playing. The app does not read your notifications.
3. Android 13 and newer: if the switch is greyed out, open the app page → ⋮ → “Allow restricted settings”.

If your head unit or TV has no such settings page, grant access from a computer:

```bash
adb shell settings put secure enabled_notification_listeners app.lyricwall/app.lyricwall.SessionWatcher
```

This command replaces the whole list, so other apps will need their notification access turned on again.

If the phone says “App not installed”, Play Protect stopped it. Open Google Play → your profile icon → Play Protect → the gear, turn scanning off while you install, then turn it back on. Over a cable, `adb install LyricWall.apk` works without this.

## Styles

<img src="../docs/android-styles.png" alt="Three lyrics styles: Cover, Lines and Big" width="100%">

Choose the style, text size and background in the settings. The car screen has its own style and a button to switch it. The colors come from the cover of the song.

Players often give the system a small cover that looks blurry on a TV. With Spotify, the app loads the 640×640 version instead. For YouTube Music and Yandex Music it tries the same, but this has not been tested yet.

## Android Auto

The app does not come from Google Play, so allow it once:

1. On the phone, open Android Auto settings and tap “Version” ten times.
2. ⋮ → “Developer settings” → turn on “Unknown sources”.
3. Reconnect to the car.

| Mode | What you see |
|---|---|
| Full screen | Large lyrics in place of the map |
| Next to the map | The line replaces the song title in the player, and the map stays |

Choose the mode in LyricWall's settings on the phone. If the lyrics lag behind the sound, shift them with the arrow buttons on the car screen or in the settings.

The phone draws the picture for Android Auto, so the age of the head unit hardly affects smoothness. Keep your eyes on the road: the lyrics are for passengers.

## Android TV

Install the same file from a USB drive or with `adb install LyricWall.apk`. The music has to play on the TV itself, for example in Spotify.

| Remote button | What it does |
|---|---|
| OK or arrows | Show the player buttons |
| Menu | Settings |
| Back | Close the settings or leave |

## Smoothness

- The background is blurred once, when the song changes.
- The app creates almost no new objects while drawing a frame, so garbage collection does not cause stutter.
- “Auto” watches the frames. If the device cannot keep up, it first drops the second background layer, then moves to a steady 30 frames per second. When the load falls, the quality comes back.
- In Android Auto the picture gets simpler if the phone overheats.

## Build

You need JDK 17 and Android SDK 34.

```bash
./gradlew testPhoneDebugUnitTest assemblePhoneRelease
```

The result is `app/build/outputs/apk/phone/release/app-phone-release.apk`. The `embedded` variant is for cars with Android built in (Android Automotive).

## What was tested

| Device | Result |
|---|---|
| Redmi Note 10S, Android 16 | 60 fps |
| Android Auto from that phone, 800×480 screen | 60 fps, in Google's Desktop Head Unit |
| Android 5.1, 1024×600 | 60 fps, in the emulator |
| Tanix TX92 TV box, Android 9, 2 GB of memory | 60 fps, with Spotify |
| Android TV 14, 1080p | 60 fps, in the emulator |
| A real car and head unit | Not tested yet |
