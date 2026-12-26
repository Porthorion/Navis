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
it and closes it; its file offset is not used or moved; only a regular file is
read.

Where a file has several tag blocks (ID3v2, APE and ID3v1; ID3v2 and RIFF
INFO), the first one wins each key and the others only fill keys it lacks; nor
do they add another spelling of one it has (`ARTISTS` to `ARTIST`,
`TRACKTOTAL` to `3/12`). The format is taken from the content, then from the
name. Tracker modules are not read.

Gains over 60 dB either way, peaks of zero or less and numbers over 99,999 are
left out. Control and bidirectional override characters are removed (lyrics
keep tabs and line breaks), and a text value is cut at 1 MB.

Not read: `WM/IsCompilation` and `TotalTracks` of WMA, and gain stored only in
an ID3v2 `RVA2` frame. A file name that is not UTF-8 cannot be opened by path.
`readTagsBatch` has no descriptor form, so reading through Android's storage
framework has neither the worker nor the journal.

## Vendored sources

The build hook compiles `vendor/` and `src/`; it downloads nothing. Only these
folders and the licence files were copied, without TagLib's `mod/`, `s3m/`,
`it/` and `xm/`. utfcpp is unmodified. TagLib has the limits marked `Navis:` in
three files; `vendor/taglib-navis.patch` is the whole difference, and applying it
to the release below (`patch -p1`) gives the vendored tree.

| Source | Archive | SHA-256 | Licence |
|---|---|---|---|
| TagLib 2.3.2 `taglib/` | github.com/taglib/taglib/archive/refs/tags/v2.3.2.zip | `9a675a99474bfdc6c845b25b481944c6393b660b7c7f1a4f2e1f6a85daa5a8ef` | LGPL-2.1 or MPL-1.1 |
| utfcpp 4.0.9 `source/` | github.com/nemtrif/utfcpp/archive/refs/tags/v4.0.9.tar.gz | `397a9a2a6ed5238f854f490b0177b840abc6b62571ec3e07baa0bb94d3f14d5a` | BSL-1.0 |

`src/taglib_config.h` replaces the file CMake would write. The shim has its own
read-only stream in place of TagLib's `FileStream`. There is no zlib, so compressed ID3v2 frames are skipped.

## Crashes, damaged files and limits

- A bad file gives a `TagFailure`; no C++ exception leaves the shim. A native
  crash or running out of memory still takes the whole app (an isolate does not
  contain it), so `readTagsBatch` writes each path to a journal before reading
  it. `readTagJournal` names a path once batches have died on it twice in a row.
  Skipping that file is the caller's job.
- One file is `TagError.tooLarge` if TagLib would load a block over 64 MiB,
  read more than 256 MB in all or take more than 5 s reading. The time is
  checked between reads, so a read stalled on a network drive cannot be
  interrupted, and work on data already in memory is not timed. Cancelling a
  batch waits for the file being read.
- Also capped: 256 genre references in a field, 50,000 items split from one
  value and 200,000 in a file, 4 levels and 256 embedded frames in chapters.
  What is past a cap is dropped. A Vorbis comment of more than 50,000 fields,
  which TagLib would drop without a word, is `TagError.tooLarge`, and APE items
  (and some ASF, MP4 and Matroska elements) over 50,000 are dropped.
- The cover limit bounds what is returned, not what TagLib holds while parsing:
  every embedded picture is held. A single 60 MB genre field took 1 GB of
  memory for under a second.
- 32-bit Android is built with 64-bit file offsets, so files over 2 GB are read.
  Sparse 2 GB FLAC, MP3, WavPack, WAV, AIFF, M4A and Ogg files stay within the
  limits with the fingerprint.
- TagLib is not proven safe. UBSan reports null passed to `memcmp` or `memcpy`
  in `tbytevector.cpp` on damaged input; 260,000 mutated files under ASan and
  UBSan, with that one check off, reported nothing else.

## Fingerprint

SHA-256 over a bounded sample of the sound data and its length, to recognise a
file that was moved and retagged. A match is a strong hint, not proof: only the
length and up to three 32 KiB windows are read, so a cut FLAC or one muted word
can still match. Require it to be unique on both sides; a difference proves
nothing.

| Format | Sampled | Retag by mutagen | `ffmpeg -c copy` | Cost per file |
|---|---|---|---|---|
| MP3 (CBR, VBR) | frames without ID3, APE, Lyrics3 or the Xing frame | equal | equal | 0.7 ms |
| FLAC | the audio MD5 and sample count (frames if no MD5) | equal | equal | 0.02 ms |
| M4A | the one `mdat` atom | equal | equal | 0.75 ms |
| Ogg Vorbis | length, start, middle and end of the audio page bodies | equal | equal | 0.85 ms; 1 h file: 3 ms |
| Opus | as Vorbis | equal | equal | 0.85 ms |
| WAV, AIFF, WavPack | the audio chunk or blocks | equal | equal | 0.7 ms |
| ADTS AAC | frames | equal | not tried | 0.8 ms |

Measured with `readTags` from Dart on 200 s files, Linux x64, warm cache (cost
includes reading the tags; 0.01 to 0.06 ms without the fingerprint, and most of
the rest is SHA-256 over up to 96 KB). Ogg reads every page
header once, so its cost grows with the length (a very large one on slow
storage can pass the 5 s, which leaves the tags and no fingerprint). Two different songs of equal
length with the same 8 s of silence at the start differed in every format. Null
for other formats, fragmented, multi-`mdat` or over 1,024-atom MP4, chained, multiplexed or
truncated Ogg, MP3 with junk before the first frame, and a file that shrinks or
fails to read meanwhile. Anything that re-encodes or edits frames (mp3gain)
changes it.

## Tests

```sh
dart pub get && dart test
```

They use the committed files in `test/fixtures/` (CI has no ffmpeg);
`tool/make_fixtures.py` rebuilds them. `tool/check.sh` and the CI `static` job
run them (`tool/bootstrap.sh` resolves the package).

## Platforms

| Platform | State |
|---|---|
| Linux x64 | built and tested; 1.07 MB stripped |
| Android arm64, armv7 | built by the hook (NDK 28.2, API 24, 16 KB pages, static libc++; 1.67 / 1.19 MB stripped), links `libm`, no unresolved symbol; **never loaded or run on a phone or emulator** |
| Windows, macOS, iOS | **not built, not run** (the Windows branch has not been compiled since its long path change). The descriptor reader is refused on Windows |

Speed of a whole library, phones, SAF descriptors and network drives are not
measured. Before shipping, the app needs the TagLib and utfcpp notices.
