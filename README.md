# MiP

MiP is a local music player for macOS 26 and later. Open [MiP.xcodeproj](MiP.xcodeproj) and run the **MiP** scheme, or build from Terminal with Xcode 27.2 or later.

```sh
xcodebuild -project MiP.xcodeproj -scheme MiP -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath Build build
open Build/Build/Products/Release/MiP.app
```

## Playback

Choose a music folder with **⌘O**. MiP scans nested folders in the background, remembers the folder with a security-scoped bookmark, and refreshes when it detects changes. Use **⌘R** to refresh manually. Music plays directly from the source folder.

| Key | Action |
| --- | --- |
| Space | Play or pause |
| ← / → | Previous or next track |
| ↑ / ↓ | Volume up or down by 5% |
| ⌘. | Stop and reset position |
| ⌘, | Settings |

The queue popover includes a seek slider and shows the upcoming playback order. Select a track to play it, use the row arrows to reorder upcoming tracks, or remove one from this queue. **Show Library** lets you select any track or use **Play Next** to move it to the front. Shuffle keeps the current track and playback history and rearranges the automatic entries. **Rebuild Queue** starts over with the current shuffle setting. Enable **Playback → Repeat All** to start a new cycle when the queue runs out. macOS Now Playing and media commands use MediaPlayer.

Playback uses Core Audio decoding through AVAudioFile with AVAudioPlayerNode segment scheduling. The stereo effects chain runs at 48 kHz. MP3, M4A/AAC, WAV, AIFF, FLAC, and other Core Audio-compatible files can be played when their codec and stream are readable.

## Metadata

Open **Edit Metadata…** from the player menu. Writable native FLAC files support tag edits and embedded JPEG or PNG covers. MP3, M4A, AAC, WAV, AIFF and other formats expose readable tags as available. MiP uses AVFoundation to read their metadata.

FLAC saves coordinate access, write a replacement on the same volume, and copy the compressed audio frames unchanged. MiP preserves unrelated comment fields and metadata blocks. **Remove Artwork** removes embedded pictures. Artwork files may be up to 12 MiB and 16,000 pixels per side. The editor rejects unsupported FLAC headers and files changed during a save. The implementation follows the FLAC container specification. [RFC 9639](https://www.rfc-editor.org/rfc/rfc9639.html)

## Discord Rich Presence

Open **Settings → Discord** and turn on **Discord Rich Presence**. The setting is off by default. Keep the Discord desktop app running and allow activity sharing in its settings.

MiP uses Discord’s local IPC with a bundled Application ID. The Listening activity shows the song title, artist, album, and playback progress when available. When paused, MiP shows the paused position. It clears the activity when playback stops, sharing is disabled, or MiP quits. Music paths and artwork stay local. [Discord RPC documentation](https://docs.discord.com/developers/topics/rpc)

MiP is sandboxed. A bundled XPC service runs outside the sandbox to reach Discord’s desktop socket. Both use Hardened Runtime.

## Checks

`Scripts/check.sh` requires Xcode, `ffmpeg`, `ffprobe`, and a working macOS audio output. It generates temporary tracks and checks Discord IPC framing and activity payloads, queue history and shuffle, metadata parsing and artwork editing, preservation of compressed FLAC audio, playback and seeking across seven file formats, and PCM differences from all three effects.
