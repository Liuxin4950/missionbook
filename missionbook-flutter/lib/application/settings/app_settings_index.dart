/// 全项目设置索引与搜索（借鉴 dsh-Go 单一设置索引设计，适配 MissionBook 架构）。
///
/// 统一收口应用设置页、云端同步、数据备份与 AI 助手设置页的全部入口，
/// 支持中文/英文/同义词/全角半角归一化的模糊搜索。
enum AppSettingEntryId {
  assistantGeneral,
  assistantModels,
  assistantExecution,
  assistantSkills,
  assistantSchedules,
  assistantSpeechInput,
  assistantVoiceOutput,
  assistantVoiceCall,
  assistantMemory,
  assistantWebSearch,
  assistantAutoAnalysis,
  assistantSupervision,
  assistantDevelopment,
  cloudAccount,
  cloudSync,
  dataManagement,
  dataBackup,
  appearance,
  uiScale,
  motion,
  motionCurve,
  pageStyle,
  openSubpagesInPane,
  todayWidget,
  usageWidget,
  permissions,
  about,
  onboarding,
  checkUpdate,
  releaseHistory;

  AppSettingEntry get entry => _settingsById[this]!;
}

final _settingsById = {for (final entry in appSettingsCatalog) entry.id: entry};

class AppSettingEntry {
  const AppSettingEntry({
    required this.id,
    required this.title,
    required this.group,
    required this.subtitle,
    required this.keywords,
    this.requiresAssistant = false,
    this.requiresCloud = false,
    this.requiresDataManagement = false,
    this.androidOnly = false,
    this.frequencyBonus = 0,
  });

  final AppSettingEntryId id;
  final String title;
  final String group;
  final String subtitle;
  final List<String> keywords;
  final bool requiresAssistant;
  final bool requiresCloud;
  final bool requiresDataManagement;
  final bool androidOnly;
  final int frequencyBonus;
}

class AppSettingSearchHit {
  const AppSettingSearchHit({
    required this.entry,
    required this.score,
    this.matchedKeyword,
  });

  final AppSettingEntry entry;
  final int score;
  final String? matchedKeyword;
}

