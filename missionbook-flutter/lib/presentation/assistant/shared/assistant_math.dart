import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import 'assistant_display_widgets.dart';

const int assistantMathMaxLength = 4000;

InlineSpan? buildAssistantMathSpan(
  String source, {
  required TextStyle style,
  required TextScaler textScaler,
  bool display = false,
}) {
  final node = _MathParser.parse(source);
  if (node == null) {
    return null;
  }
  return _MathRenderer(
    style: style,
    textScaler: textScaler,
    display: display,
  ).render(node);
}

class AssistantMathInlineSyntax extends md.InlineSyntax {
  AssistantMathInlineSyntax()
    : super(
        r'\$\$((?:[^$]|\\\$)+?)\$\$|\$((?:[^$\\\n]|\\[\s\S])+?)\$(?![0-9])',
        startCharacter: 0x24,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final display = match[1] != null;
    final body = (display ? match[1] : match[2])!;
    if (body.startsWith(' ') || body.endsWith(' ')) {
      parser.addNode(md.Text(match[0]!));
      return true;
    }
    final element = md.Element.text('missionbook-math-inline', body);
    if (display) {
      element.attributes['display'] = 'block';
    }
    parser.addNode(element);
    return true;
  }
}

class AssistantMathInlineElementBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => false;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final style =
        parentStyle ??
        preferredStyle ??
        Theme.of(context).textTheme.bodyLarge ??
        AppTypography.readingBody;
    final scaler = MediaQuery.textScalerOf(context);
    final span = buildAssistantMathSpan(
      element.textContent,
      style: style,
      textScaler: scaler,
    );
    if (span == null) {
      return null;
    }
    return Text.rich(span, textScaler: scaler);
  }
}

class AssistantMathBlockElementBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => AssistantMathBlock(raw: element.textContent);
}

class AssistantMathBlock extends StatelessWidget {
  const AssistantMathBlock({super.key, required this.raw});

  final String raw;

  @override
  Widget build(BuildContext context) {
    final style =
        Theme.of(context).textTheme.bodyLarge ?? AppTypography.readingBody;
    final scaler = MediaQuery.textScalerOf(context);
    final span = buildAssistantMathSpan(
      raw,
      style: style,
      textScaler: scaler,
      display: true,
    );
    return AssistantBlockFrame(
      child: span == null
          ? SelectableText(raw, style: style)
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text.rich(span, textScaler: scaler),
            ),
    );
  }
}

sealed class _MathNode {
  const _MathNode();
}

class _MathRow extends _MathNode {
  const _MathRow(this.children);
  final List<_MathNode> children;
}

class _MathText extends _MathNode {
  const _MathText(this.text, {this.italic = false});
  final String text;
  final bool italic;
}

class _MathSpace extends _MathNode {
  const _MathSpace(this.em);
  final double em;
}

class _MathFrac extends _MathNode {
  const _MathFrac(this.numerator, this.denominator);
  final _MathNode numerator;
  final _MathNode denominator;
}

class _MathScript extends _MathNode {
  const _MathScript(
    this.base, {
    this.superscript,
    this.subscript,
    this.limits = false,
  });
  final _MathNode base;
  final _MathNode? superscript;
  final _MathNode? subscript;
  final bool limits;
}

class _MathRoot extends _MathNode {
  const _MathRoot(this.content, {this.index});
  final _MathNode content;
  final _MathNode? index;
}

class _MathGrid extends _MathNode {
  const _MathGrid(this.rows, {this.left, this.right});
  final List<List<_MathNode>> rows;
  final String? left;
  final String? right;
}

class _MathOperator extends _MathNode {
  const _MathOperator(this.symbol);
  final String symbol;
}

class _MathParser {
  _MathParser(this.source);

  final String source;
  int _pos = 0;
  int _depth = 0;

  static const _maxDepth = 24;
  static final _commandName = RegExp(r'[A-Za-z]+');

