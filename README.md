# Eave

A Dynamic Island-style app for the Mac notch: hover the notch and it expands into
a media player, the weather, a file shelf and a quick timer.

## How to install

You need a Mac with an Apple chip (M1 or newer) and macOS 14 or newer.

1. [Download Eave.zip](https://github.com/khalillakhal/EAVE/releases/latest/download/Eave.zip) and double-click it.
2. Move Eave to your **Applications** folder and open it.
3. macOS will block it the first time, because Eave isn't registered with Apple. Close the
   message without moving Eave to the Trash.
4. Open **System Settings > Privacy & Security**, scroll down and click **Open Anyway** next to Eave.
5. Click **Allow** when Eave asks to control Spotify or Music. Location is only used for the weather.

Point at the notch to open Eave. To change page, swipe sideways with two fingers.
To quit, right-click the open island.

## Build and run

Needs macOS 14 or later and Xcode (or the Command Line Tools: `xcode-select --install`).

```bash
cd Eave
./build.sh run
```

This produces `build/Eave.app` and launches it. Move it to /Applications if you
want to keep it. To quit, right-click the open island.

## Permissions macOS will ask for

- **Automation (Spotify / Music):** to read the current track and control playback.
- **Location:** for the weather. Say no and right-click the open island and set a city instead.

The app is signed ad hoc, so macOS may ask again after each rebuild.

## What it does

- **Collapsed:** matches the notch. Grows small wings for music (artwork + equalizer),
  a running timer, or a few seconds after you plug in the charger.
- **Home tab:** now playing with scrubbing and play/pause/skip.
- **Shelf tab:** drag files onto the island to park them; drag them back out later.
  Double-click opens a file. The shelf is emptied when the app quits.
- **Timer tab:** one-click presets, with the countdown shown beside the notch.
- Works on Macs without a notch as a pill at the top centre of the screen.
- **Banners:** a track change or a battery event (charging, on battery, 20% left) drops a
  short banner below the notch, with a quick squish of the island.
- **Headphones:** a banner when AirPods, other Bluetooth headphones or speakers, or wired headphones
  connect. It shows the battery too, if the device shares it with macOS.
- **Glow:** while music plays the island glows in the artwork's average colour.
- **Clipboard tab:** the last 12 pieces of text you copied; click one to copy it again.
  Kept in memory only, but it shows anything you copy, passwords included.
- **Scroll for volume:** scroll over the expanded island (Home or Timer tab).
- **Weather tab:** current weather and the next six hours.
- **Changing page:** swipe two fingers sideways over the open island, or right-click it.
- **Output button** in the player: moves the sound to the next speaker or headphones. The lock
  screen player also has a like button (Apple Music only).
- **Timer bubble:** with music playing, a running timer gets its own circle beside the notch.
  Point at it to open the Timer tab.
- **Lock screen:** weather, battery and humidity under the clock, and a glass player above your
  account picture. Click the artwork to fill the screen with it; click the big artwork to go back.
  Touch ID works in both.
- **Lyrics** on the lock screen: the speech-bubble button in the player shows them beside the big
  artwork, following the song. Click a line to jump to it. Songs without timings show the
  words as a list to scroll. Eave remembers whether they were on.
- **Liquid Glass** on the lock screen player (macOS 26 or later; older
  versions get a plain blur).

Switch the lock screen off, or choose the weather city, by right-clicking the open
island. Eave has no menu-bar icon, because the island would cover it.

## Limits

- Media works with Spotify and Apple Music only. Recent macOS versions block
  third-party apps from reading system-wide now-playing info (browsers, etc.).
- No notification mirroring.
- Lyrics come from LRCLIB, a free community database, so some songs have none. Eave sends it the
  song title and artist, and only while lyrics are on. Selling the app would need a lyrics licence.
- The timer bubble shows Eave's own timer. macOS doesn't share the Clock app's timers.
- Spotify has no command for liking a track, so the heart is hidden there.
- The lock screen uses a private part of macOS (SkyLight), so a macOS update could break it,
  and the app couldn't go on the Mac App Store with it.
- Weather comes from Open-Meteo, which is free for non-commercial use. Your location is sent
  to it rounded to about a kilometre. It needs a paid plan if you sell the app.

## Layout of the code

| File | Purpose |
| --- | --- |
| `IslandController.swift` | The transparent panel over the notch, hover detection, geometry |
| `IslandView.swift` | All SwiftUI views |
| `MediaMonitor.swift` | Spotify / Music via AppleScript |
| `Models.swift` | Battery, timer, shelf, clipboard |
| `AppDelegate.swift` | Right-click menu, launch at login |
| `LockScreen.swift` | Lock screen player and artwork |
| `Glass.swift` | Liquid Glass, with a blur for older macOS |
| `Lyrics.swift`, `LyricsData.swift` | Finding, reading and showing lyrics |
| `Weather.swift` | Location, forecast loading, weather card |
| `ForecastData.swift` | Reading the weather data |
| `AudioOutput.swift` | Current sound output and switching it |
| `Headphones.swift`, `HeadphonesData.swift` | Battery of headphones that connect |
| `Settings.swift` | Remembered choices |