/// 统一设置目录：应用设置、云端同步、数据管理与 AI 助手子页的单一索引源。
const appSettingsCatalog = <AppSettingEntry>[
  AppSettingEntry(
    id: AppSettingEntryId.cloudSync,
    title: '云端同步',
    group: '账号与数据',
    subtitle: '细分同步任务与 AI 会话、冲突处理、模型同步与快照还原',
    keywords: [
      'sync',
      'cloud',
      '同步',
      '细分同步',
      '同步范围',
      '云端任务',
      '会话同步',
      '冲突',
      '快照',
      '模型同步',
    ],
    requiresCloud: true,
    frequencyBonus: 6,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.cloudAccount,
    title: '云端账号与设备',
    group: '账号与数据',
    subtitle: '登录注册、昵称密码、设备列表与本机同步授权',
    keywords: ['account', 'login', 'device', '账号', '登录', '设备', '授权', '密码'],
    requiresCloud: true,
    frequencyBonus: 5,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.dataBackup,
    title: '数据备份',
    group: '账号与数据',
    subtitle: '本地导出或恢复业务数据、会话、资料库与离线语音模型',
    keywords: [
      'backup',
      'restore',
      'export',
      'import',
      '备份',
      '恢复',
      '导出',
      '导入',
      'zip',
    ],
    frequencyBonus: 5,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.dataManagement,
    title: '数据管理',
    group: '账号与数据',
    subtitle: '查看本机与云端存储占用，按类别精准清理数据',
    keywords: ['storage', 'cleanup', 'delete', '数据管理', '占用', '空间', '清理', '删除'],
    requiresDataManagement: true,
    frequencyBonus: 4,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantGeneral,
    title: 'AI 助手设置',
    group: '应用偏好',
    subtitle: '角色人格、权限模式、主动规划与桌面悬浮入口',
    keywords: [
      'assistant',
      'ai',
      'persona',
      '角色',
      '人格',
      '书祺',
      '书琪',
      '头像',
      '形象',
      '大肥鱼',
      'gemini',
      'chatgpt',
      'claude',
      '权限',
      '悬浮窗',
      '规划策略',
      '排期授权',
      '生成期间消息模式',
      '排队',
      '引导当前轮',
    ],
    requiresAssistant: true,
    frequencyBonus: 5,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantModels,
    title: 'AI 模型',
    group: '模型与工具',
    subtitle: '管理模型供应商、API Key、默认模型与摘要模型',
    keywords: [
      'model',
      'provider',
      'apikey',
      'deepseek',
      'openai',
      '模型',
      '服务商',
      '密钥',
      '接口',
    ],
    requiresAssistant: true,
    frequencyBonus: 6,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantVoiceOutput,
    title: '朗读与音色',
    group: '语音',
    subtitle: '设置系统语音、在线合成与自定义音色',
    keywords: [
      'tts',
      'voice',
      'readaloud',
      'speaker',
      'mimo',
      'cosyvoice',
      'qwen',
      'deepseek',
      'openai',
      '小米',
      '硅基流动',
      '阿里云',
      '百炼',
      '音色',
      '朗读',
      '语音合成',
      '播报',
      '试听',
      '配音',
      '拓展音色',
      '扩展音色',
    ],
    requiresAssistant: true,
    frequencyBonus: 6,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantVoiceCall,
    title: '语音通话',
    group: '语音',
    subtitle: '停顿判停、插话打断、口语化回答、语速与免提设置',
    keywords: [
      'call',
      'phone',
      'bargein',
      '通话',
      '语音通话',
      '插话',
      '打断',
      '语速',
      '免提',
    ],
    requiresAssistant: true,
    frequencyBonus: 4,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantSpeechInput,
    title: '语音输入',
    group: '语音',
    subtitle: '离线 SenseVoice 识别模型或在线录音转写服务',
    keywords: ['asr', 'stt', 'mic', 'sensevoice', '语音输入', '麦克风', '转写', '离线语音'],
    requiresAssistant: true,
    frequencyBonus: 4,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantExecution,
    title: '执行循环与上下文',
    group: '模型与工具',
    subtitle: '单轮步数、重复保护、自动压缩水位与持续目标续轮预算',
    keywords: ['loop', 'context', 'compact', '上下文', '压缩', '步数', '熔断', '托盘'],
    requiresAssistant: true,
    frequencyBonus: 3,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantSkills,
    title: '规划技能',
    group: '模型与工具',
    subtitle: '查看内置指南、个人技能与 AI 试用技能',
    keywords: ['skill', 'skills', '技能', '指南', '提示词'],
    requiresAssistant: true,
    frequencyBonus: 2,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantSchedules,
    title: '定时任务',
    group: '记忆与自动化',
    subtitle: '管理规划和开发模式的定时任务与投递历史',
    keywords: ['schedule', 'cron', 'timer', '定时', '定时任务', '周期'],
    requiresAssistant: true,
    frequencyBonus: 2,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantMemory,
    title: 'AI 日记本',
    group: '记忆与自动化',
    subtitle: '查看、编辑或忘记已保存的偏好与事实',
    keywords: ['memory', 'diary', '记忆', '日记本', '偏好'],
    requiresAssistant: true,
    frequencyBonus: 3,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantWebSearch,
    title: '联网搜索',
    group: '模型与工具',
    subtitle: '配置 Tavily 搜索密钥与每月本地额度上限',
    keywords: ['web', 'search', 'tavily', '联网', '搜索', '额度'],
    requiresAssistant: true,
    frequencyBonus: 2,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantAutoAnalysis,
    title: '自动总结',
    group: '记忆与自动化',
    subtitle: '设置任务、节点、目标的复盘范围和自动整理对话记忆',
    keywords: [
      'analysis',
      'summary',
      'review',
      '总结',
      '复盘',
      '分析',
      '记忆抽取',
      '自动提取',
    ],
    requiresAssistant: true,
    frequencyBonus: 2,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantSupervision,
    title: '主动监督',
    group: '权限',
    subtitle: '应用使用记录、智能监督、提醒频率、安静时段与免提醒应用',
    keywords: [
      'supervision',
      'proactive',
      'usage',
      '监督',
      '主动提醒',
      '免打扰',
      '应用使用',
      '静默时段',
      '白名单',
      '应用感知',
    ],
    requiresAssistant: true,
    frequencyBonus: 3,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.assistantDevelopment,
    title: '开发模式',
    group: '设备与扩展',
    subtitle: '管理本机 DSH 开发环境、运行方式与模型同步',
    keywords: ['dev', 'dsh', 'code', '开发模式', '开发环境', '代码'],
    requiresAssistant: true,
    frequencyBonus: 2,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.appearance,
    title: '外观',
    group: '应用偏好',
    subtitle: '跟随系统、浅色或深色主题',
    keywords: ['theme', 'dark', 'light', '外观', '深色', '浅色', '暗黑', '主题'],
    frequencyBonus: 4,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.uiScale,
    title: '界面比例',
    group: '应用偏好',
    subtitle: '调整全局文字与控件紧凑度',
    keywords: ['scale', 'font', 'size', '缩放', '字号', '字体', '比例'],
    frequencyBonus: 3,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.motion,
    title: '动效',
    group: '应用偏好',
    subtitle: '跟随系统、开启动效或减少动效',
    keywords: ['motion', 'animation', '动效', '动画', '强度', '预览'],
    frequencyBonus: 3,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.motionCurve,
    title: '动画曲线',
    group: '应用偏好',
    subtitle: '调整动效的节奏与手感',
    keywords: ['curve', 'spring', '曲线', '柔和顺滑', '弹性灵动', '轻快利落', '舒缓沉稳'],
  ),
  AppSettingEntry(
    id: AppSettingEntryId.pageStyle,
    title: '页面切换',
    group: '应用偏好',
    subtitle: '预览页面进入和返回的动效',
    keywords: ['transition', '转场', '过渡', '淡入', '滑动', '缩放', '共轴'],
  ),
  AppSettingEntry(
    id: AppSettingEntryId.openSubpagesInPane,
    title: '以分页打开子页面',
    group: '应用偏好',
    subtitle: '平板与大屏使用可调的右侧工作区',
    keywords: ['pane', '分页', '分屏', '双栏', '分栏', '侧栏', '宽屏'],
  ),
  AppSettingEntry(
    id: AppSettingEntryId.todayWidget,
    title: '今日任务小组件',
    group: '桌面小组件',
    subtitle: '配置 Android 桌面 2×1 / 2×2 / 4×2 任务小组件外观',
    keywords: ['widget', 'today', '小组件', '桌面组件', '今日任务'],
    androidOnly: true,
    frequencyBonus: 2,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.usageWidget,
    title: '使用统计小组件',
    group: '桌面小组件',
    subtitle: '配置 Android 桌面亮屏与前台应用统计小组件',
    keywords: ['widget', 'usage', '小组件', '使用统计', '屏幕时间'],
    androidOnly: true,
    frequencyBonus: 2,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.permissions,
    title: '提醒与系统权限',
    group: '提醒与权限',
    subtitle: '系统通知、准时闹钟、提前提醒时间与悬浮权限',
    keywords: ['notification', 'alarm', 'permission', '通知', '提醒', '闹钟', '权限'],
    frequencyBonus: 4,
  ),
  AppSettingEntry(
    id: AppSettingEntryId.about,
    title: '关于 MissionBook',
    group: '帮助与关于',
    subtitle: '查看版本号、隐私与开源说明',
    keywords: ['about', 'version', '关于', '版本'],
  ),
  AppSettingEntry(
    id: AppSettingEntryId.onboarding,
    title: '使用引导',
    group: '帮助与关于',
    subtitle: '重新查看入门介绍和操作示例',
    keywords: ['onboarding', '入门', '教程', '新手'],
  ),
  AppSettingEntry(
    id: AppSettingEntryId.releaseHistory,
    title: '更新日志',
    group: '帮助与关于',
    subtitle: '查看历史版本的发布内容',
    keywords: ['changelog', '历史版本', '更新记录'],
  ),
  AppSettingEntry(
    id: AppSettingEntryId.checkUpdate,
    title: '检查更新',
    group: '帮助与关于',
    subtitle: '检查客户端新版本与下载安装包',
    keywords: ['update', '升级', '下载', '新版'],
    frequencyBonus: 2,
  ),
];

