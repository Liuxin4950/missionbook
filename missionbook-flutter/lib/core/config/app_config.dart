/// MissionBook 全局配置与存储键唯一来源。
///
/// 集中声明编译期环境变量、网络/同步/语音上限、安全端点校验以及跨存储层
/// （SQLite `app_settings`、安全存储、本机偏好文件、Web `localStorage`）的键命名空间，
/// 避免各模块平行硬编码导致漂移或误备份/误同步。
abstract final class AppRuntimeConfig {
  /// 云端服务根地址（未配置时整体纯本地运行）。
  static const apiBaseUrl = String.fromEnvironment('MISSIONBOOK_API_BASE_URL');

  /// 发布更新检查渠道。
  static const releaseChannel = String.fromEnvironment(
    'MISSIONBOOK_RELEASE_CHANNEL',
    defaultValue: 'stable',
  );

  /// Android 开发运行时包默认下载源。
  static const defaultDevelopmentRuntimeBaseUrl =
      'https://github.com/Liuxin4950/MissionBook/releases/download/development-runtime';

  /// Android 开发运行时包下载源（编译期可覆盖）。
  static const developmentRuntimeBaseUrl = String.fromEnvironment(
    'MISSIONBOOK_DEVELOPMENT_RUNTIME_BASE_URL',
    defaultValue: defaultDevelopmentRuntimeBaseUrl,
  );

  /// Web 端编译期版本标识。
  static const webVersion = String.fromEnvironment(
    'MISSIONBOOK_WEB_VERSION',
    defaultValue: '浏览器预览版',
  );

  /// Web 端编译期构建号。
  static const webBuildNumber = int.fromEnvironment(
    'MISSIONBOOK_WEB_BUILD_NUMBER',
  );

  /// 常规 API 请求超时。
  static const apiTimeout = Duration(seconds: 18);

  /// 快照、附件等二进制传输超时。
  static const binaryTransferTimeout = Duration(seconds: 120);

  /// 云端自动同步：本机改动后静默等待上传的时长。
  static const syncQuietDelay = Duration(seconds: 90);

  /// 云端自动同步：网络异常重试退避时长。
  static const syncRetryDelay = Duration(seconds: 30);

  /// 云端自动同步：本地摘要变更轮询间隔。
  static const syncPollInterval = Duration(seconds: 30);

  /// 本机保留的同步前快照数量上限。
  static const maxPreSyncSnapshots = 5;

  /// 云端单次 TTS 语音合成请求超时。
  static const ttsRequestTimeout = Duration(seconds: 25);

  /// 单句外部 TTS 音频响应体上限（15 MiB）。
  static const ttsMaxAudioBytes = 15 * 1024 * 1024;

  static const _loopbackHosts = {'localhost', '127.0.0.1', '::1', '[::1]'};

  static bool isLoopbackHost(String host) =>
      _loopbackHosts.contains(host.trim().toLowerCase());

  /// 校验需要传输凭据的外部服务端点：公网强制 HTTPS，本机回环允许 HTTP。
  static bool isSecureEndpointUri(
    Uri? uri, {
    bool allowLoopbackHttp = true,
    bool rejectQueryAndFragment = true,
  }) {
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    if (rejectQueryAndFragment && (uri.hasQuery || uri.hasFragment)) {
      return false;
    }
    if (uri.scheme == 'https') return true;
    return allowLoopbackHttp && uri.scheme == 'http' && isLoopbackHost(uri.host);
  }
}

/// 全项目存储键、前缀与凭据命名空间单一来源。
abstract final class AppStorageKeys {
  // ---------------------------------------------------------------------------
  // 1. SQLite `app_settings` 表键前缀
  // ---------------------------------------------------------------------------

  static const sessionFolderPrefix = 'assistant.sessionFolder.';
  static const recentBriefPrefix = 'assistant.recentBrief.';
  static const deviceStatePrefix = 'assistant_device:';
  static const goalArchivePrefix = 'goal.archive.';
  static const pendingRequests = 'pending_requests_v1';
  static const cloudLegacyMissionSyncPrefix = 'cloud.missionSync.v1.';
  static const cloudSnapshotSyncPrefix = 'cloud.snapshotSync.';

  static bool isCloudSyncLocalSetting(Object? key) =>
      key is String &&
      (key.startsWith(cloudLegacyMissionSyncPrefix) ||
          key.startsWith(cloudSnapshotSyncPrefix));

  // ---------------------------------------------------------------------------
  // 2. 安全存储（FlutterSecureStorage）键名与凭据隔离
  // ---------------------------------------------------------------------------

  static const credentialPrefix = 'assistant_credential_';
  static const assistantPrefix = 'assistant_';
  static const developmentPrefix = 'assistant_development_';

  /// 语音合成（TTS）扩展音色独立凭据前缀，严禁被聊天模型配置复用或同步。
  static const ttsCredentialPrefix = 'MISSIONBOOK_TTS_';

