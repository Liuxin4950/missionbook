import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import 'assistant_tts_settings.dart';
import 'assistant_tts_text.dart';
import 'assistant_voice_call.dart';

/// 设备内置系统音色信息（Android TTS / Windows SAPI）。
@immutable
class AssistantSystemVoiceInfo {
  const AssistantSystemVoiceInfo({
    required this.name,
    required this.locale,
    this.networkRequired = false,
  });

  final String name;
  final String locale;
  final bool networkRequired;

  String get displayLabel =>
      locale.isEmpty ? name : '$name（$locale${networkRequired ? ' · 在线' : ''}）';
}

/// 具备外部音频播放与系统音色切换能力的平台语音输出端口。
abstract interface class AssistantExtendedCallAudio
    implements AssistantCallAudio {
  Future<void> playAudioBytes(
    Uint8List bytes, {
    required String extension,
    bool forCall = false,
  });

  Future<List<AssistantSystemVoiceInfo>> listSystemVoices();

  Future<void> setSystemVoice(String? name);
}

/// 单次云端语音合成产物。
@immutable
class SynthesizedAudio {
  const SynthesizedAudio({required this.bytes, required this.extension});

  final Uint8List bytes;
  final String extension;
}

/// 面向用户的 TTS 合成或配置错误（不含任何密钥原文）。
class AssistantTtsException implements Exception {
  const AssistantTtsException(this.message, {this.authError = false});

  final String message;
  final bool authError;

  @override
  String toString() => message;
}

/// 把原始 16-bit signed little-endian PCM 封装为标准 44 字节 RIFF/WAVE。
Uint8List encodePcm16Wav(
  Uint8List pcm, {
  int sampleRate = 24000,
  int channels = 1,
}) {
  final byteRate = sampleRate * channels * 2;
  final blockAlign = channels * 2;
  final dataLength = pcm.length;
  final total = 44 + dataLength;
  final out = Uint8List(total);
  final header = ByteData.sublistView(out, 0, 44);
  // "RIFF"
  out.setRange(0, 4, const [0x52, 0x49, 0x46, 0x46]);
  header.setUint32(4, 36 + dataLength, Endian.little);
  // "WAVEfmt "
  out.setRange(8, 16, const [0x57, 0x41, 0x56, 0x45, 0x66, 0x6D, 0x74, 0x20]);
  header.setUint32(16, 16, Endian.little); // PCM subchunk size
  header.setUint16(20, 1, Endian.little); // AudioFormat = PCM
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, blockAlign, Endian.little);
  header.setUint16(34, 16, Endian.little); // BitsPerSample
  // "data"
  out.setRange(36, 40, const [0x64, 0x61, 0x74, 0x61]);
  header.setUint32(40, dataLength, Endian.little);
  out.setRange(44, total, pcm);
  return out;
}

/// 按文件魔数与 Content-Type 识别音频格式，拒绝混入 HTTP 200 的 JSON/HTML 错误页。
String? detectAudioExtension(Uint8List bytes, {String? contentType}) {
  if (bytes.length < 4) return null;
  // 先拦截明显的文本/HTML/JSON 错误响应。
  final trimmedLead = _firstNonWhitespace(bytes);
  if (trimmedLead == 0x7B /* { */ ||
      trimmedLead == 0x5B /* [ */ ||
      trimmedLead == 0x3C /* < */ ) {
    return null;
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x41 &&
      bytes[10] == 0x56 &&
      bytes[11] == 0x45) {
    return 'wav';
  }
  if ((bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) ||
      (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0)) {
    return 'mp3';
  }
  if (bytes[0] == 0x4F &&
      bytes[1] == 0x67 &&
      bytes[2] == 0x67 &&
      bytes[3] == 0x53) {
    return 'ogg';
  }
  if (bytes[0] == 0x66 &&
      bytes[1] == 0x4C &&
      bytes[2] == 0x61 &&
      bytes[3] == 0x43) {
    return 'flac';
  }
  if (bytes.length >= 8 &&
      bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70) {
    return 'm4a';
  }
  final ct = contentType?.toLowerCase() ?? '';
  if (ct.contains('wav') || ct.contains('wave')) return 'wav';
  if (ct.contains('mpeg') || ct.contains('mp3')) return 'mp3';
  if (ct.contains('ogg') || ct.contains('opus')) return 'ogg';
  if (ct.contains('flac')) return 'flac';
  if (ct.contains('mp4') || ct.contains('aac') || ct.contains('m4a')) {
    return 'm4a';
  }
  return null;
}

