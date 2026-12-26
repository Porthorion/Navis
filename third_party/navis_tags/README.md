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
name, except that Matroska and MP4 are known by their first bytes whatever is
inside them. Where there is no `TITLE`, the container's own title stands in
(ffmpeg's Matroska and WebM files). Tracker modules are not read.

Gains over 60 dB either way, peaks of zero or less and numbers over 99,999 are
left out. Control and bidirectional override characters are removed; outside
lyrics a tab or line break becomes a space. A text value is cut at 1 MB, and a
file with more than 16 MB of text in all (keys included) is too large.

Not read: `WM/IsCompilation` and `TotalTracks` of WMA, and gain stored only in
an ID3v2 `RVA2` frame. A file name that is not UTF-8 cannot be opened by path.
`readTagsBatch` has no descriptor form, so reading through Android's storage
framework has neither the worker nor the journal.

## Vendored sources

The build hook compiles `vendor/` and `src/`; it downloads nothing. Only these
folders and the licence files were copied, without TagLib's `mod/`, `s3m/`,
`it/` and `xm/`. utfcpp is unmodified. TagLib differs only where marked
`Navis:`, so that a read refused half way does not leak what it had parsed: a
new ID3v2 frame, FLAC metadata block or Ogg picture is freed if something
throws before its list has it (up to 40 MB was left behind), and a frame ID is
copied rather than shared with the tag's buffer (one leaked 16-byte header kept
12 MB). `vendor/taglib-navis.patch` is the whole difference, and applying it to the release below (`patch -p1`) gives the
vendored tree.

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
  it. `readTagJournal` names a path once batches have died on it twice. The path
  stays in the journal while batches read other files (one such path at a time;
  a newer death replaces it) and until it is read once. Skipping that file, and
  remembering that, is the caller's job.
- One read is `TagError.tooLarge` once it holds more than 128 MB, uses more
  than 10 s of CPU time, has TagLib load a block over 64 MiB or reads more than
  256 MB. CPU time, so that slow storage or a paused app does not fail a healthy
  file; a read stalled on a network drive cannot be interrupted. The fingerprint
  has another 10 s, and running out there drops only the fingerprint. Cancelling
  a batch waits for the file being read.
- Memory and CPU time are held by `src/guard.cpp`: the library replaces
  `operator new` for itself alone, with the C++ library linked into it (exports
  are the shim only), so that what `std::string` grows by is counted too. Both
  limits are per reading thread: several reads at once add up. The CPU clock is
  looked at on allocations and stream reads, so a loop that does neither is not
  stopped; none is known. The guard costs about 20 microseconds on a small file
  and 5 ms on a 10 hour Opus file (native reader alone, Linux x64).
- A refused read can leak what TagLib held by a raw pointer: under 32 KB with
  every allocation failed in turn on files with 10 to 15 MB of text or pictures
  (ID3v2, FLAC, M4A, Ogg, Opus, WavPack, WMA, Matroska).
- A Vorbis comment of more than 50,000 fields, which TagLib would drop without a
  word, is `TagError.tooLarge`; TagLib itself drops APE items (and some ASF, MP4
  and Matroska elements) over 50,000. An MP4 with more than 50,000 parts
  (atoms) before the end of its tags is refused as a whole, as unreadable.
- There is no duration for the fragmented M4A and the Ogg FLAC that ffmpeg
  writes.
- The cover limit bounds what is returned, not what TagLib holds while parsing:
  every embedded picture is held, and counts towards the 128 MB. A returned
  40 MB cover of an MP3 or M4A takes 80 MB, a 15 MB cover of an Ogg or Opus
  file 105 MB; a 40 MB one there is too large. Very large covers are refused:
  in Opus above about 23 MB, in FLAC above about 11 scans of 10 MB.
- 32-bit Android is built with 64-bit file offsets, so files over 2 GB are read.
  Sparse 2 GB FLAC, MP3, WavPack, WAV, AIFF, M4A and Ogg files stay within the
  limits with the fingerprint.
- TagLib is not proven safe. UBSan reports null passed to `memcmp` or `memcpy`
  in `tbytevector.cpp` on damaged input. With that one check off, ASan and UBSan
  reported nothing for failed allocations (every early one and samples of the
  rest, over the fixtures and the hostile files) or for 5,000 mutated files, a
  third of them with a failed allocation.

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
header once, so its cost grows with the length. Two different songs of equal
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
`tool/make_fixtures.py` rebuilds them. The hostile files are generated, and read
by a reader that each test run compiles with `dart build cli`; only the native
library it links is kept between runs (in `.dart_tool`, about a minute to build
the first time). `tool/check.sh` and the CI `static` job run them
(`tool/bootstrap.sh` resolves the package). The build needs clang and, on Linux,
the static `libstdc++.a`.

The tests lower the limits through two functions that are built only where the
`test_hooks` user define is true. This package's `pubspec.yaml` sets it, which
counts only when the package is the root one, so an app does not ship them.

## Platforms

| Platform | State |
|---|---|
| Linux x64 | built and tested, the guard in the Dart VM and in a C++ program with its own libstdc++; 2.46 MB stripped |
| Android arm64, armv7, x86_64 | built by the hook (NDK 28.2, API 24, 16 KB pages, static libc++; 1.76 / 1.27 / 1.69 MB stripped); by the symbol table only the shim is exported and no `std::` symbol or `operator new` is left to bind. arm64 (translated) and x86_64 read files in an app on an Android 15 emulator; no real phone yet |
| Windows x64 | built with MSVC, the tests pass in CI. The descriptor reader is refused |
| macOS arm64 | built, the tests pass in CI |
| iOS arm64 | built into an app as its own framework (0.96 MB), only the shim exported; an app on the simulator read the six formats; **not run on an iPhone** |

Before the reader ships on a platform not yet tested, the test "the guard is
active" and a sweep of failed allocations must pass there. Apple's libc++ cannot
be linked statically, so `src/guard.cpp` compiles the string templates into the
library: strings that grew inside libc++ would escape the guard.

Speed of a whole library, phones, SAF descriptors and network drives are not
measured. Before shipping, the app needs the TagLib and utfcpp notices.
