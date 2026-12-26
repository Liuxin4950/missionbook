/// 服务端的模型配置副本。payload 含凭据，只能交给安全存储处理，不能记录日志。
class ModelConfigRemoteState {
  const ModelConfigRemoteState({
    required this.enabled,
    required this.version,
    required this.payload,
  });

  final bool enabled;
  final int version;
  final Map<String, Object?>? payload;
}

/// 模型配置独立于业务快照，服务端只保留一个版本。
abstract interface class ModelConfigRemote {
  Future<ModelConfigRemoteState> getModelConfig(String accessToken);

  Future<ModelConfigRemoteState> setModelConfigEnabled(
    String accessToken,
    bool enabled,
  );

  Future<ModelConfigRemoteState> putModelConfig(
    String accessToken,
    int baseVersion,
    Map<String, Object?> payload,
  );
}