int? _firstNonWhitespace(Uint8List bytes) {
  final limit = bytes.length < 32 ? bytes.length : 32;
  for (var i = 0; i < limit; i++) {
    final b = bytes[i];
    if (b != 0x20 && b != 0x09 && b != 0x0A && b != 0x0D) return b;
  }
  return null;
}

/// 按点分路径（支持数组数字下标，如 `choices.0.message.audio.data`）读取 JSON 字段。
Object? readJsonDotPath(Object? root, String path) {
  final segments = path
      .split('.')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty);
  Object? current = root;
  for (final segment in segments) {
    if (current is Map) {
      current = current[segment];
    } else if (current is List) {
      final index = int.tryParse(segment);
      if (index == null || index < 0 || index >= current.length) return null;
      current = current[index];
    } else {
      return null;
    }
  }
  return current;
}

/// 解析多行自定义请求头（`Header: Value`），自动过滤空白与非法控制字符。
Map<String, String> parseCustomTtsHeaders(String raw) {
  final headers = <String, String>{};
  for (final line in const LineSplitter().convert(raw)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final colon = trimmed.indexOf(':');
    if (colon <= 0) continue;
    final key = trimmed.substring(0, colon).trim();
    final value = trimmed.substring(colon + 1).trim();
    if (key.isEmpty || value.isEmpty) continue;
    if (RegExp(r'[\r\n\x00-\x1f]').hasMatch(key) ||
        RegExp(r'[\r\n\x00-\x1f]').hasMatch(value)) {
      continue;
    }
    headers[key] = value;
  }
  return headers;
}

/// 多引擎云端 TTS 合成客户端：支持 DeepSeek、预设（MiMo/OpenAI/硅基流动/百炼）、
/// OpenAI 兼容与自定义 HTTP 接口。
class AssistantTtsSynthesizer {
  AssistantTtsSynthesizer({
    http.Client Function()? clientFactory,
    this.timeout = AppRuntimeConfig.ttsRequestTimeout,
    this.maxAudioBytes = AppRuntimeConfig.ttsMaxAudioBytes,
  }) : _clientFactory = clientFactory ?? (() => http.Client());

  final http.Client Function() _clientFactory;
  final Duration timeout;
  final int maxAudioBytes;

  Future<SynthesizedAudio> synthesize({
    required AssistantTtsSettings settings,
    required String text,
    required double speed,
    required Future<String?> Function(String ref) resolveCredential,
    Future<String?> Function()? resolveDeepSeekModelKey,
    String? overrideCredential,
    String? overrideCustomHeaders,
    void Function(http.Client client)? onClientCreated,
  }) async {
    settings.validate();
    final clampedSpeed = speed.isFinite ? speed.clamp(0.5, 2.0) : 1.0;
    final client = _clientFactory();
    onClientCreated?.call(client);
    try {
      return switch (settings.source) {
        AssistantTtsSource.system => throw const AssistantTtsException(
          '系统语音不由云端合成器处理',
        ),
        AssistantTtsSource.deepseek => await _synthesizeDeepSeek(
          client: client,
          settings: settings,
          text: text,
          resolveCredential: resolveCredential,
          resolveDeepSeekModelKey: resolveDeepSeekModelKey,
          overrideCredential: overrideCredential,
        ),
        AssistantTtsSource.preset => await _synthesizePreset(
          client: client,
          settings: settings,
          text: text,
          speed: clampedSpeed,
          resolveCredential: resolveCredential,
          overrideCredential: overrideCredential,
        ),
        AssistantTtsSource.openai => await _synthesizeOpenAiCompatible(
          client: client,
          settings: settings,
          text: text,
          speed: clampedSpeed,
          resolveCredential: resolveCredential,
          overrideCredential: overrideCredential,
        ),
        AssistantTtsSource.custom => await _synthesizeCustom(
          client: client,
          settings: settings,
          text: text,
          resolveCredential: resolveCredential,
          overrideCustomHeaders: overrideCustomHeaders,
        ),
      };
    } on AssistantTtsException {
      rethrow;
    } on TimeoutException {
      throw const AssistantTtsException('语音合成请求超时，请检查网络或稍后重试');
    } on http.ClientException {
      throw const AssistantTtsException('无法连接语音合成服务，请检查网络或接口地址');
    } finally {
      client.close();
    }
  }

