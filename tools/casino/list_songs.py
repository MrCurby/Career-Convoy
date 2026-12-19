#!/usr/bin/env python3
"""Lists the jukebox's songs for the server: the music files (MP3, or OGG with Vorbis or Opus) in
client/ui/careerConvoy/casino/jukebox/music/, each with its title (the file name, _ as a space)
and length, into Resources/Server/CareerConvoy/lua/careerConvoy/jukeboxSongs.lua. The server
needs the lengths to know when a song is over (jukebox.lua); the clients play the files.

Run it after adding, removing or renaming a song:  python3 tools/casino/list_songs.py
With --check it changes nothing and fails if the list doesn't match the files (tools/test.sh).
Needs only Python.
"""
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MUSIC = ROOT / "client/ui/careerConvoy/casino/jukebox/music"
SONGS = ROOT / "Resources/Server/CareerConvoy/lua/careerConvoy/jukeboxSongs.lua"
PAGE_HEADER = struct.Struct("<4sBBqIIIB")  # capture, version, kind, granule, serial, sequence, checksum, segments
# MP3 frames: kbit/s by bitrate index (layer III), Hz by sample rate index; MPEG 1 first, then 2 and 2.5
MP3_BITRATES = {1: [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320], 2: [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]}
MP3_RATES = {1: [44100, 48000, 32000], 2: [22050, 24000, 16000], 2.5: [11025, 12000, 8000]}
MUSIC_FILES = (".mp3", ".ogg")


def mp3_seconds(path):
    """The length of an MP3 file in s: every frame (after the tags) counted with its samples."""
    data = path.read_bytes()
    offset = 0
    while data[offset:offset + 3] == b"ID3":
        size = data[offset + 6:offset + 10]
        offset += 10 + ((size[0] & 0x7F) << 21 | (size[1] & 0x7F) << 14 | (size[2] & 0x7F) << 7 | (size[3] & 0x7F))
    seconds, frames = 0.0, 0
    while offset + 4 <= len(data):
        header = data[offset:offset + 4]
        version_bits, layer_bits = (header[1] >> 3) & 3, (header[1] >> 1) & 3
        bitrate_index, rate_index = header[2] >> 4, (header[2] >> 2) & 3
        if header[0] != 0xFF or header[1] & 0xE0 != 0xE0 or version_bits == 1 or layer_bits != 1 or bitrate_index in (0, 15) or rate_index == 3:
            if data[offset:offset + 3] == b"TAG" and frames:
                break
            offset += 1  # not a frame here: look for the next one
            continue
        version = {3: 1, 2: 2, 0: 2.5}[version_bits]
        bitrate = MP3_BITRATES[1 if version == 1 else 2][bitrate_index] * 1000
        rate = MP3_RATES[version][rate_index]
        samples = 1152 if version == 1 else 576
        padding = (header[2] >> 1) & 1
        offset += samples // 8 * bitrate // rate + padding
        seconds += samples / rate
        frames += 1
    if not frames:
        raise ValueError(f"{path.name}: no sound in it")
    return seconds


def seconds_of(path):
    """The length of a music file in s (see mp3_seconds and ogg_seconds)."""
    return mp3_seconds(path) if path.suffix.lower() == ".mp3" else ogg_seconds(path)


def ogg_seconds(path):
    """The length of an OGG file in s: the last page's granule position (samples) by the rate in
    the first page (Opus: always 48000 Hz, less the samples skipped at the start)."""
    data = path.read_bytes()
    offset, first_packet, last_granule = 0, None, 0
    while offset + PAGE_HEADER.size <= len(data):
        capture, _, _, granule, _, _, _, segments = PAGE_HEADER.unpack_from(data, offset)
        if capture != b"OggS":
            raise ValueError(f"{path.name}: not an OGG file")
        lengths = data[offset + PAGE_HEADER.size:offset + PAGE_HEADER.size + segments]
        body = offset + PAGE_HEADER.size + segments
        if first_packet is None:
            first_packet = data[body:body + sum(lengths)]
        if granule > 0:
            last_granule = granule
        offset = body + sum(lengths)
    if first_packet is None or last_granule == 0:
        raise ValueError(f"{path.name}: no sound in it")
    if first_packet.startswith(b"\x01vorbis"):
        rate = struct.unpack_from("<I", first_packet, 12)[0]
        return last_granule / rate
    if first_packet.startswith(b"OpusHead"):
        skipped = struct.unpack_from("<H", first_packet, 10)[0]
        return (last_granule - skipped) / 48000
    raise ValueError(f"{path.name}: neither Vorbis nor Opus")


def lua_text(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def song_list():
    """jukeboxSongs.lua for the music files there are now, sorted by name."""
    lines = [
        "-- Career-Convoy :: jukeboxSongs: the jukebox's songs, in the order they play (server)",
        "--",
        "-- Written by tools/casino/list_songs.py from the music files of the client mod",
        "-- (ui/careerConvoy/casino/jukebox/music/): run it again instead of changing this by hand.",
        "",
        "local jukeboxSongs = {",
    ]
    files = sorted((path for path in MUSIC.iterdir() if path.suffix.lower() in MUSIC_FILES), key=lambda path: path.name.lower()) if MUSIC.is_dir() else []
    for path in files:
        title = path.stem.replace("_", " ")
        lines.append(f"\t{{ title = {lua_text(title)}, file = {lua_text(path.name)}, seconds = {seconds_of(path):.1f} }},")
    lines += ["}", "", "return jukeboxSongs", ""]
    return "\n".join(lines)


def main():
    wanted = song_list()
    if "--check" in sys.argv:
        if not SONGS.exists() or SONGS.read_text(encoding="utf-8") != wanted:
            print("Jukebox songs: the list doesn't match the music files; run python3 tools/casino/list_songs.py")
            sys.exit(1)
        print("Jukebox songs: ok")
        return
    SONGS.write_text(wanted, encoding="utf-8", newline="\n")
    print(f"written to {SONGS.relative_to(ROOT)} ({wanted.count('seconds =')} songs)")


if __name__ == "__main__":
    main()
