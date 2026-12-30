import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/core/theme/colors.dart';

String _hex(Color color) =>
    color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();

void main() {
  const overlay = 'android/app/src/main/kotlin/chat/liuxin/mission_book';

  test('Android 原生悬浮层与桌面小组件色板和 AppColors 浅深色一致', () {
    final native = File('$overlay/AssistantNativeTheme.kt').readAsStringSync();
    final widget = File(
      '$overlay/TodayWidgetLayoutPlanner.kt',
    ).readAsStringSync();

    String extract(String source, String pattern, String label) {
      final match = RegExp(pattern, dotAll: true).firstMatch(source);
      expect(match, isNotNull, reason: label);
      return match![1]!.toUpperCase();
    }

    final nativeLight = {
      'pageBackground': AppColors.light.background,
      'cardSurface': AppColors.light.card,
      'surfaceMuted': AppColors.light.surfaceMuted,
      'primary': AppColors.light.primary,
      'primarySoft': AppColors.light.primarySoft,
      'accent': AppColors.light.accent,
      'onPrimary': AppColors.light.onPrimary,
      'textPrimary': AppColors.light.textPrimary,
      'textSecondary': AppColors.light.textSecondary,
      'hairline': AppColors.light.hairline,
      'error': AppColors.light.error,
      'warning': AppColors.light.warning,
    };
    for (final entry in nativeLight.entries) {
      expect(
        extract(
          native,
          'private const val ${entry.key} = 0x([0-9A-Fa-f]{8})',
          'AssistantNativeTheme.light.${entry.key}',
        ),
        _hex(entry.value),
        reason: 'AssistantNativeTheme.light.${entry.key}',
      );
    }

    final nativeDarkBlock = RegExp(
      r'private val darkPalette = Palette\((.*?)\n    \)',
      dotAll: true,
    ).firstMatch(native)![1]!;
    final nativeDark = {
      'pageBackground': AppColors.dark.background,
      'cardSurface': AppColors.dark.card,
      'surfaceMuted': AppColors.dark.surfaceMuted,
      'primary': AppColors.dark.primary,
      'primarySoft': AppColors.dark.primarySoft,
      'accent': AppColors.dark.accent,
      'onPrimary': AppColors.dark.onPrimary,
      'textPrimary': AppColors.dark.textPrimary,
      'textSecondary': AppColors.dark.textSecondary,
      'hairline': AppColors.dark.hairline,
      'error': AppColors.dark.error,
      'warning': AppColors.dark.warning,
    };
    for (final entry in nativeDark.entries) {
      expect(
        extract(
          nativeDarkBlock,
          '${entry.key} = 0x([0-9A-Fa-f]{8})',
          'AssistantNativeTheme.dark.${entry.key}',
        ),
        _hex(entry.value),
        reason: 'AssistantNativeTheme.dark.${entry.key}',
      );
    }

    for (final (name, blockRegex, palette) in [
      (
        'lightColors',
        RegExp(r'private val lightColors = WidgetColors\((.*?)\n    \)', dotAll: true),
        AppColors.light,
      ),
      (
        'darkColors',
        RegExp(r'private val darkColors = WidgetColors\((.*?)\n    \)', dotAll: true),
        AppColors.dark,
      ),
    ]) {
      final block = blockRegex.firstMatch(widget)![1]!;
      final widgetMap = {
        'surface': palette.background,
        'content': palette.card,
        'rowSurface': palette.surfaceMuted,
        'spine': palette.primary,
        'primaryText': palette.textPrimary,
        'secondaryText': palette.textSecondary,
        'accentText': palette.primary,
        'accentSurface': palette.accent,
        'onAccent': palette.onAccent,
        'warn': palette.warning,
        'hairline': palette.hairline,
      };
      for (final entry in widgetMap.entries) {
        expect(
          extract(
            block,
            '${entry.key} = 0x([0-9A-Fa-f]{8})',
            'TodayWidgetLayoutPlanner.$name.${entry.key}',
          ),
          _hex(entry.value),
          reason: 'TodayWidgetLayoutPlanner.$name.${entry.key}',
        );
      }
    }
  });

  test('Android 悬浮助手的图形、文字、反馈面与 Flutter 共用尺寸约定', () {
    final native = File('$overlay/AssistantNativeTheme.kt').readAsStringSync();
    final dimensions = {
      'minTouchDp': AppMetrics.touchTargetMin,
      'overlayIcon': AppMetrics.iconMd,
      'overlayMenuIcon': AppMetrics.iconSm,
      'overlayIconDiameter': AppMetrics.iconButtonFeedback,
      'overlayActionHeight': AppMetrics.iconButtonSurface,
      'textCaption': AppTypography.calendarLabel.fontSize!,
      'textMetadata': AppTypography.metadata.fontSize!,
      'textBody': AppTypography.sectionTitle.fontSize!,
    };
    for (final entry in dimensions.entries) {
      final match = RegExp(
        'const val ${entry.key} = (\\d+)f?\\b',
      ).firstMatch(native);
      expect(match, isNotNull, reason: entry.key);
      expect(int.parse(match![1]!), entry.value, reason: entry.key);
    }
  });

  test('悬浮助手各面板通过原生主题读取字号和深浅配色', () {
    final rawStyle = RegExp(
      r'\b(?:setTextSize\s*\(|textSize\s*=|(?:AssistantNativeTheme|Theme)\.(?:textPrimary|textSecondary|primary|cardSurface|primarySoft|error|errorSoft|warning|onPrimary)\b)',
    );
    for (final entity in Directory(overlay).listSync()) {
      final name = entity.uri.pathSegments.last;
      if (!name.startsWith('AssistantOverlay') &&
          !name.startsWith('AssistantCapture') &&
          name != 'CaptureEditorView.kt' &&
          name != 'AssistantVoiceCallStartActivity.kt' &&
          name != 'AssistantBubbleHint.kt') {
        continue;
      }
      final source = (entity as File).readAsStringSync();
      expect(rawStyle.allMatches(source), isEmpty, reason: name);
    }
  });

  test('悬浮球快捷入口和面板操作使用同一档图标及文字', () {
    for (final name in [
      'AssistantOverlayQuickMenu',
      'AssistantOverlayAction',
    ]) {
      final source = File('$overlay/$name.kt').readAsStringSync();
      expect(source, contains('.overlayIcon'), reason: name);
      expect(source, contains('.overlayText'), reason: name);
      expect(source, isNot(contains('.overlayMenuIcon')), reason: name);
      expect(source, isNot(contains('.textCaption')), reason: name);
    }
  });

  test('页面使用统一的字号、圆角、色彩、动效入口、表单控件与常用操作图标', () {
    final violations = <String>[];
    final rules = <String, RegExp>{
      '应用内提示统一走 showAppNotice': RegExp(r'\bshowSnackBar\s*\('),
      '字号使用文字角色': RegExp(r'fontSize\s*:\s*\d'),
      '文字样式必须基于主题角色，禁止裸 TextStyle(': RegExp(r'\b(?:const\s+)?TextStyle\s*\('),
      '页面通过 Theme.of(context).textTheme 读取文字角色': RegExp(
        r'AppTypography\.(?:pageTitle|dialogTitle|sectionTitle|itemTitle|readingBody|metadata|primaryAction|secondaryAction|executionTimer|brandTitleCompact)\b',
      ),
      '等宽代码文字统一使用 AppTypography.codeStyle': RegExp(
        r'''fontFamily\s*:\s*['"]monospace['"]''',
      ),
      '圆角使用设计令牌': RegExp(r'(?:Border)?Radius\.circular\(\s*\d'),
      '标准图标尺寸使用设计令牌': RegExp(
        r'(?:Icon\([^)]*\bsize|\biconSize)\s*:\s*(?:14|16|18|20|24|32|40|48|AppMetrics\.touchTargetMin)\b',
      ),
      '触控下限不能直接用作按钮可见面的固定尺寸': RegExp(
        r'fixedSize\s*:\s*(?:const\s+)?Size(?:\.square)?\(\s*(?:48|AppMetrics\.touchTargetMin)\b',
      ),
      '常用操作使用统一图标': RegExp(
        r'Icons\.(?:add|close|search|file_upload_outlined|play_arrow|check|chevron_right|refresh|delete_outline|expand_more|expand_less|arrow_back_rounded|more_horiz_rounded)\b',
      ),
      '按钮样式禁止使用过大圆角 radiusLg 或 StadiumBorder': RegExp(
        r'(?:FilledButton|OutlinedButton|TextButton)\.styleFrom\([^)]*(?:StadiumBorder|radiusLg)',
        dotAll: true,
      ),
      '禁止在页面层手写裸 ButtonStyle 覆写按钮高度或圆角': RegExp(r'\bButtonStyle\s*\('),
      '交互行高度不得低于触控下限（文字操作请用 TextButton）': RegExp(
        r'AppInteractiveSurface\([^)]*\bminHeight\s*:\s*32\b',
        dotAll: true,
      ),
      'TextButton 无需重复设置等价的 labelSmall': RegExp(
        r'TextButton\.styleFrom\(\s*textStyle\s*:\s*[^)]*\blabelSmall\s*,?\s*\)',
        dotAll: true,
      ),
      '柑橘 accent/tertiary 仅作底色强调，不得用作文字前景色': RegExp(
        r'copyWith\([^)]*\bcolor\s*:\s*(?:colors|theme\.colorScheme|context\.appColors)\.(?:tertiary|accent)\b',
        dotAll: true,
      ),
      '使用语义色板而非裸 Colors.*': RegExp(r'\bColors\.(?!transparent\b)\w+'),
      '日历选择统一使用 AppCalendar，禁止直接使用 CalendarDatePicker': RegExp(
        r'\bCalendarDatePicker\s*\(',
      ),
      '对话框统一使用 AppDialog，禁止直接使用 AlertDialog': RegExp(
        r'\bAlertDialog\s*\(',
      ),
      '对话框路由统一使用 showAppDialog，禁止直接使用 DialogRoute': RegExp(
        r'\bDialogRoute(?:<[^>]+>)?\s*\(',
      ),
      '开关统一使用 Switch': RegExp(r'\bSwitch\.adaptive\('),
    };
    const overlayAllowed = <String>{
      'lib/presentation/widgets/app_sheets.dart',
      'lib/presentation/widgets/app_menu.dart',
      'lib/presentation/widgets/app_date_picker.dart',
    };
    const dropdownAllowed = <String>{
      'lib/presentation/widgets/app_inputs.dart',
    };
    const expansionAllowed = <String>{
      'lib/presentation/widgets/app_expansion.dart',
    };

    final rawOverlay = RegExp(
      r'\b(?:showDialog|showModalBottomSheet|showDatePicker|showTimePicker)\b(?:<[^>]+>)?\s*\(',
    );
    final rawMenu = RegExp(
      r'\b(?:PopupMenuButton|(?:Checked)?PopupMenuItem)(?:<[^>]+>)?\s*\(',
    );
    final rawDropdown = RegExp(r'\bDropdownButtonFormField\b');
    final rawExpansion = RegExp(r'\bExpansionTile\(');
    final surfaceIconButton = RegExp(
      r'IconButton\.(?:filled|filledTonal|outlined)\(',
    );

    final files = <File>[
      for (final entity in Directory(
        'lib/presentation',
      ).listSync(recursive: true))
        if (entity is File && entity.path.endsWith('.dart')) entity,
      File('lib/app.dart'),
    ];

    for (final file in files) {
      final path = file.path.replaceAll('\\', '/');
      final source = file.readAsStringSync();
      for (final rule in rules.entries) {
        if (rule.value.hasMatch(source)) {
          violations.add('$path: ${rule.key}');
        }
      }
      if (!overlayAllowed.contains(path) && rawOverlay.hasMatch(source)) {
        violations.add('$path: 禁止直接调用裸弹层/选择器，请走 app_sheets / app_date_picker');
      }
      if (path != 'lib/presentation/widgets/app_menu.dart' &&
          rawMenu.hasMatch(source)) {
        violations.add('$path: 弹出菜单请使用 AppMenuButton 和 AppMenuItem');
      }
      if (!dropdownAllowed.contains(path) && rawDropdown.hasMatch(source)) {
        violations.add(
          '$path: 禁止直接使用裸 DropdownButtonFormField，请走 AppDropdownFormField',
        );
      }
      if (!expansionAllowed.contains(path) && rawExpansion.hasMatch(source)) {
        violations.add('$path: 禁止直接使用裸 ExpansionTile，请走 AppExpansionTile');
      }
      for (final match in surfaceIconButton.allMatches(source)) {
        final end = (match.end + 500).clamp(0, source.length);
        final snippet = source.substring(match.start, end);
        if (!snippet.contains('surfaceIconButtonStyle')) {
          violations.add(
            '$path: IconButton.filled/filledTonal/outlined 必须使用 AppTheme.surfaceIconButtonStyle',
          );
        }
      }
      final plainIconButton = RegExp(r'\bIconButton\s*\(');
      for (final match in plainIconButton.allMatches(source)) {
        final openParen = match.end - 1;
        var depth = 0;
        var closeParen = -1;
        for (var i = openParen; i < source.length; i++) {
          final ch = source[i];
          if (ch == '(') {
            depth++;
          } else if (ch == ')') {
            depth--;
            if (depth == 0) {
              closeParen = i;
              break;
            }
          }
        }
        if (closeParen == -1) continue;
        depth = 0;
        for (var i = openParen; i <= closeParen; i++) {
          final ch = source[i];
          if (ch == '(') {
            depth++;
          } else if (ch == ')') {
            depth--;
          } else if (depth == 1 && source.startsWith('color:', i)) {
            final prevOk =
                i == 0 ||
                !RegExp(r'[A-Za-z0-9_]').hasMatch(source[i - 1]);
            if (prevOk) {
              violations.add(
                '$path: 普通 IconButton 禁止直接传 color 参数（避免叠加双层悬停圆），请给内部 Icon 设色',
              );
              break;
            }
          }
        }
      }
    }
    expect(violations, isEmpty);
  });

  test('FilledButton / OutlinedButton / TextButton / Chip 共用对齐尺寸与圆角契约', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final filled = theme.filledButtonTheme.style!;
      final outlined = theme.outlinedButtonTheme.style!;
      final text = theme.textButtonTheme.style!;
      final expectedShape = const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppMetrics.radiusSm)),
      );
      for (final (name, style) in [
        ('filled', filled),
        ('outlined', outlined),
        ('text', text),
      ]) {
        expect(style.visualDensity, VisualDensity.standard, reason: name);
        expect(
          style.tapTargetSize,
          MaterialTapTargetSize.padded,
          reason: name,
        );
        expect(
          style.minimumSize?.resolve({})?.height,
          AppMetrics.controlSurfaceMinHeight,
          reason: name,
        );
        expect(
          style.padding?.resolve({}),
          AppMetrics.buttonPadding,
          reason: name,
        );
        expect(style.shape?.resolve({}), expectedShape, reason: name);
      }
      expect(
        theme.chipTheme.shape,
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
        ),
      );
    }
  });
}