  Future<SynthesizedAudio> _synthesizeDeepSeek({
    required http.Client client,
    required AssistantTtsSettings settings,
    required String text,
    required Future<String?> Function(String ref) resolveCredential,
    Future<String?> Function()? resolveDeepSeekModelKey,
    String? overrideCredential,
  }) async {
    var apiKey = overrideCredential?.trim();
    if (apiKey == null || apiKey.isEmpty) {
      apiKey = await resolveCredential(AppStorageKeys.ttsDeepSeekApiKeyRef);
    }
    if ((apiKey == null || apiKey.isEmpty) && settings.reuseDeepSeekModelKey) {
      apiKey = await resolveDeepSeekModelKey?.call();
    }
    if (apiKey == null || apiKey.trim().isEmpty) {
      throw const AssistantTtsException(
        '尚未配置 DeepSeek 语音 API Key（可单独填写或开启复用 DeepSeek 模型 Key）',
        authError: true,
      );
    }
    final response = await _send(
      client,
      method: 'POST',
      uri: Uri.parse('https://api.deepseek.com/v1/tools/tts'),
      headers: {
        'Authorization': 'Bearer ${apiKey.trim()}',
        'Content-Type': 'application/json; charset=utf-8',
      },
      body: utf8.encode(
        jsonEncode({
          'text': text,
          'voice': settings.effectiveDeepSeekVoice,
          'format': 'pcm',
          'filter_markdown': true,
        }),
      ),
    );
    if (response.bytes.isEmpty) {
      throw const AssistantTtsException('DeepSeek 语音返回了空音频');
    }
    // DeepSeek 若返回 JSON/HTML 错误（即使 200），拒绝封装为噪声 PCM。
    final lead = _firstNonWhitespace(response.bytes);
    if (lead == 0x7B || lead == 0x3C) {
      throw const AssistantTtsException('DeepSeek 语音返回了非音频响应，请检查账号权限或额度');
    }
    final detected = detectAudioExtension(
      response.bytes,
      contentType: response.contentType,
    );
    if (detected != null) {
      return SynthesizedAudio(bytes: response.bytes, extension: detected);
    }
    final wav = encodePcm16Wav(response.bytes, sampleRate: 24000, channels: 1);
    return SynthesizedAudio(bytes: wav, extension: 'wav');
  }

