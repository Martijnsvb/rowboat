# Rowboat

A native [Jellyfin](https://jellyfin.org) client for the Apple TV 3.

![Rowboat home page](docs/home.png)

The Apple TV 3 is too old for any official Jellyfin app, so this is my attempt at keeping the ATV3 afloat a little longer.

Tested and built for the Apple TV 3,2 (model A1469, Apple TV software 8.4.x, Blackb0x jailbreak) but should work on the Apple TV 3,1 (A1427) as well. Installing requires the device to be jailbroken.

> Disclaimer: this app was built using AI.

## Features

| Feature | Details |
| --- | --- |
| **Quick Connect sign-in** | The Apple TV shows a code, which you approve from another Jellyfin client. No password is ever typed with the remote. |
| **Server discovery** | Finds Jellyfin servers on the local network (UDP broadcast on port 7359). A server address can also be entered with the system keyboard. |
| **Home screen** | A card for every library on the server; Continue Watching, Next Up, and Newly Added in each library. |
| **Library grids** | Sort by name, date added, release date, rating or random; filter by watched state, favorites or genre. The choice is remembered per library. |
| **Detail screens** | For films, series, seasons and episodes: resume or play from the beginning, choose audio and subtitles, mark watched or unwatched. |
| **Player** | Direct play when the Apple TV can decode the file (H.264 in MP4/MOV), with HLS transcoding through the server when it can't. The ATV3 has a single-core A5 with 512 MB of RAM, so realistically any modern file needs to be transcoded. |
| **Player controls** | Subtitles burned in by the server; smooth scrubbing with the arrows, held or tapped; Up Next for the following episode; resume positions and watch state synced with the server. |
| **Settings** | Server, account, streaming quality (4–30 Mbps, 30 Mbps by default), Up Next behavior, and an About screen with version, server and device details. |

I have not implemented a 'search' feature for libraries because typing with the ATV remote is so horrible that I wouldn't wish it upon anyone. And because typing sucks so much just scrolling through your library is probably faster anyway.

## Remote
In the player there are a couple of "hidden" controls which are listed below.

| Button | Action |
| --- | --- |
| Select or Play/Pause | Play or pause; while scrubbing, jump to the marker |
| Left / Right | Scrub 10 s per press; hold to go faster |
| Up | Show or hide the playback overlay |
| Down | Open audio and subtitles menu |
| Menu | Cancel scrubbing, or stop and go back |

## Installing

0. Get your jailbroken Apple TV.
1. Copy a built package to the Apple TV and install it:

   ```sh
   scp org.rowboat.appliance_*.deb root@<apple-tv>:/tmp/
   ssh root@<apple-tv> 'dpkg -i /tmp/org.rowboat.appliance_*.deb && killall -9 AppleTV'
   ```

2. Open **Rowboat** from the main menu, pick your server and sign in with
   Quick Connect. Quick Connect must be enabled on the server.

To uninstall: `dpkg -r org.rowboat.appliance`, then restart the Apple TV UI
(`killall -9 AppleTV`).

## Project layout

```
src/
  BackRow/   Bridge to the Apple TV's private BackRow framework: runtime-created
             appliance and controller classes, main-menu hook, system keyboard
  Core/      Jellyfin API client, device profile, settings, image cache,
             server discovery, logging, debug helpers
  UI/        Screens (Home, grids, details, player, settings, sign-in…) and
             their views, drawn with UIKit and Core Animation
Resources/   Info.plist, main-menu icons, the "Rowboat" tile label
layout/      Package scripts: postinst copies the tile icons into AppleTV.app
```
