#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

xcrun swiftc -swift-version 6 MiP/PlaybackQueue.swift Tests/QueueChecks.swift -o "$work/queue"
"$work/queue"

xcrun swiftc -swift-version 6 MiP/DiscordActivity.swift DiscordIPC/DiscordRPC.swift Tests/DiscordChecks.swift -o "$work/discord"
"$work/discord"

for codec in wav mp3 m4a aac aiff caf flac; do
    ffmpeg -nostdin -v error -f lavfi -i sine=frequency=400:duration=1.8 \
        -metadata title=Before -metadata comment=KeepMe "$work/music.$codec"
done

ffmpeg -nostdin -v error -f lavfi -i color=blue:s=32x32 -frames:v 1 -threads 1 "$work/cover.png"
ffmpeg -nostdin -v error -f lavfi -i color=red:s=32x32 -frames:v 1 -threads 1 "$work/red.png"
ffmpeg -nostdin -v error -f lavfi -i color=gray:s=32x32 -frames:v 1 -threads 1 "$work/gray.png"
ffmpeg -nostdin -v error -f lavfi -i color=red:s=64x32 -f lavfi -i color=cyan:s=64x32 \
    -filter_complex hstack -frames:v 1 -threads 1 "$work/complementary.png"
xcrun swiftc -swift-version 6 MiP/Artwork.swift Tests/ArtworkChecks.swift -o "$work/artwork"
"$work/artwork" "$work/cover.png" "$work/red.png" "$work/gray.png" "$work/complementary.png"

ffmpeg -nostdin -v error -i "$work/music.flac" -map 0:a:0 -c copy -f hash "$work/audio-before"
xcrun swiftc -swift-version 6 MiP/TrackMetadata.swift MiP/FLACMetadata.swift Tests/MetadataChecks.swift -o "$work/metadata"
"$work/metadata" "$work/music.flac" "$work/cover.png"
ffmpeg -nostdin -v error -i "$work/music.flac" -map 0:a:0 -c copy -f hash "$work/audio-after"
cmp "$work/audio-before" "$work/audio-after"
[ "$(ffprobe -v error -show_entries format_tags=comment -of default=nw=1:nk=1 "$work/music.flac")" = KeepMe ]
printf '%s\n' 'Compressed FLAC audio checksum and unrelated comment preserved'

xcrun swiftc -swift-version 6 MiP/AudioEffects.swift MiP/PlaybackEngine.swift Tests/AudioChecks.swift -o "$work/audio"
"$work/audio" "$work/music.wav" "$work/music.mp3" "$work/music.m4a" "$work/music.aac" \
    "$work/music.aiff" "$work/music.caf" "$work/music.flac"