  Future<SynthesizedAudio> _synthesizePreset({
    required http.Client client,
    required AssistantTtsSettings settings,
    required String text,
    required double speed,
    required Future<String?> Function(String ref) resolveCredential,
    String? overrideCredential,
  }) async {
    final preset = settings.preset;
    var apiKey = overrideCredential?.trim();
    if (apiKey == null || apiKey.isEmpty) {
      apiKey = await resolveCredential(preset.credentialRef);
    }
    if (apiKey == null || apiKey.trim().isEmpty) {
      throw AssistantTtsException(
        '尚未配置 ${preset.name} 的 API Key',
        authError: true,
      );
    }
    final key = apiKey.trim();
    switch (preset.protocol) {
      case AssistantTtsPresetProtocol.openAiSpeech:
        final body = <String, Object?>{
          'model': settings.effectivePresetModel,
          'voice': settings.effectivePresetVoice,
          'input': text,
          'response_format': 'wav',
          'speed': speed,
          if (preset.supportsInstructions &&
              settings.presetInstructions.trim().isNotEmpty)
            'instructions': settings.presetInstructions.trim(),
        };
        final response = await _send(
          client,
          method: 'POST',
          uri: Uri.parse(preset.endpoint),
          headers: {
            'Authorization': 'Bearer $key',
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: utf8.encode(jsonEncode(body)),
        );
        return _requireAudioBytes(response.bytes, response.contentType);

      case AssistantTtsPresetProtocol.mimoChatAudio:
        final style = settings.presetInstructions.trim();
        final content = style.isEmpty ? text : '<style>$style</style>$text';
        final response = await _send(
          client,
          method: 'POST',
          uri: Uri.parse(preset.endpoint),
          headers: {
            'Authorization': 'Bearer $key',
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: utf8.encode(
            jsonEncode({
              'model': settings.effectivePresetModel,
              'messages': [
                {'role': 'assistant', 'content': content},
              ],
              'audio': {
                'format': 'wav',
                'voice': settings.effectivePresetVoice,
              },
            }),
          ),
        );
        return _extractAudioFromJsonField(
          client: client,
          bodyBytes: response.bytes,
          dotPath: 'choices.0.message.audio.data',
          fallbackExtension: 'wav',
        );

      case AssistantTtsPresetProtocol.dashScopeMultimodal:
        final response = await _send(
          client,
          method: 'POST',
          uri: Uri.parse(preset.endpoint),
          headers: {
            'Authorization': 'Bearer $key',
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: utf8.encode(
            jsonEncode({
              'model': settings.effectivePresetModel,
              'input': {
                'text': text,
                'voice': settings.effectivePresetVoice,
              },
            }),
          ),
        );
        return _extractAudioFromJsonField(
          client: client,
          bodyBytes: response.bytes,
          dotPath: 'output.audio.url',
          fallbackExtension: 'wav',
        );
    }
  }

  Future<SynthesizedAudio> _synthesizeOpenAiCompatible({
    required http.Client client,
    required AssistantTtsSettings settings,
    required String text,
    required double speed,
    required Future<String?> Function(String ref) resolveCredential,
    String? overrideCredential,
  }) async {
    var apiKey = overrideCredential?.trim();
    if (apiKey == null || apiKey.isEmpty) {
      apiKey = await resolveCredential(AppStorageKeys.ttsOpenAiApiKeyRef);
    }
    if ((apiKey == null || apiKey.trim().isEmpty) &&
        !settings.openAiAllowsAnonymous) {
      throw const AssistantTtsException(
        '公网 OpenAI 兼容语音服务需要配置 API Key',
        authError: true,
      );
    }
    final uri = _resolveOpenAiSpeechUri(settings.openAiBaseUrl.trim());
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      if (apiKey != null && apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${apiKey.trim()}',
    };
    final body = <String, Object?>{
      'model': settings.openAiModel.trim(),
      'voice': settings.openAiVoice.trim(),
      'input': text,
      'response_format': 'mp3',
      'speed': speed,
      if (settings.openAiInstructions.trim().isNotEmpty)
        'instructions': settings.openAiInstructions.trim(),
    };
    final response = await _send(
      client,
      method: 'POST',
      uri: uri,
      headers: headers,
      body: utf8.encode(jsonEncode(body)),
    );
    return _requireAudioBytes(response.bytes, response.contentType);
  }

  Future<SynthesizedAudio> _synthesizeCustom({
    required http.Client client,
    required AssistantTtsSettings settings,
    required String text,
    required Future<String?> Function(String ref) resolveCredential,
    String? overrideCustomHeaders,
  }) async {
    final method = settings.customMethod.trim().toUpperCase() == 'GET'
        ? 'GET'
        : 'POST';
    final rawHeaders =
        overrideCustomHeaders ??
        await resolveCredential(AppStorageKeys.ttsCustomHeadersRef) ??
        '';
    final headers = parseCustomTtsHeaders(rawHeaders);
    final urlString = settings.customUrl.trim().replaceAll(
      '{text}',
      Uri.encodeQueryComponent(text),
    );
    final uri = Uri.tryParse(urlString);
    if (!AppRuntimeConfig.isSecureEndpointUri(
      uri,
      rejectQueryAndFragment: false,
    )) {
      throw const AssistantTtsException('自定义语音接口地址无效');
    }
    List<int>? body;
    if (method == 'POST') {
      final ct = settings.customContentType.trim().isEmpty
          ? 'application/json'
          : settings.customContentType.trim();
      headers.putIfAbsent('Content-Type', () => ct);
      final replacement = ct.toLowerCase().contains('json')
          ? _escapeJsonStringInner(text)
          : text;
      final template = settings.customBody.isEmpty
          ? '{"input": "{text}"}'
          : settings.customBody;
      body = utf8.encode(template.replaceAll('{text}', replacement));
    }
    final response = await _send(
      client,
      method: method,
      uri: uri!,
      headers: headers,
      body: body,
    );
    final field = settings.customField.trim();
    if (field.isNotEmpty) {
      return _extractAudioFromJsonField(
        client: client,
        bodyBytes: response.bytes,
        dotPath: field,
      );
    }
    return _requireAudioBytes(response.bytes, response.contentType);
  }

  Future<SynthesizedAudio> _extractAudioFromJsonField({
    required http.Client client,
    required Uint8List bodyBytes,
    required String dotPath,
    String? fallbackExtension,
  }) async {
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bodyBytes));
    } catch (_) {
      throw const AssistantTtsException('语音服务返回的不是有效 JSON');
    }
    final fieldValue = readJsonDotPath(decoded, dotPath);
    if (fieldValue is! String || fieldValue.trim().isEmpty) {
      throw AssistantTtsException('语音响应中未找到有效音频字段（$dotPath）');
    }
    final value = fieldValue.trim();
    if (value.startsWith('https://') || value.startsWith('http://')) {
      final audioUri = Uri.tryParse(value);
      if (!AppRuntimeConfig.isSecureEndpointUri(
        audioUri,
        rejectQueryAndFragment: false,
      )) {
        throw const AssistantTtsException('语音服务返回的音频下载地址不安全');
      }
      final downloaded = await _send(
        client,
        method: 'GET',
        uri: audioUri!,
        headers: const {},
      );
      return _requireAudioBytes(
        downloaded.bytes,
        downloaded.contentType,
        fallbackExtension: fallbackExtension,
      );
    }
    final base64Payload = value.startsWith('data:') && value.contains(',')
        ? value.substring(value.indexOf(',') + 1)
        : value;
    Uint8List decodedBytes;
    try {
      decodedBytes = base64Decode(base64Payload.replaceAll(RegExp(r'\s+'), ''));
    } catch (_) {
      throw const AssistantTtsException('语音响应中的 Base64 音频无法解码');
    }
    return _requireAudioBytes(
      decodedBytes,
      null,
      fallbackExtension: fallbackExtension,
    );
  }

