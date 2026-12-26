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
      },
      flags: [
        if (os == OS.windows) ...[
          '/EHsc',
          '/utf-8',
        ] else ...[
          '-fvisibility=hidden',
          '-w',
        ],
        // A symbol nothing provides must fail the build, not dlopen.
        if (os == OS.android || os == OS.linux) '-Wl,--no-undefined',
        if (os == OS.android) ...[
          '-Wl,-z,max-page-size=16384',
          // Keep the static libc++ to ourselves.
          '-Wl,--exclude-libs,ALL',
        ],
      ],
      // log10 and ldexpl. Listed here they come after the sources, which the
      // linker needs.
      libraries: [if (os == OS.android || os == OS.linux) 'm'],
      // Nothing else in the app ships libc++_shared.
      cppLinkStdLib: os == OS.android ? 'c++_static' : null,
    ).run(input: input, output: output);
    output.dependencies.addAll([
      for (final file in files)
        if (file is File) file.uri,
    ]);
  });
}
