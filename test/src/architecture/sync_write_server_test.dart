import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

// The sync engine writes only for a server it took through
// `_serverToWriteFor`, which checks the client against that server's row.

/// Direct reads, by method, and why each may skip the check.
const _direct = <String, String>{
  '_serverToWriteFor': 'the check itself',
  '_runTarget': 'notes who asked; the checked read follows the wait',
  '_runSync': 'reads the pending count of a deferred run',
  '_readRatedAnswers': 'reads what the server is known to send',
};

class _Reads extends RecursiveAstVisitor<void> {
  final methods = <String>[];

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name != 'getActiveServer') return;
    methods.add(
      node.thisOrAncestorOfType<MethodDeclaration>()?.name.lexeme ?? '?',
    );
  }
}

void main() {
  test('the engine takes the server it writes for in one place', () {
    final reads = _Reads();
    parseString(
      content: File('lib/src/features/library/data/library_sync_engine.dart')
          .readAsStringSync(),
    ).unit.accept(reads);
    // One direct read each: a second one in the same method fails too.
    expect(reads.methods, unorderedEquals(_direct.keys));
  });
}
