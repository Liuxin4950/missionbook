/// 更新检查等非账号云端服务使用的轻量异常。
class CloudServiceException implements Exception {
  const CloudServiceException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 云端账号、设备与认证会话的纯应用层模型及统一协议解析（单一来源）。
class CloudApiException implements Exception {
  const CloudApiException(
    this.message, {
    this.statusCode,
    this.code,
    this.fieldErrors = const {},
  });

  final String message;
  final int? statusCode;
  final String? code;
  final Map<String, String> fieldErrors;

  bool get isUnauthenticated => statusCode == 401 || code == 'UNAUTHENTICATED';
  bool get isForbidden => statusCode == 403 || code == 'FORBIDDEN';
  bool get isConflict => statusCode == 409 || code == 'CONFLICT';
  bool get isNotFound => statusCode == 404 || code == 'NOT_FOUND';
  bool get isValidationFailed =>
      statusCode == 400 &&
      (code == 'VALIDATION_FAILED' || fieldErrors.isNotEmpty);

  /// 优先展示后端返回的首个字段级校验提示，其次返回业务消息。
  String get displayMessage {
    if (fieldErrors.isNotEmpty) {
      return fieldErrors.values.first;
    }
    return message;
  }

  @override
  String toString() => 'CloudApiException($statusCode/$code): $displayMessage';
}

/// 本机在云端账号体系中的稳定设备标识（首次安装生成并安全持久化）。
class CloudDeviceIdentity {
  const CloudDeviceIdentity({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
  });

  final String deviceId;
  final String deviceName;
  final String platform;

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'deviceName': deviceName,
    'platform': platform,
  };

  factory CloudDeviceIdentity.fromJson(Map<String, dynamic> json) {
    final deviceId = (json['deviceId'] as String? ?? '').trim();
    final deviceName = (json['deviceName'] as String? ?? '').trim();
    final platform = (json['platform'] as String? ?? '').trim();
    if (deviceId.isEmpty || deviceName.isEmpty || platform.isEmpty) {
      throw const FormatException('设备标识缺少必要字段');
    }
    return CloudDeviceIdentity(
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
    );
  }
}

/// 云端用户资料（不含密码哈希）。
class CloudUserProfile {
  const CloudUserProfile({
    required this.id,
    required this.email,
    required this.nickname,
    required this.role,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String email;
  final String? nickname;
  final String role;
  final String status;
  final DateTime createdAt;

  String get displayName {
    final clean = nickname?.trim();
    if (clean != null && clean.isNotEmpty) return clean;
    final atIndex = email.indexOf('@');
    return atIndex > 0 ? email.substring(0, atIndex) : email;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'email': email,
    'nickname': nickname,
    'role': role,
    'status': status,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory CloudUserProfile.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? '').trim();
    final email = (json['email'] as String? ?? '').trim();
    final role = (json['role'] as String? ?? '').trim();
    final status = (json['status'] as String? ?? '').trim();
    final createdAtRaw = json['createdAt'] as String?;
    final createdAt = createdAtRaw == null
        ? null
        : DateTime.tryParse(createdAtRaw)?.toUtc();
    if (id.isEmpty ||
        email.isEmpty ||
        role.isEmpty ||
        status.isEmpty ||
        createdAt == null) {
      throw const FormatException('用户资料响应缺少必要字段');
    }
    final nickname = json['nickname'] as String?;
    return CloudUserProfile(
      id: id,
      email: email,
      nickname: nickname == null || nickname.trim().isEmpty
          ? null
          : nickname.trim(),
      role: role,
      status: status,
      createdAt: createdAt,
    );
  }
}

/// 已登记到云端账号的客户端设备与同步授权状态。
class CloudDevice {
  const CloudDevice({
    required this.id,
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.syncEnabled,
    required this.currentDevice,
    required this.hasActiveSession,
    required this.lastActiveAt,
    required this.createdAt,
  });

  final String id;
  final String deviceId;
  final String deviceName;
  final String platform;
  final bool syncEnabled;
  final bool currentDevice;
  final bool hasActiveSession;
  final DateTime lastActiveAt;
  final DateTime createdAt;

  String get platformLabel => switch (platform) {
    'android' => 'Android',
    'ios' => 'iOS',
    'windows' => 'Windows',
    'macos' => 'macOS',
    'linux' => 'Linux',
    'web' => 'Web',
    _ => platform,
  };

