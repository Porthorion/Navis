// Every shadow and gradient in lib/src must honour Flat Surfaces (#1880).
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _exceptionsPath = 'test/src/theme/flat_decoration_exceptions.json';

const _help =
    'Wrap the shadow or gradient in NavisColorStyleData.of(context).shadows('
    'FlatArea.x, ...) or .gradient(FlatArea.x, ...) so Flat Surfaces removes '
    'it. If it must stay, add it to $_exceptionsPath with the reason.';

/// Constructions and decoration helpers that need the gate.
const _decorations = <String>{
  'BoxShadow',
  'Shadow',
  'LinearGradient',
  'RadialGradient',
  'SweepGradient',
  'easedFadeGradient',
  'homeTileGradient',
  'lyricsFadeGradient',
  'dockHaloShadow',
  'ArtworkScrim',
  'drawShadow',
};

/// Ungated decorations in [source], one `kind<TAB>declaration` per use.
// ponytail: syntax only, so a `.new(...)` shorthand or a tear-off is missed;
// resolve the unit if one ever slips through.
List<String> _scan(String source) {
  final visitor = _Decorations();
  parseString(content: source).unit.accept(visitor);
  return visitor.found;
}

class _Decorations extends RecursiveAstVisitor<void> {
  final found = <String>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target?.toSource();
    _check(node, '${target == null ? '' : '$target.'}${node.methodName.name}');
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _check(node, node.constructorName.toSource());
    super.visitInstanceCreationExpression(node);
  }

  void _check(AstNode node, String callee) {
    final parts = callee.split('<').first.split('.');
    final painted =
        parts.length > 1 &&
        parts[parts.length - 2] == 'Gradient' &&
        const {'linear', 'radial', 'sweep'}.contains(parts.last);
    if (!painted && !_decorations.contains(parts.last)) return;
    if (_gated(node)) return;
    found.add(
      '${painted ? 'Gradient.${parts.last}' : parts.last}\t${_owner(node)}',
    );
  }

  /// Inside `shadows(FlatArea.x, ...)` or `gradient(FlatArea.x, ...)`.
  static bool _gated(AstNode node) {
    for (var up = node.parent; up != null; up = up.parent) {
      if (up is! MethodInvocation) continue;
      if (!const {'shadows', 'gradient'}.contains(up.methodName.name)) continue;
      final area = up.argumentList.arguments.firstOrNull?.toSource() ?? '';
      if (area.startsWith('FlatArea.') || area.startsWith('.')) return true;
    }
    return false;
  }

  /// `Class.member`, or the top-level declaration's name.
  static String _owner(AstNode node) {
    final names = <String>[];
    for (AstNode? up = node; up != null; up = up.parent) {
      final name = switch (up) {
        ClassDeclaration() => up.namePart.typeName.lexeme,
        EnumDeclaration() => up.namePart.typeName.lexeme,
        MixinDeclaration() => up.name.lexeme,
        ExtensionDeclaration() => up.name?.lexeme,
        MethodDeclaration() => up.name.lexeme,
        ConstructorDeclaration() => up.name?.lexeme ?? 'new',
        FunctionDeclaration() when up.parent is CompilationUnit =>
          up.name.lexeme,
        VariableDeclaration()
            when up.parent?.parent is FieldDeclaration ||
                up.parent?.parent is TopLevelVariableDeclaration =>
          up.name.lexeme,
        _ => null,
      };
      if (name != null) names.insert(0, name);
    }
    return names.join('.');
  }
}

/// What differs between the [found] uses and the [exceptions] file.
List<String> _compare(
  Map<String, int> found,
  List<Map<String, dynamic>> exceptions,
) {
  final problems = <String>[];
  final listed = <String, int>{};
  for (final entry in exceptions) {
    final key = '${entry['path']}\t${entry['kind']}\t${entry['name']}';
    if ((entry['reason'] as String? ?? '').trim().isEmpty) {
      problems.add('exception without a reason: $key');
    }
    if (listed.containsKey(key)) problems.add('duplicate exception: $key');
    listed[key] = entry['count'] as int? ?? 1;
  }
  for (final key in {...found.keys, ...listed.keys}) {
    final actual = found[key] ?? 0;
    final allowed = listed[key] ?? 0;
    if (actual > allowed) {
      problems.add('$key: $actual ungated, $allowed excepted');
    } else if (actual < allowed) {
      problems.add('stale exception $key: $allowed listed, $actual found');
    }
  }
  return problems..sort();
}

Map<String, int> _scanLib() {
  final found = <String, int>{};
  for (final file in Directory('lib/src').listSync(recursive: true)) {
    final path = file.path.replaceAll(r'\', '/');
    if (file is! File || !path.endsWith('.dart')) continue;
    if (path.endsWith('.g.dart') || path.endsWith('.freezed.dart')) continue;
    for (final use in _scan(file.readAsStringSync())) {
      found.update('$path\t$use', (count) => count + 1, ifAbsent: () => 1);
    }
  }
  return found;
}

void main() {
  test('lib/src shadows and gradients honour Flat Surfaces', () {
    final exceptions = (jsonDecode(
      File(_exceptionsPath).readAsStringSync(),
    ) as List<dynamic>).cast<Map<String, dynamic>>();
    expect(_compare(_scanLib(), exceptions), isEmpty, reason: _help);
  });

  test('an ungated decoration is found in every spelling', () {
    expect(
      _scan('''
class A {
  Object build() => [
    BoxShadow(),
    const ui.Shadow(),
    const <BoxShadow>[BoxShadow()],
    new LinearGradient(colors: []),
    ui.Gradient.linear(a, b, c),
    const Gradient.radial(a, b, c),
    canvas.drawShadow(path, color, 1, false),
    dockHaloShadow(context),
    common.ArtworkScrim(alphas: []),
    Shadow.convertRadiusToSigma(1),
  ];
}
'''),
      [
        'BoxShadow\tA.build',
        'Shadow\tA.build',
        'BoxShadow\tA.build',
        'LinearGradient\tA.build',
        'Gradient.linear\tA.build',
        'Gradient.radial\tA.build',
        'drawShadow\tA.build',
        'dockHaloShadow\tA.build',
        'ArtworkScrim\tA.build',
      ],
    );
  });

  test('a decoration inside the shared helper passes', () {
    expect(
      _scan('''
Object f(style) => [
  style.shadows(FlatArea.surfaces, const <BoxShadow>[BoxShadow()]),
  NavisColorStyleData.of(context).gradient(
    FlatArea.nowPlaying,
    const LinearGradient(colors: []),
  ),
  shadows(other, [BoxShadow()]),
];
'''),
      ['BoxShadow\tf'],
    );
  });

  test('stale, reason-less and outgrown exceptions fail', () {
    const entry = <String, dynamic>{
      'path': 'a.dart',
      'kind': 'BoxShadow',
      'name': 'A.build',
      'reason': 'why',
    };
    const key = 'a.dart\tBoxShadow\tA.build';
    expect(_compare({key: 1}, [entry]), isEmpty);
    expect(_compare({}, [entry]), hasLength(1));
    expect(_compare({key: 2}, [entry]), hasLength(1));
    expect(
      _compare(
        {key: 1},
        [
          {...entry, 'reason': ' '},
        ],
      ),
      hasLength(1),
    );
  });
}