  SynthesizedAudio _requireAudioBytes(
    Uint8List bytes,
    String? contentType, {
    String? fallbackExtension,
  }) {
    if (bytes.isEmpty) {
      throw const AssistantTtsException('语音服务返回了空音频');
    }
    final ext =
        detectAudioExtension(bytes, contentType: contentType) ??
        fallbackExtension;
    if (ext == null) {
      throw const AssistantTtsException('语音服务返回了无法识别的音频数据，请检查接口配置');
    }
    return SynthesizedAudio(bytes: bytes, extension: ext);
  }

  Future<({Uint8List bytes, String? contentType})> _send(
    http.Client client, {
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? body,
  }) async {
    return (() async {
      final request = http.Request(method, uri)..followRedirects = true;
      request.headers.addAll(headers);
      if (body != null) request.bodyBytes = body;
      final response = await client.send(request);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw AssistantTtsException(
          '语音服务认证失败（HTTP ${response.statusCode}），请检查 API Key 或权限',
          authError: true,
        );
      }
      if (response.statusCode == 429) {
        throw const AssistantTtsException('语音服务请求过于频繁或额度不足（HTTP 429）');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AssistantTtsException('语音合成服务返回错误（HTTP ${response.statusCode}）');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (builder.length + chunk.length > maxAudioBytes) {
          throw const AssistantTtsException('语音服务返回的音频体积超过上限');
        }
        builder.add(chunk);
      }
      return (
        bytes: builder.takeBytes(),
        contentType: response.headers['content-type'],
      );
    })().timeout(timeout);
  }

  static Uri _resolveOpenAiSpeechUri(String baseUrl) {
    final trimmed = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    if (trimmed.endsWith('/audio/speech')) return Uri.parse(trimmed);
    return Uri.parse('$trimmed/audio/speech');
  }

  static String _escapeJsonStringInner(String value) {
    final encoded = jsonEncode(value);
    return encoded.substring(1, encoded.length - 1);
  }
}