/// 查询归一化：转小写、全角转半角、去除空白，便于中英文与缩写混合检索。
String normalizeSettingsQuery(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    var code = rune;
    if (code == 0x3000) continue;
    if (code >= 0xFF01 && code <= 0xFF5E) code -= 0xFEE0;
    final ch = String.fromCharCode(code);
    if (ch.trim().isEmpty) continue;
    out.write(ch.toLowerCase());
  }
  return out.toString();
}

/// 按相关度与常用度检索全局与 AI 设置项。
List<AppSettingSearchHit> searchAppSettings(
  String query, {
  required bool hasAssistant,
  required bool hasCloud,
  required bool hasDataManagement,
  required bool isAndroid,
  Set<AppSettingEntryId>? available,
  int limit = 12,
}) {
  final q = normalizeSettingsQuery(query);
  if (q.isEmpty) return const [];
  final hits = <AppSettingSearchHit>[];
  for (final entry in appSettingsCatalog) {
    if (available != null && !available.contains(entry.id)) continue;
    if (entry.requiresAssistant && !hasAssistant) continue;
    if (entry.requiresCloud && !hasCloud) continue;
    if (entry.requiresDataManagement && !hasDataManagement) continue;
    if (entry.androidOnly && !isAndroid) continue;

    final title = normalizeSettingsQuery(entry.title);
    final subtitle = normalizeSettingsQuery(entry.subtitle);
    final group = normalizeSettingsQuery(entry.group);

    var bestScore = 0;
    String? matchedKeyword;

    void consider(int score, [String? keyword]) {
      if (score > bestScore) {
        bestScore = score;
        matchedKeyword = keyword;
      }
    }

    if (title == q) {
      consider(100);
    } else if (title.startsWith(q)) {
      consider(80);
    } else if (title.contains(q)) {
      consider(60);
    }

    for (final rawKeyword in entry.keywords) {
      final keyword = normalizeSettingsQuery(rawKeyword);
      if (keyword.isEmpty) continue;
      if (keyword == q) {
        consider(55, rawKeyword);
      } else if (keyword.startsWith(q)) {
        consider(48, rawKeyword);
      } else if (keyword.contains(q)) {
        consider(42, rawKeyword);
      }
    }

    if (subtitle.contains(q)) {
      consider(30);
    } else if (group.contains(q)) {
      consider(20);
    }

    if (bestScore > 0) {
      hits.add(
        AppSettingSearchHit(
          entry: entry,
          score: bestScore + entry.frequencyBonus,
          matchedKeyword: matchedKeyword,
        ),
      );
    }
  }
  hits.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0
        ? byScore
        : a.entry.id.index.compareTo(b.entry.id.index);
  });
  return hits.take(limit).toList(growable: false);
}