  static _MathNode? parse(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty || trimmed.length > assistantMathMaxLength) {
      return null;
    }
    final parser = _MathParser(trimmed);
    final node = parser._sequence(const {});
    if (node == null || parser._pos != parser.source.length) {
      return null;
    }
    return node;
  }

  bool _atStop(Set<String> stops) {
    if (_pos >= source.length) {
      return false;
    }
    final ch = source[_pos];
    if (ch == '}' && stops.contains('}')) {
      return true;
    }
    if (ch == '&' && stops.contains('&')) {
      return true;
    }
    if (ch != '\\') {
      return false;
    }
    if (source.startsWith(r'\\', _pos)) {
      return stops.contains(r'\\');
    }
    return stops.contains(r'\end') && _peekCommandName() == 'end';
  }

  String? _peekCommandName() {
    if (_pos + 1 >= source.length) {
      return null;
    }
    final match = _commandName.matchAsPrefix(source, _pos + 1);
    return match?.group(0);
  }

  String _readCommandName() {
    final match = _commandName.matchAsPrefix(source, _pos);
    if (match == null) {
      return '';
    }
    _pos += match.group(0)!.length;
    return match.group(0)!;
  }

  _MathNode? _sequence(Set<String> stops) {
    final children = <_MathNode>[];
    while (_pos < source.length) {
      if (_atStop(stops)) {
        break;
      }
      final ch = source[_pos];
      if (ch == '}' || ch == '&') return null; // 位置不匹配的分隔符
      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        _pos++;
        continue;
      }
      final node = _atom();
      if (node == null) {
        return null;
      }
      children.add(node);
    }
    return _MathRow(children);
  }

  _MathNode? _atom() {
    final ch = source[_pos];
    if (ch == '{') {
      return _withScripts(_group());
    }
    if (ch == '\\') {
      return _withScripts(_command());
    }
    _pos++;
    return _withScripts(_charNode(ch));
  }

  _MathNode _charNode(String ch) {
    final code = ch.codeUnitAt(0);
    final isLetter =
        (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);
    if (isLetter) {
      return _MathText(ch, italic: true);
    }
    return _MathText(switch (ch) {
      '-' => '−',
      "'" => '′',
      _ => ch,
    });
  }

  _MathNode? _withScripts(_MathNode? base) {
    if (base == null) {
      return null;
    }
    _MathNode? superscript;
    _MathNode? subscript;
    while (_pos < source.length &&
        (source[_pos] == '^' || source[_pos] == '_')) {
      final isSuperscript = source[_pos] == '^';
      _pos++;
      final argument = _argument();
      if (argument == null) {
        return null;
      }
      if (isSuperscript) {
        superscript = argument;
      } else {
        subscript = argument;
      }
    }
    if (superscript == null && subscript == null) {
      return base;
    }
    return _MathScript(
      base,
      superscript: superscript,
      subscript: subscript,
      limits: base is _MathOperator,
    );
  }

  _MathNode? _argument() {
    if (_pos >= source.length) {
      return null;
    }
    final ch = source[_pos];
    if (ch == '{') {
      return _group();
    }
    if (ch == '\\') {
      return _command();
    }
    _pos++;
    return _charNode(ch);
  }

  _MathNode? _group() {
    if (++_depth > _maxDepth) {
      return null;
    }
    _pos++; // 消费 {
    final node = _sequence(const {'}'});
    _depth--;
    if (node == null || _pos >= source.length || source[_pos] != '}') {
      return null;
    }
    _pos++;
    return node;
  }

  _MathNode? _rawGroup() {
    if (_pos >= source.length || source[_pos] != '{') {
      return null;
    }
    _pos++;
    final buffer = StringBuffer();
    var depth = 1;
    while (_pos < source.length) {
      final ch = source[_pos];
      if (ch == '{') {
        depth++;
      }
      if (ch == '}') {
        depth--;
        if (depth == 0) {
          _pos++;
          return _MathText(buffer.toString());
        }
      }
      buffer.write(ch);
      _pos++;
    }
    return null;
  }

  _MathNode? _command() {
    _pos++; // 消费反斜杠
    if (_pos >= source.length) {
      return null;
    }
    final ch = source[_pos];
    if (!_commandName.hasMatch(ch)) {
      _pos++;
      return switch (ch) {
        ',' => const _MathSpace(0.17),
        ':' || '>' => const _MathSpace(0.22),
        ';' => const _MathSpace(0.28),
        '!' => const _MathSpace(0),
        ' ' => const _MathSpace(0.33),
        '\\' => const _MathSpace(0),
        '{' || '}' || '%' || r'$' || '&' || '#' || '_' => _MathText(ch),
        '|' => const _MathText('‖'),
        _ => _MathText('\\$ch'),
      };
    }
    final name = _readCommandName();
    return _namedCommand(name);
  }

  _MathNode? _namedCommand(String name) {
    switch (name) {
      case 'frac' || 'dfrac' || 'tfrac':
        final numerator = _argument();
        final denominator = _argument();
        if (numerator == null || denominator == null) {
          return null;
        }
        return _MathFrac(numerator, denominator);
      case 'sqrt':
        _MathNode? index;
        if (_pos < source.length && source[_pos] == '[') {
          final close = source.indexOf(']', _pos);
          if (close < 0) {
            return null;
          }
          final raw = source.substring(_pos + 1, close);
          _pos = close + 1;
          index = _MathParser.parse(raw);
          if (index == null) {
            return null;
          }
        }
        final content = _argument();
        if (content == null) {
          return null;
        }
        return _MathRoot(content, index: index);
      case 'text' || 'textrm' || 'mbox':
        return _rawGroup();
      case 'mathrm' || 'operatorname':
        return _styledGroup(bold: false, italic: false);
      case 'mathbf' || 'textbf':
        return _styledGroup(bold: true);
      case 'mathit' || 'textit':
        return _styledGroup(italic: true);
      case 'overline':
        return _decoratedGroup(TextDecoration.overline);
      case 'underline':
        return _decoratedGroup(TextDecoration.underline);
      case 'left' || 'right':
        final delimiter = _delimiter();
        if (delimiter == null) {
          return null;
        }
        return _MathText(delimiter);
      case 'begin':
        return _environment();
      case 'end':
        return null;
      case 'quad':
        return const _MathSpace(1);
      case 'qquad':
        return const _MathSpace(2);
      case 'limits' || 'nolimits' || 'displaystyle' || 'textstyle':
        return const _MathSpace(0);
    }
    if (_symbols.containsKey(name)) {
      return _MathText(_symbols[name]!);
    }
    if (_functions.contains(name)) {
      return _MathText(name);
    }
    if (_operators.containsKey(name)) {
      return _MathOperator(_operators[name]!);
    }
    return _MathText('\\$name');
  }

  _MathNode? _styledGroup({bool? bold, bool? italic}) {
    final node = _argument();
    if (node == null) {
      return null;
    }
    return _MathStyled(node, bold: bold, italic: italic);
  }

  _MathNode? _decoratedGroup(TextDecoration decoration) {
    final node = _argument();
    if (node == null) {
      return null;
    }
    return _MathStyled(node, decoration: decoration);
  }

  String? _delimiter() {
    if (_pos >= source.length) {
      return null;
    }
    final ch = source[_pos];
    if (ch == '.') {
      _pos++;
      return '';
    }
    if (ch == '\\') {
      _pos++;
      final name = _readCommandName();
      if (name.isEmpty) {
        if (_pos >= source.length) {
          return null;
        }
        final symbol = source[_pos];
        _pos++;
        return symbol == '|' ? '‖' : symbol;
      }
      return _delimiterSymbols[name] ?? '\\$name';
    }
    _pos++;
    return ch;
  }

  _MathNode? _environment() {
    final name = _groupName();
    if (name == null) {
      return null;
    }
    if (name == 'array') if (_rawGroup() == null) return null; // 丢弃列格式
    final delimiters = _environmentDelimiters[name];
    if (delimiters == null) {
      return _MathText('\\begin{$name}');
    }
    final rows = <List<_MathNode>>[];
    var cells = <_MathNode>[];
    while (true) {
      final node = _sequence(const {'&', r'\\', r'\end'});
      if (node == null) {
        return null;
      }
      cells.add(node);
      if (_pos >= source.length) {
        return null;
      }
      if (source[_pos] == '&') {
        _pos++;
        continue;
      }
      if (source.startsWith(r'\\', _pos)) {
        _pos += 2;
        rows.add(cells);
        cells = <_MathNode>[];
        continue;
      }
      if (_peekCommandName() != 'end') {
        return null;
      }
      _pos += 4;
      if (_groupName() != name) {
        return null;
      }
      rows.add(cells);
      break;
    }
    final cleaned = rows
        .where(
          (row) =>
              row.any((cell) => cell is! _MathRow || cell.children.isNotEmpty),
        )
        .toList();
    if (cleaned.isEmpty) {
      return null;
    }
    return _MathGrid(cleaned, left: delimiters.$1, right: delimiters.$2);
  }

  String? _groupName() {
    if (_pos >= source.length || source[_pos] != '{') {
      return null;
    }
    final close = source.indexOf('}', _pos);
    if (close < 0) {
      return null;
    }
    final name = source.substring(_pos + 1, close).trim();
    _pos = close + 1;
    return name.isEmpty ? null : name;
  }
}

