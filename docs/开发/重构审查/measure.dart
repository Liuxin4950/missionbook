// 在 missionbook-flutter 根目录用本项目的 .dart_tool/package_config.json 执行。
// 仅读取源文件。标准输出为 JSON。解析失败直接退出，防止漏计。
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

typedef Row = Map<String, Object?>;

class Structure extends RecursiveAstVisitor<void> {
  Structure(this.file, this.lines);
  final String file;
  final LineInfo lines;
  final types = <Row>[];
  final signatures = <Row>[];
  int line(int offset) => lines.getLocation(offset).lineNumber;

  void signature(
    AnnotatedNode node,
    String kind,
    String name,
    FormalParameterList? parameters,
  ) {
    if (parameters == null) return;
    final owner = node.thisOrAncestorOfType<ClassDeclaration>();
    signatures.add({
      'file': file,
      'line': line(node.firstTokenAfterCommentAndMetadata.offset),
      'kind': kind,
      'name': owner == null ? name : '${owner.namePart.typeName.lexeme}.$name',
      'parameters': parameters.parameters.length,
      'doc': node.documentationComment != null,
    });
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final fields = <String>[];
    var bools = 0;
    var mutable = 0;
    final body = node.body;
    if (body is BlockClassBody) {
      for (final member in body.members.whereType<FieldDeclaration>()) {
        if (member.isStatic) continue;
        final list = member.fields;
        for (final variable in list.variables) {
          fields.add(variable.name.lexeme);
          if (!list.isFinal && !list.isConst) mutable++;
          if (const {'bool', 'bool?'}.contains(list.type?.toSource())) bools++;
        }
      }
    }
    types.add({
      'file': file,
      'line': line(node.namePart.offset),
      'name': node.namePart.typeName.lexeme,
      'extends': node.extendsClause?.superclass.toSource(),
      'fields': fields.length,
      'nonFinal': mutable,
      'explicitBool': bools,
      'initialFields': fields.where((s) => s.startsWith('_initial')).length,
    });
    super.visitClassDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    signature(node, 'constructor', node.name?.lexeme ?? 'new', node.parameters);
    super.visitConstructorDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (!node.isGetter && !node.isSetter) {
      signature(node, 'method', node.name.lexeme, node.parameters);
    }
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is CompilationUnit) {
      signature(
        node,
        'function',
        node.name.lexeme,
        node.functionExpression.parameters,
      );
    }
    super.visitFunctionDeclaration(node);
  }
}

String classify(String path) {
  final parts = path.split('/');
  if (parts[0] == 'packages') return parts[1];
  if (parts.length == 2) return 'app';
  if (parts.length > 3 &&
      const {'application', 'data', 'presentation'}.contains(parts[1])) {
    return '${parts[1]}/${parts[2]}';
  }
  return parts[1];
}

void main(List<String> args) {
  final roots = args.isEmpty
      ? ['lib', 'packages/agent_core/lib', 'packages/dsh_client/lib']
      : args;
  final groups = <String, Object>{};
  for (final root in roots) {
    final files =
        Directory(root)
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where(
              (f) =>
                  f.path.endsWith('.dart') &&
                  !RegExp(r'\.(g|freezed|gen)\.dart$').hasMatch(f.path),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    if (files.isEmpty) throw StateError('没有找到源文件 $root');
    var physicalLines = 0, codeLines = 0, tokens = 0;
    final filesData = <Row>[], classes = <Row>[], signatures = <Row>[];
    for (final file in files) {
      final source = file.readAsStringSync();
      final path = file.path.replaceAll('\\', '/');
      final parsed = parseString(content: source, path: path);
      final structure = Structure(path, parsed.lineInfo);
      parsed.unit.accept(structure);
      final physical = const LineSplitter().convert(source).length;
      final occupied = <int>{};
      var tokenCount = 0;
      // 普通词法 token 不含注释。跨行字符串按其覆盖的源码行计算。
      for (var t = parsed.unit.beginToken; !t.isEof; t = t.next!) {
        if (t.isSynthetic || t.length == 0) continue;
        tokenCount++;
        final last = structure.line(t.end - 1);
        for (var i = structure.line(t.offset); i <= last; i++) {
          occupied.add(i);
        }
      }
      physicalLines += physical;
      codeLines += occupied.length;
      tokens += tokenCount;
      classes.addAll(structure.types);
      signatures.addAll(structure.signatures);
      filesData.add({
        'file': path,
        'area': classify(path),
        'physical': physical,
        'code': occupied.length,
        'tokens': tokenCount,
        'parts': parsed.unit.directives
            .whereType<PartDirective>()
            .map((p) => p.uri.stringValue)
            .toList(),
      });
    }
    int wide(String kind) => signatures
        .where((s) => s['kind'] == kind && (s['parameters'] as int) >= 10)
        .length;
    groups[root] = {
      'total': {
        'files': filesData.length,
        'physical': physicalLines,
        'code': codeLines,
        'tokens': tokens,
        'filesAtLeast1000': filesData
            .where((f) => (f['physical'] as int) >= 1000)
            .length,
        'constructorsAtLeast10': wide('constructor'),
        'methodsAtLeast10': wide('method'),
        'functionsAtLeast10': wide('function'),
      },
      'files': filesData,
      'classes': classes,
      'signatures': signatures,
    };
  }
  stdout.writeln(jsonEncode(groups));
}