  CloudDevice copyWith({
    bool? syncEnabled,
    bool? currentDevice,
    bool? hasActiveSession,
    DateTime? lastActiveAt,
  }) => CloudDevice(
    id: id,
    deviceId: deviceId,
    deviceName: deviceName,
    platform: platform,
    syncEnabled: syncEnabled ?? this.syncEnabled,
    currentDevice: currentDevice ?? this.currentDevice,
    hasActiveSession: hasActiveSession ?? this.hasActiveSession,
    lastActiveAt: lastActiveAt ?? this.lastActiveAt,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'deviceId': deviceId,
    'deviceName': deviceName,
    'platform': platform,
    'syncEnabled': syncEnabled,
    'currentDevice': currentDevice,
    'hasActiveSession': hasActiveSession,
    'lastActiveAt': lastActiveAt.toUtc().toIso8601String(),
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory CloudDevice.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? '').trim();
    final deviceId = (json['deviceId'] as String? ?? '').trim();
    final deviceName = (json['deviceName'] as String? ?? '').trim();
    final platform = (json['platform'] as String? ?? '').trim();
    final lastActiveRaw = json['lastActiveAt'] as String?;
    final createdAtRaw = json['createdAt'] as String?;
    final lastActiveAt = lastActiveRaw == null
        ? null
        : DateTime.tryParse(lastActiveRaw)?.toUtc();
    final createdAt = createdAtRaw == null
        ? null
        : DateTime.tryParse(createdAtRaw)?.toUtc();
    if (id.isEmpty ||
        deviceId.isEmpty ||
        deviceName.isEmpty ||
        platform.isEmpty ||
        lastActiveAt == null ||
        createdAt == null) {
      throw const FormatException('设备信息响应缺少必要字段');
    }
    return CloudDevice(
      id: id,
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
      syncEnabled: json['syncEnabled'] == true,
      currentDevice: json['currentDevice'] == true,
      hasActiveSession: json['hasActiveSession'] == true,
      lastActiveAt: lastActiveAt,
      createdAt: createdAt,
    );
  }
}

/// 持久化在安全存储中的双 Token 登录会话。
class CloudAuthSession {
  const CloudAuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.accessTokenExpiresAt,
    required this.refreshTokenExpiresAt,
    required this.user,
    required this.device,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime accessTokenExpiresAt;
  final DateTime refreshTokenExpiresAt;
  final CloudUserProfile user;
  final CloudDevice device;

  bool isAccessTokenExpiringSoon(
    DateTime now, {
    Duration margin = const Duration(seconds: 60),
  }) => !accessTokenExpiresAt.isAfter(now.toUtc().add(margin));

  CloudAuthSession copyWith({
    CloudUserProfile? user,
    CloudDevice? device,
  }) => CloudAuthSession(
    accessToken: accessToken,
    refreshToken: refreshToken,
    accessTokenExpiresAt: accessTokenExpiresAt,
    refreshTokenExpiresAt: refreshTokenExpiresAt,
    user: user ?? this.user,
    device: device ?? this.device,
  );

  Map<String, Object?> toJson() => {
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'accessTokenExpiresAt': accessTokenExpiresAt.toUtc().toIso8601String(),
    'refreshTokenExpiresAt': refreshTokenExpiresAt.toUtc().toIso8601String(),
    'user': user.toJson(),
    'device': device.toJson(),
  };

  factory CloudAuthSession.fromJson(Map<String, dynamic> json) {
    final accessToken = (json['accessToken'] as String? ?? '').trim();
    final refreshToken = (json['refreshToken'] as String? ?? '').trim();
    final accessExp = DateTime.tryParse(
      json['accessTokenExpiresAt'] as String? ?? '',
    )?.toUtc();
    final refreshExp = DateTime.tryParse(
      json['refreshTokenExpiresAt'] as String? ?? '',
    )?.toUtc();
    final userRaw = json['user'];
    final deviceRaw = json['device'];
    if (accessToken.isEmpty ||
        refreshToken.isEmpty ||
        accessExp == null ||
        refreshExp == null ||
        userRaw is! Map<String, dynamic> ||
        deviceRaw is! Map<String, dynamic>) {
      throw const FormatException('本地会话格式无效');
    }
    return CloudAuthSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      accessTokenExpiresAt: accessExp,
      refreshTokenExpiresAt: refreshExp,
      user: CloudUserProfile.fromJson(userRaw),
      device: CloudDevice.fromJson(deviceRaw),
    );
  }

  /// 解析后端 `/api/v1/auth/login` 与 `/api/v1/auth/refresh` 返回的 `AuthTokenResponse`。
  factory CloudAuthSession.fromAuthResponse(
    Map<String, dynamic> json, {
    required DateTime issuedAt,
  }) {
    final accessToken = (json['accessToken'] as String? ?? '').trim();
    final refreshToken = (json['refreshToken'] as String? ?? '').trim();
    final accessTtlSeconds = json['accessTokenExpiresInSeconds'];
    final refreshTtlSeconds = json['refreshTokenExpiresInSeconds'];
    final userRaw = json['user'];
    final deviceRaw = json['device'];
    if (accessToken.isEmpty ||
        refreshToken.isEmpty ||
        accessTtlSeconds is! int ||
        accessTtlSeconds <= 0 ||
        refreshTtlSeconds is! int ||
        refreshTtlSeconds <= 0 ||
        userRaw is! Map<String, dynamic> ||
        deviceRaw is! Map<String, dynamic>) {
      throw const FormatException('认证响应缺少必要字段');
    }
    final utcNow = issuedAt.toUtc();
    return CloudAuthSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      accessTokenExpiresAt: utcNow.add(Duration(seconds: accessTtlSeconds)),
      refreshTokenExpiresAt: utcNow.add(Duration(seconds: refreshTtlSeconds)),
      user: CloudUserProfile.fromJson(userRaw),
      device: CloudDevice.fromJson(deviceRaw),
    );
  }
}