/// 统一朗读与通话语音输出协调器：
/// 根据 [AssistantTtsSettings] 路由到系统语音或外部云端 TTS，支持生成代次防抖、
/// 实时打断取消、外部异常自动回退系统语音以及设置页即时试听。
class ConfiguredAssistantVoiceOutput implements AssistantCallAudio {
  ConfiguredAssistantVoiceOutput({
    required this.base,
    required this.readTtsSettings,
    required this.resolveCredential,
    this.resolveDeepSeekModelKey,
    AssistantTtsSynthesizer? synthesizer,
    this.forCall = false,
  }) : _synthesizer = synthesizer ?? AssistantTtsSynthesizer();

  final AssistantCallAudio base;
  final AssistantTtsSettings Function() readTtsSettings;
  final Future<String?> Function(String ref) resolveCredential;
  final Future<String?> Function()? resolveDeepSeekModelKey;
  final AssistantTtsSynthesizer _synthesizer;
  final bool forCall;

  double _speechRate = 1.0;
  int _generation = 0;
  http.Client? _activeHttpClient;
  String? _appliedSystemVoice;
  String? _lastFallbackNotice;

  /// 最近一次因外部 TTS 异常回退到系统语音时的可读提示（供调试或 UI 轻量展示）。
  String? get lastFallbackNotice => _lastFallbackNotice;

  bool get supportsExtendedAudio => base is AssistantExtendedCallAudio;

  /// 创建共享同一底层音频与设置、仅调整 `forCall` 场景标记的轻量视图（供语音通话使用）。
  ConfiguredAssistantVoiceOutput forVoiceCall() =>
      ConfiguredAssistantVoiceOutput(
        base: base,
        readTtsSettings: readTtsSettings,
        resolveCredential: resolveCredential,
        resolveDeepSeekModelKey: resolveDeepSeekModelKey,
        synthesizer: _synthesizer,
        forCall: true,
      );

  @override
  Stream<Uint8List> get audioFrames => base.audioFrames;

  @override
  Future<void> startCapture() => base.startCapture();

  @override
  Future<void> stopCapture() => base.stopCapture();

  @override
  Future<void> setMuted(bool muted) => base.setMuted(muted);

  @override
  Future<void> setSpeaker(bool on) => base.setSpeaker(on);

  @override
  Future<void> setSpeechRate(double rate) async {
    _speechRate = rate.isFinite ? rate.clamp(0.5, 2.0) : 1.0;
    await base.setSpeechRate(_speechRate);
  }

  Future<List<AssistantSystemVoiceInfo>> listSystemVoices() async {
    final extended = base;
    if (extended is AssistantExtendedCallAudio) {
      return extended.listSystemVoices();
    }
    return const [];
  }

