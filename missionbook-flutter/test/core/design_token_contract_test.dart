import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_tokens.dart';

void main() {
  const overlay = 'android/app/src/main/kotlin/chat/liuxin/mission_book';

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
      '圆角使用设计令牌': RegExp(r'(?:Border)?Radius\.circular\(\s*\d'),
      '标准图标尺寸使用设计令牌': RegExp(
        r'(?:Icon\([^)]*\bsize|\biconSize)\s*:\s*(?:14|16|18|20|24|32|40|48|AppMetrics\.touchTargetMin)\b',
      ),
      '触控下限不能直接用作按钮可见面的固定尺寸': RegExp(
        r'fixedSize\s*:\s*(?:const\s+)?Size(?:\.square)?\(\s*(?:48|AppMetrics\.touchTargetMin)\b',
      ),
      '常用操作使用统一图标': RegExp(
        r'Icons\.(?:add|close|search|file_upload_outlined|play_arrow)\b',
      ),
      '使用语义色板而非裸 Colors.*': RegExp(r'\bColors\.(?!transparent\b)\w+'),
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
    }
    expect(violations, isEmpty);
  });
}
