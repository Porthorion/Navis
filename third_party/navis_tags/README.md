# navis_tags

Read-only audio tag reader: [TagLib](https://taglib.org) behind a small C shim
(`src/`) and `dart:ffi`. It writes no tags and opens no network connection. It
is a pure Dart package and is **not wired into the app** yet.

```dart
final result = readTags(path, maxCoverBytes: 10 << 20, fingerprint: true);
switch (result) {
  case TrackTags(): print('${result.title} ${result.artists}');
  case TagFailure(): print(result.error);
}
await for (final r in readTagsBatch(paths, journalPath: journal)) {}
```

`readTagsFd` reads an open descriptor (Android). The caller keeps ownership of
it and closes it; its file offset moves; one that cannot seek is refused.

## Vendored sources

The build hook compiles `vendor/` and `src/`; it downloads nothing. The sources
are unmodified; only these folders and the licence files were copied.

| Source | Archive | SHA-256 | Licence |
|---|---|---|---|
| TagLib 2.3.2 `taglib/` | github.com/taglib/taglib/archive/refs/tags/v2.3.2.zip | `9a675a99474bfdc6c845b25b481944c6393b660b7c7f1a4f2e1f6a85daa5a8ef` | LGPL-2.1 or MPL-1.1 |
| utfcpp 4.0.9 `source/` | github.com/nemtrif/utfcpp/archive/refs/tags/v4.0.9.tar.gz | `397a9a2a6ed5238f854f490b0177b840abc6b62571ec3e07baa0bb94d3f14d5a` | BSL-1.0 |

`src/config.h` and `src/taglib_config.h` replace the files CMake would write.
There is no zlib, so compressed ID3v2 frames are skipped.

## Crashes, damaged files and limits

- A bad file gives a `TagFailure`; no C++ exception leaves the shim. A native
  crash still takes the process (an isolate does not contain it), so
  `readTagsBatch` writes each path to a journal before reading it;
  `readTagJournal` names it after a restart. Skipping that file is the caller's
  job.
- TagLib may not load a block over 64 MiB (`TagError.tooLarge`). The cover limit
  bounds what is returned, not what TagLib holds while parsing, and data spread
  over many Ogg pages is not covered by the block limit. 7-minute 96 kHz WAV,
  AIFF, FLAC, WavPack and ALAC files (120 to 242 MB) and a 108 MB MP3 read
  normally, with and without the fingerprint.
- TagLib is not proven safe. Under UBSan it passes null to `memcpy` in
  `tbytevector.cpp` on some damaged input.

## Fingerprint

SHA-256 over a bounded sample of the sound data and its length, to recognise a
file that was moved and retagged. Treat a match as a hint and require it to be
unique on both sides; a difference proves nothing.

| Format | Sampled | Retag by mutagen | `ffmpeg -c copy` | Cost per file |
|---|---|---|---|---|
| MP3 (CBR, VBR) | frames without ID3, APE, Lyrics3 or the Xing frame | equal | equal | 0.9 ms |
| FLAC | the audio MD5 and sample count (frames if no MD5) | equal | equal | 0.07 ms |
| M4A | the one `mdat` atom | equal | equal, atoms moved | 1.0 ms |
| Ogg Vorbis | first and last packet bytes (no length) | equal | equal | 2.0 ms |
| Opus | as Vorbis | equal | equal | 1.9 ms |
| WAV, AIFF, WavPack | the audio chunk or blocks | equal | equal | 1.2 ms |
| ADTS AAC | frames | equal | not tried | 1.8 ms |

Measured on 200 s files on Linux x64 with a warm cache and NVMe (cost includes
reading the tags, 0.03 to 0.6 ms without the fingerprint). Two different songs
of equal length with the same 8 s of silence at the start differed in every
format. Null for other formats, fragmented or multi-`mdat` MP4, chained or
truncated Ogg, and MP3 with junk before the first frame. Anything that
re-encodes or edits frames (mp3gain) changes it.

## Tests

```sh
dart pub get && dart test
```

They use the committed files in `test/fixtures/` (CI has no ffmpeg);
`tool/make_fixtures.py` rebuilds them. `tool/check.sh` formats and analyzes this
package (`tool/bootstrap.sh` resolves it) but does **not** run its tests.

## Platforms

| Platform | State |
|---|---|
| Linux x64 | built and tested; 1.15 MB stripped |
| Android arm64, armv7 | compiled and linked through the hook (NDK 28.2, 16 KB pages, static libc++; 1.78 / 1.26 MB stripped); **never run** |
| Windows, macOS, iOS | **not built, not run**. The descriptor reader is refused on Windows |

Speed of a whole library, phones, SAF descriptors and network drives are not
measured. Before shipping, the app needs the TagLib and utfcpp notices.