  static const transcriptionApiKeyRef = 'MISSIONBOOK_TRANSCRIPTION_API_KEY';
  static const tavilyApiKeyRef = 'MISSIONBOOK_TAVILY_API_KEY';
  static const ttsDeepSeekApiKeyRef = 'MISSIONBOOK_TTS_DEEPSEEK_API_KEY';
  static const ttsOpenAiApiKeyRef = 'MISSIONBOOK_TTS_OPENAI_API_KEY';
  static const ttsCustomHeadersRef = 'MISSIONBOOK_TTS_CUSTOM_HEADERS';

  static String ttsPresetApiKeyRef(String presetId) {
    final normalized = presetId.toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '_',
    );
    return '${ttsCredentialPrefix}PRESET_${normalized}_API_KEY';
  }

  /// 所有非聊天模型专用凭据引用判定（转写、搜索、TTS 音色均与模型配置同步隔离）。
  static bool isNonModelCredentialRef(String ref) =>
      ref == transcriptionApiKeyRef ||
      ref == tavilyApiKeyRef ||
      ref.startsWith(ttsCredentialPrefix);

  static bool isCredentialStorageKey(String key) =>
      key.startsWith(credentialPrefix);

  /// 本地备份允许携带的安全存储助手设置键（排除明文凭据与开发模式键）。
  static bool isBackupableAssistantSettingKey(String key) =>
      key.startsWith(assistantPrefix) &&
      !key.startsWith(developmentPrefix) &&
      !isCredentialStorageKey(key);

  // 助手设置键
  static const assistantCatalog = 'assistant_provider_catalog';
  static const assistantCatalogBackup =
      'assistant_provider_catalog_corrupt_backup';
  static const legacyModelProfile = 'assistant_model_profile';
  static const legacyCustomProfile = 'assistant_custom_profile';
  static const assistantPermissionMode = 'assistant_permission_mode';
  static const assistantSpeechSettings = 'assistant_speech_settings';
  static const assistantCallSettings = 'assistant_call_settings';
  static const assistantTtsSettings = 'assistant_tts_settings';
  static const assistantPersona = 'assistant_persona';
  static const assistantReasoningEfforts = 'assistant_reasoning_efforts';
  static const assistantRecentSummaries =
      'assistant_recent_conversation_summaries';
  static const assistantPlanningStrategy = 'assistant_planning_strategy';
  static const assistantPlanningMessageMode = 'assistant_planning_message_mode';
  static const assistantPlanningAuthorization =
      'assistant_planning_authorization';
  static const assistantExecutionPolicy = 'assistant_execution_policy';
  static const analysisAutomaticScopes = 'assistant_analysis_automatic_scopes';
  static const searchMonthlyLimit = 'assistant_search_monthly_limit';

  // 开发模式安全存储键
  static const devPermissionPreset = 'assistant_development_permission_preset';
  static const devLastSession = 'assistant_development_last_session';
  static const devBackend = 'assistant_development_backend';
  static const devModelProfile = 'assistant_development_model_profile';
  static const devReasoningEffort = 'assistant_development_reasoning_effort';
  static const devSyncModels = 'assistant_development_sync_models';
  static const devViewMode = 'assistant_development_view_mode';
  static const devModelSelection = 'assistant_development_model_selection';

  static const backupableDevelopmentSettingKeys = {
    devPermissionPreset,
    devBackend,
    devModelSelection,
  };

  // 云端账号与模型同步安全存储键
  static const cloudDeviceId = 'missionbook.cloud.device_id.v1';
  static const cloudSessionPrefix = 'missionbook.cloud.session.v1.';
  static const cloudModelConfigBaselinePrefix = 'cloud_model_config_baseline_';

  // ---------------------------------------------------------------------------
  // 3. 本机偏好文件名（Native）与 localStorage 键名（Web）
  // ---------------------------------------------------------------------------

  static const themeFile = 'page_theme.txt';
  static const motionFile = 'page_motion.txt';
  static const uiScaleFile = 'page_ui_scale.txt';
  static const localProfileFile = 'local_profile.json';
  static const remindersFile = 'reminders.json';
  static const onboardingCompletedFile = 'onboarding_v1.txt';
  static const onboardingPermissionPendingFile =
      'onboarding_permissions_v1.txt';

  static const webSyncBaselinePrefix = 'mission_book.sync_baseline.';
  static const webThemeKey = 'mission_book.page_theme';
  static const webMotionKey = 'mission_book.page_motion';
  static const webUiScaleKey = 'mission_book.page_ui_scale';
  static const webLocalProfileKey = 'mission_book.local_profile';
  static const webOnboardingCompletedKey = 'mission_book.onboarding_v1';
  static const webOnboardingPermissionPendingKey =
      'mission_book.onboarding_permissions_v1';
}
