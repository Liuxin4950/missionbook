import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 全项目统一的安全存储配置，避免各模块重复构造不一致的选项。
const defaultAppSecureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true),
);
