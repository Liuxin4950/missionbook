import 'dart:collection';
import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

import 'assistant_math.dart';
import 'assistant_svg.dart';

class AssistantMarkdownAstCache {
  AssistantMarkdownAstCache({
    this.maxEntries = 8,
    this.maxWeight = 128 * 1024,
    this.maxSourceLength = 32 * 1024,
  }) : assert(maxEntries > 0),
       assert(maxWeight > 0),
       assert(maxSourceLength > 0);

  final int maxEntries;
  final int maxWeight;
  final int maxSourceLength;
  final LinkedHashMap<String, _CachedAst> _entries = LinkedHashMap();
  int _weight = 0;

  static final _mathSyntax = AssistantMathInlineSyntax();

  int get entryCount => _entries.length;
  int get estimatedWeight => _weight;

  List<md.Node> parse(String source, {bool retain = true}) {
    final cached = _entries.remove(source);
    if (cached != null) {
      _entries[source] = cached;
      return cached.nodes;
    }

    final parsed = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
      inlineSyntaxes: [_mathSyntax],
    ).parseLines(const LineSplitter().convert(source));
    final nodes = _promoteBlocks(parsed);
    if (!retain || source.length > maxSourceLength) return nodes;
    final weight = source.length + _countNodes(nodes) * 48;
    if (weight > maxWeight) {
      return nodes;
    }

    while (_entries.isNotEmpty &&
        (_entries.length >= maxEntries || _weight + weight > maxWeight)) {
      final oldestKey = _entries.keys.first;
      _weight -= _entries.remove(oldestKey)!.weight;
    }
    _entries[source] = _CachedAst(nodes, weight);
    _weight += weight;
    return nodes;
  }

  List<md.Node> _promoteBlocks(List<md.Node> nodes) => [
    for (final node in nodes)
      if (node is md.Element && node.tag == 'pre')
        _fencedNode(node) ?? _rebuildElement(node)
      else if ((node is md.Text || node is md.Element && node.tag == 'p') &&
          isAssistantSvgSource(node.textContent))
        md.Element.text('missionbook-svg', node.textContent)
      else if (node is md.Element && node.tag == 'p')
        _displayMathNode(node) ?? _rebuildElement(node)
      else if (node is md.Element)
        _rebuildElement(node)
      else
        node,
  ];

  md.Element? _fencedNode(md.Element pre) {
    for (final child in pre.children ?? const <md.Node>[]) {
      if (child is! md.Element || child.tag != 'code') {
        continue;
      }
      if (isAssistantSvgSource(child.textContent)) {
        return md.Element.text('missionbook-svg', child.textContent);
      }
      final language = switch (child.attributes['class']) {
        'language-missionbook-chart' => 'missionbook-chart',
        'language-missionbook-flow' => 'missionbook-flow',
        _ => null,
      };
      if (language == null) {
        return null;
      }
      if (child.textContent.length > 4096) {
        return null;
      }
      return md.Element.text(language, child.textContent);
    }
    return null;
  }

  md.Element? _displayMathNode(md.Element paragraph) {
    final children = paragraph.children;
    if (children == null || children.length != 1) {
      return null;
    }
    final only = children.single;
    if (only is! md.Element ||
        only.tag != 'missionbook-math-inline' ||
        only.attributes['display'] != 'block') {
      return null;
    }
    return md.Element.text('missionbook-math', only.textContent);
  }

  md.Element _rebuildElement(md.Element element) {
    final rebuilt = md.Element(
      element.tag,
      element.children == null ? null : _promoteBlocks(element.children!),
    )..attributes.addAll(element.attributes);
    rebuilt.generatedId = element.generatedId;
    rebuilt.footnoteLabel = element.footnoteLabel;
    return rebuilt;
  }

  int _countNodes(Iterable<md.Node> nodes) {
    var count = 0;
    final pending = List<md.Node>.of(nodes);
    while (pending.isNotEmpty) {
      final node = pending.removeLast();
      count++;
      if (node is md.Element) {
        pending.addAll(node.children ?? const []);
      }
    }
    return count;
  }
}

class _CachedAst {
  const _CachedAst(this.nodes, this.weight);

  final List<md.Node> nodes;
  final int weight;
}

/// 仅冻结空行结束、独占一行的普通段落。引用定义、列表、围栏等
/// 可能跨段影响语义，遇到它们后将剩余文本交回同一份完整解析器。
class StreamingMarkdownParser {
  StreamingMarkdownParser(this.cache);
  final AssistantMarkdownAstCache cache;
  String _source = '';
  int _offset = 0;
  final _prefix = <md.Node>[];

  // 排除块级语法、HTML、链接引用和缩进续行。保留普通强调文本。
  static final _unsafe = RegExp(
    r'^[\s#>+~=_\x60|-]|^\*(?:\s|$)|^\d+[.)]|[\[\]<\r\n$]',
  );

  List<md.Node> parse(String source) {
    if (!source.startsWith(_source)) {
      _prefix.clear();
      _offset = 0;
    }
    _source = source;
    final boundary = source.lastIndexOf('\n\n');
    if (boundary >= _offset) {
      var end = _offset;
      while (end <= boundary) {
        final next = source.indexOf('\n\n', end);
        if (next < 0 ||
            next == end ||
            _unsafe.hasMatch(source.substring(end, next))) {
          break;
        }
        end = next + 2;
      }
      if (end > _offset) {
        _prefix.addAll(
          cache.parse(source.substring(_offset, end), retain: false),
        );
        _offset = end;
      }
    }
    if (_offset == 0) return cache.parse(source, retain: false);
    return [
      ..._prefix,
      if (_offset < source.length)
        ...cache.parse(source.substring(_offset), retain: false),
    ];
  }
}