  @override
  Future<void> speak(String text) async {
    final speakable = sanitizeSpeakableText(text);
    if (speakable.isEmpty) return;
    final generation = _generation;
    final settings = readTtsSettings();
    final extended = base;

    if (settings.source == AssistantTtsSource.system ||
        extended is! AssistantExtendedCallAudio) {
      await _speakSystem(speakable, settings, generation);
      return;
    }

    final chunks = splitSpeechChunks(speakable, maxUnits: 480);
    for (final chunk in chunks) {
      if (generation != _generation) return;
      try {
        final audio = await _synthesizer.synthesize(
          settings: settings,
          text: chunk,
          speed: _speechRate,
          resolveCredential: resolveCredential,
          resolveDeepSeekModelKey: resolveDeepSeekModelKey,
          onClientCreated: (client) {
            if (generation == _generation) _activeHttpClient = client;
          },
        );
        _activeHttpClient = null;
        if (generation != _generation) return;
        _lastFallbackNotice = null;
        await extended.playAudioBytes(
          audio.bytes,
          extension: audio.extension,
          forCall: forCall,
        );
      } catch (error) {
        _activeHttpClient = null;
        if (generation != _generation) return;
        if (!settings.fallbackToSystem) rethrow;
        _lastFallbackNotice = error is AssistantTtsException
            ? error.message
            : '扩展音色播放失败，已回退系统语音';
        await _speakSystem(chunk, settings, generation);
      }
    }
  }

  /// 设置页试听：使用用户当前表单草稿（不静默回退，便于确认配置是否真正可用）。
  Future<void> preview({
    required AssistantTtsSettings settings,
    String text = '你好，这是 MissionBook 的当前朗读音色试听。',
    double rate = 1.0,
    String? overrideCredential,
    String? overrideCustomHeaders,
  }) async {
    settings.validate();
    await stopSpeaking();
    final generation = _generation;
    final speakable = sanitizeSpeakableText(text);
    if (speakable.isEmpty) return;
    await setSpeechRate(rate);
    if (generation != _generation) return;

    final extended = base;
    if (settings.source == AssistantTtsSource.system ||
        extended is! AssistantExtendedCallAudio) {
      if (settings.source != AssistantTtsSource.system &&
          extended is! AssistantExtendedCallAudio) {
        throw const AssistantTtsException('当前平台暂不支持外部音频朗读播放');
      }
      await _speakSystem(speakable, settings, generation);
      return;
    }

    final audio = await _synthesizer.synthesize(
      settings: settings,
      text: speakable,
      speed: _speechRate,
      resolveCredential: resolveCredential,
      resolveDeepSeekModelKey: resolveDeepSeekModelKey,
      overrideCredential: overrideCredential,
      overrideCustomHeaders: overrideCustomHeaders,
      onClientCreated: (client) {
        if (generation == _generation) _activeHttpClient = client;
      },
    );
    _activeHttpClient = null;
    if (generation != _generation) return;
    await extended.playAudioBytes(
      audio.bytes,
      extension: audio.extension,
      forCall: false,
    );
  }

  Future<void> _speakSystem(
    String text,
    AssistantTtsSettings settings,
    int generation,
  ) async {
    final extended = base;
    if (extended is AssistantExtendedCallAudio) {
      final wanted = settings.systemVoiceName.trim();
      if (_appliedSystemVoice != wanted) {
        _appliedSystemVoice = wanted;
        await extended.setSystemVoice(wanted.isEmpty ? null : wanted);
      }
    }
    final chunks = splitSpeechChunks(text, maxUnits: 3800);
    for (final chunk in chunks) {
      if (generation != _generation) return;
      await base.speak(chunk);
    }
  }

  @override
  Future<void> stopSpeaking() async {
    _generation++;
    final client = _activeHttpClient;
    _activeHttpClient = null;
    client?.close();
    await base.stopSpeaking();
  }
}
