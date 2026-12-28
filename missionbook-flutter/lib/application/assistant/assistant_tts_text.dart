/// 朗读文本清洗与安全分段（借鉴 dsh-Go Markdown 清洗规则，适配 MissionBook）。
///
/// 清理代码块、块级公式、图片、链接地址、裸 URL、HTML 标签、表格分隔线与
/// Markdown 修饰符号，避免 TTS 朗读出“井号井号”“反引号”“https 冒号斜杠”。
String sanitizeSpeakableText(String raw) {
  if (raw.trim().isEmpty) return '';
  var text = raw;
  // 1. 代码块与块级数学公式直接移除，避免朗读语法噪声。
  text = text.replaceAll(_fencedCodePattern, ' ');
  text = text.replaceAll(_displayMathPattern, ' ');
  // 2. 图片移除；链接仅保留可读文本。
  text = text.replaceAll(_markdownImagePattern, ' ');
  text = text.replaceAllMapped(_markdownLinkPattern, (m) => m[1] ?? '');
  // 3. 裸 URL 与 HTML 标签。
  text = text.replaceAll(_bareUrlPattern, ' ');
  text = text.replaceAll(_htmlTagPattern, ' ');
  // 4. 表格分隔行、水平线与行首格式符。
  text = text.replaceAll(_tableSeparatorPattern, ' ');
  text = text.replaceAll(_horizontalRulePattern, ' ');
  text = text.replaceAll(_headingOrQuotePrefix, '');
  text = text.replaceAll(_listMarkerPrefix, '');
  text = text.replaceAll(_tablePipesPattern, '，');
  // 5. 行内代码、粗体/斜体/删除线符号。
  text = text.replaceAll(_inlineCodePattern, '');
  text = text.replaceAll(_emphasisPattern, '');
  // 6. 空白归一化。
  text = text.replaceAll(_multiWhitespacePattern, ' ').trim();
  return text;
}

/// 将较长文本按句末/停顿边界切成 UTF-16 代理对安全的短段，
/// 避免 Android `TextToSpeech` 超 4000 字符静默截断或单次云端 TTS 请求过大。
List<String> splitSpeechChunks(String text, {int maxUnits = 1200}) {
  final cleaned = text.trim();
  if (cleaned.isEmpty) return const [];
  final limit = maxUnits < 32 ? 32 : maxUnits;
  if (cleaned.length <= limit) return [cleaned];

  final chunks = <String>[];
  var start = 0;
  while (start < cleaned.length) {
    final remaining = cleaned.length - start;
    if (remaining <= limit) {
      final tail = cleaned.substring(start).trim();
      if (tail.isNotEmpty) chunks.add(tail);
      break;
    }
    var end = start + limit;
    // 优先在句末标点或停顿标点处断句。
    var boundary = -1;
    final minSearch = start + (limit ~/ 3);
    for (var i = end - 1; i >= minSearch; i--) {
      final ch = cleaned[i];
      if ('。！？.!?；;\n'.contains(ch)) {
        boundary = i + 1;
        break;
      }
      if (boundary < 0 && '，,、：: '.contains(ch)) {
        boundary = i + 1;
      }
    }
    if (boundary > start) {
      end = boundary;
    } else if (end < cleaned.length &&
        cleaned.codeUnitAt(end) >= 0xdc00 &&
        cleaned.codeUnitAt(end) <= 0xdfff) {
      // 避免把 UTF-16 代理对从中间劈开。
      end--;
    }
    final piece = cleaned.substring(start, end).trim();
    if (piece.isNotEmpty) chunks.add(piece);
    start = end;
  }
  return chunks;
}

final _fencedCodePattern = RegExp(r'```[\s\S]*?```');
final _displayMathPattern = RegExp(r'\$\$[\s\S]*?\$\$');
final _markdownImagePattern = RegExp(r'!\[[^\]]*\]\([^)]*\)');
final _markdownLinkPattern = RegExp(r'\[([^\]]+)\]\([^)]*\)');
final _bareUrlPattern = RegExp(r'https?://[^\s)\]>]+');
final _htmlTagPattern = RegExp(r'<[^>]+>');
final _tableSeparatorPattern = RegExp(
  r'^\s*\|?(?:\s*:?-+:?\s*\|)+\s*:?-+:?\s*\|?\s*$',
  multiLine: true,
);
final _horizontalRulePattern = RegExp(
  r'^\s*(?:[-*_]\s*){3,}$',
  multiLine: true,
);
final _headingOrQuotePrefix = RegExp(r'^\s*(?:#{1,6}|>+)\s*', multiLine: true);
final _listMarkerPrefix = RegExp(
  r'^\s*(?:[-*+]|\d+[.)])\s+',
  multiLine: true,
);
final _tablePipesPattern = RegExp(r'\s*\|\s*');
final _inlineCodePattern = RegExp(r'`+');
final _emphasisPattern = RegExp(r'[*_~]{1,3}');
final _multiWhitespacePattern = RegExp(r'\s+');