class _MathStyled extends _MathNode {
  const _MathStyled(this.child, {this.bold, this.italic, this.decoration});
  final _MathNode child;
  final bool? bold;
  final bool? italic;
  final TextDecoration? decoration;
}

const _symbols = <String, String>{
  'alpha': 'α',
  'beta': 'β',
  'gamma': 'γ',
  'delta': 'δ',
  'epsilon': 'ϵ',
  'varepsilon': 'ε',
  'zeta': 'ζ',
  'eta': 'η',
  'theta': 'θ',
  'vartheta': 'ϑ',
  'iota': 'ι',
  'kappa': 'κ',
  'lambda': 'λ',
  'mu': 'μ',
  'nu': 'ν',
  'xi': 'ξ',
  'pi': 'π',
  'rho': 'ρ',
  'varrho': 'ϱ',
  'sigma': 'σ',
  'varsigma': 'ς',
  'tau': 'τ',
  'upsilon': 'υ',
  'phi': 'φ',
  'varphi': 'ϕ',
  'chi': 'χ',
  'psi': 'ψ',
  'omega': 'ω',
  'Gamma': 'Γ',
  'Delta': 'Δ',
  'Theta': 'Θ',
  'Lambda': 'Λ',
  'Xi': 'Ξ',
  'Pi': 'Π',
  'Sigma': 'Σ',
  'Upsilon': 'Υ',
  'Phi': 'Φ',
  'Psi': 'Ψ',
  'Omega': 'Ω',
  'times': '×',
  'div': '÷',
  'pm': '±',
  'mp': '∓',
  'cdot': '·',
  'ast': '∗',
  'star': '⋆',
  'circ': '∘',
  'bullet': '•',
  'oplus': '⊕',
  'ominus': '⊖',
  'otimes': '⊗',
  'cap': '∩',
  'cup': '∪',
  'setminus': '∖',
  'wedge': '∧',
  'vee': '∨',
  'neg': '¬',
  'forall': '∀',
  'exists': '∃',
  'nexists': '∄',
  'in': '∈',
  'notin': '∉',
  'ni': '∋',
  'subset': '⊂',
  'supset': '⊃',
  'subseteq': '⊆',
  'supseteq': '⊇',
  'emptyset': '∅',
  'varnothing': '∅',
  'partial': '∂',
  'nabla': '∇',
  'infty': '∞',
  'prime': '′',
  'angle': '∠',
  'triangle': '△',
  'perp': '⊥',
  'parallel': '∥',
  'therefore': '∴',
  'because': '∵',
  'ldots': '…',
  'cdots': '⋯',
  'dots': '…',
  'vdots': '⋮',
  'ddots': '⋱',
  'hbar': 'ℏ',
  'ell': 'ℓ',
  'Re': 'ℜ',
  'Im': 'ℑ',
  'aleph': 'ℵ',
  'wp': '℘',
  'leq': '≤',
  'le': '≤',
  'geq': '≥',
  'ge': '≥',
  'neq': '≠',
  'ne': '≠',
  'equiv': '≡',
  'approx': '≈',
  'sim': '∼',
  'simeq': '≃',
  'cong': '≅',
  'propto': '∝',
  'll': '≪',
  'gg': '≫',
  'prec': '≺',
  'succ': '≻',
  'preceq': '⪯',
  'succeq': '⪰',
  'asymp': '≍',
  'doteq': '≐',
  'models': '⊨',
  'vdash': '⊢',
  'to': '→',
  'rightarrow': '→',
  'leftarrow': '←',
  'leftrightarrow': '↔',
  'Rightarrow': '⇒',
  'Leftarrow': '⇐',
  'Leftrightarrow': '⇔',
  'implies': '⟹',
  'impliedby': '⟸',
  'iff': '⟺',
  'mapsto': '↦',
  'uparrow': '↑',
  'downarrow': '↓',
  'updownarrow': '↕',
  'Uparrow': '⇑',
  'Downarrow': '⇓',
  'nearrow': '↗',
  'searrow': '↘',
  'swarrow': '↙',
  'nwarrow': '↖',
  'longrightarrow': '⟶',
  'longleftarrow': '⟵',
  'lbrace': '{',
  'rbrace': '}',
  'langle': '⟨',
  'rangle': '⟩',
  'lfloor': '⌊',
  'rfloor': '⌋',
  'lceil': '⌈',
  'rceil': '⌉',
  'vert': '|',
  'Vert': '‖',
  'backslash': '∖',
  'degree': '°',
};

