#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Rewrites test/fixtures/ (committed; CI has no ffmpeg). Needs ffmpeg and mutagen.

<name>.<ext>        a tagged quarter-second tone
retag.<ext>         the same audio with other, longer tags (and moved atoms in M4A)
other.<ext>         a different tone of the same length with the same tags
flac.mka, flac.mp4  FLAC in other containers, as ffmpeg tags it
title.webm          ffmpeg's title goes to the segment, not to a TITLE tag
"""
import base64
import pathlib
import shutil
import subprocess
import tempfile

from mutagen.aiff import AIFF
from mutagen.apev2 import APEValue, BINARY
from mutagen.flac import FLAC, Picture
from mutagen.id3 import (APIC, TALB, TCMP, TCON, TDRC, TIT2, TPE1, TPE2, TPOS,
                         TRCK, TSRC, TXXX, UFID, USLT)
from mutagen.mp3 import MP3
from mutagen.mp4 import MP4, MP4Cover, MP4FreeForm
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from mutagen.wave import WAVE
from mutagen.wavpack import WavPack

OUT = pathlib.Path(__file__).resolve().parent.parent / 'test' / 'fixtures'
TITLE = 'Tïtle – 東京 Ωмега'
ARTISTS = ['Artist Öne', 'アーティスト Two']
ALBUM_ARTISTS = ['Album Artist', 'Группа']
ALBUM = 'Albüm 名'
GENRES = ['Jazz', 'Électro']
LYRICS = 'line one\nзвезда line two'
RECORDING = '11111111-2222-3333-4444-555555555555'
RELEASE = '66666666-7777-8888-9999-000000000000'
ARTIST_IDS = ['aaaaaaaa-0000-0000-0000-000000000001',
              'aaaaaaaa-0000-0000-0000-000000000002']
ALBUM_ARTIST_ID = 'bbbbbbbb-0000-0000-0000-000000000001'
ISRC = 'GBAYE0000001'
GAIN = {'replaygain_track_gain': '-6.50 dB', 'replaygain_track_peak': '0.988000',
        'replaygain_album_gain': '-7.10 dB', 'replaygain_album_peak': '0.999000'}


def ffmpeg(*args):
    subprocess.run(['ffmpeg', '-v', 'error', '-y', *map(str, args)], check=True)


def tone(path, frequency, *codec):
    ffmpeg('-f', 'lavfi', '-i', f'sine=frequency={frequency}:duration=0.25:sample_rate={codec[0]}',
           '-ac', '1', '-map_metadata', '-1', '-fflags', '+bitexact',
           '-flags:a', '+bitexact', *codec[1:], path)


def id3(tags, title, cover):
    frames = [TIT2(3, title), TPE1(3, ARTISTS), TPE2(3, ALBUM_ARTISTS), TALB(3, ALBUM),
              TRCK(3, '3/12'), TPOS(3, '1/2'), TDRC(3, '1999-04-02'), TCON(3, GENRES),
              TCMP(3, '1'), TSRC(3, ISRC), UFID('http://musicbrainz.org', RECORDING.encode()),
              TXXX(3, 'MusicBrainz Album Id', [RELEASE]),
              TXXX(3, 'MusicBrainz Artist Id', ARTIST_IDS),
              TXXX(3, 'MusicBrainz Album Artist Id', [ALBUM_ARTIST_ID]),
              APIC(3, 'image/jpeg', 3, '', cover), USLT(3, 'eng', '', LYRICS),
              *[TXXX(3, k, [v]) for k, v in GAIN.items()]]
    for frame in frames:
        tags.add(frame)


def vorbis_fields(title):
    return {'TITLE': title, 'ARTIST': ARTISTS, 'ALBUMARTIST': ALBUM_ARTISTS, 'ALBUM': ALBUM,
            'TRACKNUMBER': '3', 'TRACKTOTAL': '12', 'DISCNUMBER': '1', 'DISCTOTAL': '2',
            'DATE': '1999-04-02', 'GENRE': GENRES, 'COMPILATION': '1', 'ISRC': ISRC,
            'MUSICBRAINZ_TRACKID': RECORDING, 'MUSICBRAINZ_ALBUMID': RELEASE,
            'MUSICBRAINZ_ARTISTID': ARTIST_IDS, 'MUSICBRAINZ_ALBUMARTISTID': ALBUM_ARTIST_ID,
            'LYRICS': LYRICS}


def picture(cover):
    p = Picture()
    p.data, p.type, p.mime, p.width, p.height, p.depth = cover, 3, 'image/jpeg', 16, 16, 24
    return p


def tag(path, title, cover, extra=''):
    ext = path.suffix[1:]
    if ext in ('mp3', 'wav', 'aiff'):
        audio = {'mp3': MP3, 'wav': WAVE, 'aiff': AIFF}[ext](path)
        if audio.tags is None:
            audio.add_tags()
        id3(audio.tags, title, cover)
        if extra:
            audio.tags.add(TXXX(3, 'comment', [extra]))
        audio.save()
        return
    if ext == 'm4a':
        audio = MP4(path)
        if audio.tags is None:
            audio.add_tags()
        audio['\xa9nam'], audio['\xa9ART'], audio['aART'] = title, ARTISTS, ALBUM_ARTISTS
        audio['\xa9alb'], audio['\xa9day'], audio['\xa9gen'] = ALBUM, '1999-04-02', GENRES
        audio['trkn'], audio['disk'], audio['cpil'] = [(3, 12)], [(1, 2)], True
        audio['\xa9lyr'] = LYRICS
        audio['covr'] = [MP4Cover(cover, MP4Cover.FORMAT_JPEG)]
        free = {'MusicBrainz Track Id': [RECORDING], 'MusicBrainz Album Id': [RELEASE],
                'MusicBrainz Artist Id': ARTIST_IDS,
                'MusicBrainz Album Artist Id': [ALBUM_ARTIST_ID], 'ISRC': [ISRC],
                **{k: [v] for k, v in GAIN.items()}}
        if extra:
            free['comment'] = [extra]
        for key, values in free.items():
            audio['----:com.apple.iTunes:' + key] = [MP4FreeForm(v.encode()) for v in values]
        audio.save()
        return
    if ext == 'wv':
        audio = WavPack(path)
        if audio.tags is None:
            audio.add_tags()
        fields = {**vorbis_fields(title), **{k.upper(): v for k, v in GAIN.items()}}
        renamed = {'ALBUMARTIST': 'Album Artist', 'TRACKNUMBER': 'Track', 'DISCNUMBER': 'Disc'}
        for key, value in fields.items():
            audio[renamed.get(key, key)] = value
        audio['Cover Art (Front)'] = APEValue(b'cover.jpg\0' + cover, BINARY)
    else:
        audio = {'flac': FLAC, 'ogg': OggVorbis, 'opus': OggOpus}[ext](path)
        for key, value in vorbis_fields(title).items():
            audio[key] = value
        if ext == 'opus':
            audio['R128_TRACK_GAIN'], audio['R128_ALBUM_GAIN'] = '-384', '-512'
        else:
            for key, value in GAIN.items():
                audio[key.upper()] = value
        if ext == 'flac':
            audio.clear_pictures()
            audio.add_picture(picture(cover))
        else:
            audio['METADATA_BLOCK_PICTURE'] = base64.b64encode(picture(cover).write()).decode()
    if extra:
        audio['COMMENT'] = extra
    audio.save()


FORMATS = {
    'mp3': ('8000', '-c:a', 'libmp3lame', '-b:a', '8k', '-id3v2_version', '0'),
    'flac': ('8000', '-c:a', 'flac'),
    'ogg': ('8000', '-c:a', 'libvorbis'),
    'opus': ('48000', '-c:a', 'libopus', '-b:a', '12k'),
    'm4a': ('8000', '-c:a', 'aac', '-b:a', '12k'),
    'wav': ('8000', '-c:a', 'pcm_u8'),
    'aiff': ('8000', '-c:a', 'pcm_s8'),
    'wv': ('8000', '-c:a', 'wavpack'),
}

if __name__ == '__main__':
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir(parents=True)
    with tempfile.TemporaryDirectory() as temp:
        jpg = pathlib.Path(temp) / 'cover.jpg'
        ffmpeg('-f', 'lavfi', '-i', 'color=red:size=16x16', '-frames:v', '1', jpg)
        cover = jpg.read_bytes()
        for ext, codec in FORMATS.items():
            for name, frequency in (('full', 440), ('other', 660)):
                tone(OUT / f'{name}.{ext}', frequency, *codec)
            shutil.copy(OUT / f'full.{ext}', OUT / f'retag.{ext}')
            tag(OUT / f'full.{ext}', TITLE, cover)
            tag(OUT / f'other.{ext}', TITLE, cover)
            if ext == 'm4a':  # moov moves in front of mdat
                ffmpeg('-i', OUT / 'retag.m4a', '-c', 'copy', '-movflags', '+faststart',
                       '-fflags', '+bitexact', OUT / 'moved.m4a')
                shutil.move(OUT / 'moved.m4a', OUT / 'retag.m4a')
            # Opus: a comment over 64 KiB adds a header page, so every audio page is renumbered.
            extra = 'x' * (70000 if ext == 'opus' else 1500)
            tag(OUT / f'retag.{ext}', 'Another title', cover, extra)
        for name, codec in (('flac.mka', ('8000', '-c:a', 'flac')),
                            ('flac.mp4', ('8000', '-c:a', 'flac', '-movflags', '+faststart')),
                            ('title.webm', ('48000', '-c:a', 'libopus', '-b:a', '12k'))):
            tone(OUT / name, 440, *codec,
                 '-metadata', 'title=Sine title', '-metadata', 'artist=Sine artist')
        tone(OUT / 'full.aac', 440, '8000', '-c:a', 'aac', '-b:a', '12k', '-f', 'adts')
        # ID3v1 only: 'TAG', title, artist, 65 more bytes of nothing.
        tone(OUT / 'v1.mp3', 440, '8000', '-c:a', 'libmp3lame', '-b:a', '8k',
             '-id3v2_version', '0')
        v1 = b'TAG' + b'Old'.ljust(30, b'\0') + b'V1 Artist'.ljust(30, b'\0') + bytes(65)
        with open(OUT / 'v1.mp3', 'ab') as file:
            file.write(v1)
    print(sum(f.stat().st_size for f in OUT.iterdir()), 'bytes')
