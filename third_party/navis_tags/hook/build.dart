// Builds TagLib (vendored under vendor/, no download) and the C shim.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final os = input.config.code.targetOS;
    final root = Directory.fromUri(input.packageRoot);
    final taglib = Directory.fromUri(
      input.packageRoot.resolve('vendor/taglib/taglib/'),
    );
    final files = [
      ...taglib.listSync(recursive: true),
      ...Directory.fromUri(input.packageRoot.resolve('src/')).listSync(),
    ];
    String relative(FileSystemEntity entity) =>
        entity.uri.path.substring(root.uri.path.length);
    await CBuilder.library(
      name: 'navis_tags',
      assetName: 'src/reader.dart',
      language: Language.cpp,
      std: 'c++17',
      sources: [
        for (final file in files)
          if (file is File && file.path.endsWith('.cpp')) relative(file),
      ]..sort(),
      includes: [
        'src',
        'vendor/utfcpp/source',
        'vendor/taglib/taglib',
        for (final entry in files)
          if (entry is Directory) relative(entry),
      ],
      defines: {
        'TAGLIB_STATIC': '1',
        'NDEBUG': '1',
        // 32-bit Android: makes TagLib's off_t offsets 64-bit (API 24 up).
        if (os == OS.android) '_FILE_OFFSET_BITS': '64',
        // Lets the tests lower the limits and read the counters. Only this
        // package's own pubspec asks, so no app ships them.
        if (input.userDefines['test_hooks'] == true) 'NAVIS_TEST_HOOKS': '1',
      },
      flags: [
        if (os == OS.windows) ...[
          '/EHsc',
          '/utf-8',
        ] else ...[
          '-fvisibility=hidden',
          '-w',
          // operator new in src/guard.cpp counts and refuses: the compiler
          // must not assume it does neither. Only clang has this flag (GCC
          // refuses it), so the build needs clang.
          '-fno-assume-sane-operator-new',
        ],
        // A symbol nothing provides must fail the build, not dlopen.
        if (os == OS.android || os == OS.linux) '-Wl,--no-undefined',
        // Nothing but the shim is exported: our operator new stays ours, and
        // the static C++ library calls it instead of another one's.
        if (os == OS.android || os == OS.linux) ...[
          '-static-libgcc',
          // Not -Wl, which splits a path at its commas.
          '-Xlinker',
          '--version-script=${input.packageRoot.resolve('src/navis_tags.map').toFilePath()}',
        ],
        if (os == OS.android) '-Wl,-z,max-page-size=16384',
        // The same on Apple's linker, which has no version scripts.
        if (os == OS.macOS || os == OS.iOS)
          '-Wl,-exported_symbol,_navis_tags_*',
      ],
      // log10 and ldexpl. Listed here they come after the sources, which the
      // linker needs.
      // The C++ library inside this one, so that what it allocates (strings
      // as they grow) goes through the guard too.
      libraries: [
        if (os == OS.linux) ':libstdc++.a',
        if (os == OS.android || os == OS.linux) 'm',
      ],
      // Nothing else in the app ships libc++_shared.
      cppLinkStdLib: switch (os) {
        OS.android => 'c++_static',
        OS.linux => ':libstdc++.a',
        _ => null,
      },
    ).run(input: input, output: output);
    // The folders too, so that a new source file rebuilds.
    output.dependencies.addAll([
      input.packageRoot.resolve('src/'),
      taglib.uri,
      for (final entry in files) entry.uri,
    ]);
  });
}
