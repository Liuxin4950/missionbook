import 'local_speech_stub.dart'
    if (dart.library.io) 'local_speech_io.dart'
    as platform;
import 'local_speech_types.dart';

export 'local_speech_types.dart';

SpeechModelStore createSpeechModelStore() => platform.createSpeechModelStore();

LocalSpeechBackend createLocalSpeechBackend({SpeechModelStore? modelStore}) =>
    platform.createLocalSpeechBackend(modelStore: modelStore);