const _delimiterSymbols = <String, String>{
  'lbrace': '{',
  'rbrace': '}',
  'langle': '⟨',
  'rangle': '⟩',
  'lfloor': '⌊',
  'rfloor': '⌋',
  'lceil': '⌈',
  'rceil': '⌉',
  'vert': '|',
  'Vert': '‖',
  'backslash': '∖',
};

const _functions = <String>{
  'sin',
  'cos',
  'tan',
  'cot',
  'sec',
  'csc',
  'arcsin',
  'arccos',
  'arctan',
  'sinh',
  'cosh',
  'tanh',
  'log',
  'ln',
  'lg',
  'exp',
  'gcd',
  'deg',
  'dim',
  'ker',
  'hom',
  'arg',
  'Pr',
};

const _operators = <String, String>{
  'sum': '∑',
  'prod': '∏',
  'coprod': '∐',
  'int': '∫',
  'iint': '∬',
  'iiint': '∭',
  'oint': '∮',
  'bigcup': '⋃',
  'bigcap': '⋂',
  'bigoplus': '⨁',
  'bigotimes': '⨂',
  'lim': 'lim',
  'max': 'max',
  'min': 'min',
  'sup': 'sup',
  'inf': 'inf',
  'det': 'det',
};

const _environmentDelimiters = <String, (String?, String?)>{
  'matrix': (null, null),
  'pmatrix': ('(', ')'),
  'bmatrix': ('[', ']'),
  'Bmatrix': ('{', '}'),
  'vmatrix': ('|', '|'),
  'Vmatrix': ('‖', '‖'),
  'cases': ('{', null),
  'aligned': (null, null),
  'align': (null, null),
  'gather': (null, null),
};

