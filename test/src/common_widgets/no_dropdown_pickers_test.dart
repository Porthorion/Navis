import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// DD1: a value choice is a settings value row + choice sheet, or (for a view
/// change such as a sort or a preset) a NavisMenuPicker menu. Material's
/// dropdown widgets must not come back.
void main() {
  test('lib/ has no DropdownButton or DropdownMenu', () {
    final dropdown = RegExp(r'\bDropdown(Button|ButtonFormField|Menu)\b');
    final offenders = <String>[];
    for (final file in Directory('lib/src').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (dropdown.hasMatch(source)) offenders.add(file.path);
    }
    expect(offenders, isEmpty);
  });
}