class _MathRenderer {
  const _MathRenderer({
    required this.style,
    required this.textScaler,
    required this.display,
  });

  final TextStyle style;
  final TextScaler textScaler;
  final bool display;

  InlineSpan render(_MathNode node, [TextStyle? base]) {
    final current = base ?? style;
    return switch (node) {
      _MathRow(:final children) => TextSpan(
        style: current,
        children: [for (final child in children) render(child, current)],
      ),
      _MathText(:final text, :final italic) => TextSpan(
        text: text,
        style: current.copyWith(
          fontStyle: italic
              ? FontStyle.italic
              : (current.fontStyle ?? FontStyle.normal),
        ),
      ),
      _MathStyled(
        :final child,
        :final bold,
        :final italic,
        :final decoration,
      ) =>
        render(
          child,
          current.copyWith(
            fontWeight: bold == true ? FontWeight.w700 : current.fontWeight,
            fontStyle: italic == true ? FontStyle.italic : current.fontStyle,
            decoration: decoration ?? current.decoration,
          ),
        ),
      _MathOperator(:final symbol) => TextSpan(text: symbol, style: current),
      _MathSpace(:final em) =>
        em <= 0
            ? const TextSpan(text: '')
            : WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: SizedBox(width: em * (current.fontSize ?? 14)),
              ),
      _MathFrac(:final numerator, :final denominator) => WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _text(numerator, current, 0.86),
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(vertical: 2),
                color: current.color,
              ),
              _text(denominator, current, 0.86),
            ],
          ),
        ),
      ),
      _MathRoot(:final content, :final index) => WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Builder(
          builder: (context) {
            final inkColor =
                current.color ??
                DefaultTextStyle.of(context).style.color ??
                context.appColors.textPrimary;
            return IntrinsicHeight(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (index != null)
                    Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [_text(index, current, 0.6)],
                    ),
                  CustomPaint(
                    painter: _RadicalPainter(color: inkColor),
                    child: const SizedBox(width: 10),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: inkColor)),
                    ),
                    padding: const EdgeInsets.only(left: 2, top: 2),
                    child: _text(content, current, 1),
                  ),
                ],
              ),
            );
          },
        ),
      ),
      _MathScript(
        :final base,
        :final superscript,
        :final subscript,
        :final limits,
      ) =>
        _script(base, superscript, subscript, limits, current),
      _MathGrid(:final rows, :final left, :final right) => WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (left != null) _delimiter(left, current),
            Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                for (final row in rows)
                  TableRow(
                    children: [
                      for (final cell in row)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: _text(cell, current, 1),
                        ),
                    ],
                  ),
              ],
            ),
            if (right != null) _delimiter(right, current),
          ],
        ),
      ),
    };
  }

  Widget _text(_MathNode node, TextStyle base, double factor) => Text.rich(
    render(node, base.apply(fontSizeFactor: factor)),
    textScaler: textScaler,
  );

  Widget _delimiter(String symbol, TextStyle base) => Text(
    symbol,
    textScaler: textScaler,
    style: base.apply(fontSizeFactor: 1.5),
  );

  InlineSpan _script(
    _MathNode base,
    _MathNode? superscript,
    _MathNode? subscript,
    bool limits,
    TextStyle current,
  ) {
    if (limits && display && (superscript != null || subscript != null)) {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (superscript != null) _text(superscript, current, 0.72),
            _text(base, current, 1.15),
            if (subscript != null) _text(subscript, current, 0.72),
          ],
        ),
      );
    }
    final scripts = <InlineSpan>[];
    if (superscript != null && subscript != null) {
      scripts.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _text(superscript, current, 0.72),
              _text(subscript, current, 0.72),
            ],
          ),
        ),
      );
    } else if (superscript != null) {
      scripts.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.aboveBaseline,
          baseline: TextBaseline.alphabetic,
          child: Padding(
            padding: EdgeInsets.only(bottom: (current.fontSize ?? 14) * 0.22),
            child: _text(superscript, current, 0.72),
          ),
        ),
      );
    } else if (subscript != null) {
      scripts.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.belowBaseline,
          baseline: TextBaseline.alphabetic,
          child: _text(subscript, current, 0.72),
        ),
      );
    }
    return TextSpan(
      style: current,
      children: [render(base, current), ...scripts],
    );
  }
}

class _RadicalPainter extends CustomPainter {
  const _RadicalPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final height = size.height;
    final path = Path()
      ..moveTo(0, height * 0.55)
      ..lineTo(size.width * 0.3, height * 0.5)
      ..lineTo(size.width * 0.62, height - 1)
      ..lineTo(size.width, 1);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _RadicalPainter oldDelegate) =>
      oldDelegate.color != color;
}
