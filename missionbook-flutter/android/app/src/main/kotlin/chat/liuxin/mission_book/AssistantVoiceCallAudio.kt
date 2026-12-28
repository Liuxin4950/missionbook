package chat.liuxin.mission_book

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

/** Audio device adapter for the shared planning workspace. All business state stays in Dart. */
internal object AssistantVoiceCallAudio {
    private val main = Handler(Looper.getMainLooper())
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var applicationContext: Context? = null
    private var audioManager: AudioManager? = null
    private var sink: EventChannel.EventSink? = null
    private var recorder: AudioRecord? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    @Volatile private var captureGeneration = 0
    @Volatile private var muted = false
    private var previousMode: Int? = null
    private var audioFocus: AudioFocusRequest? = null
    private var mediaAudioFocus: AudioFocusRequest? = null
    private var speakerOn = true
    private var speechRate = 1f
    private var selectedVoiceName: String? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var ttsGeneration = 0
    private var ttsInstanceGeneration = 0
    private var mediaPlayer: MediaPlayer? = null
    private var mediaGeneration = 0
    private data class PendingSpeech(val text: String, val id: String, val generation: Int, val result: MethodChannel.Result)
    private val pendingSpeech = mutableListOf<PendingSpeech>()
    private val pendingVoiceQueries = mutableListOf<MethodChannel.Result>()

    fun attach(context: Context, messenger: BinaryMessenger) {
        detach()
        val app = context.applicationContext
        applicationContext = app
        audioManager = app.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        events = EventChannel(messenger, "mission_book/voice_call_audio/events").also {
            it.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink?) { sink = eventSink }
                override fun onCancel(arguments: Any?) { sink = null }
            })
        }
        methods = MethodChannel(messenger, "mission_book/voice_call_audio").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "startCapture" -> {
                        val requestedGeneration = captureGeneration
                        AssistantVoiceCallService.start(app, onStarted = {
                            if (requestedGeneration != captureGeneration) {
                                result.error("cancelled", "录音已取消", null)
                            } else try {
                                startCapture(app)
                                result.success(null)
                            } catch (e: Exception) {
                                stopCapture()
                                result.error("capture_failed", e.message ?: "无法启动录音", null)
                            }
                        }, onFailure = { message ->
                            result.error("capture_failed", message, null)
                        }, onStopRequested = {
                            stopCapture()
                            stopSpeech()
                            emit(mapOf("type" to "callEnded"))
                        }, onToggleMute = {
                            val next = !muted
                            muted = next
                            AssistantVoiceCallService.updateMuted(app, next)
                            emit(mapOf("type" to "callMute", "muted" to next))
                        })
                    }
                    "stopCapture" -> { stopCapture(); result.success(null) }
                    "setMuted" -> {
                        muted = call.argument<Boolean>("muted") == true
                        AssistantVoiceCallService.updateMuted(app, muted)
                        result.success(null)
                    }
                    "setSpeaker" -> {
                        speakerOn = call.argument<Boolean>("speaker") != false
                        routeSpeaker()
                        result.success(null)
                    }
                    "setSpeechRate" -> {
                        val requested = ((call.argument<Any>("rate") as? Number)?.toDouble() ?: 1.0)
                            .coerceIn(0.5, 2.0).toFloat()
                        speechRate = requested
                        tts?.setSpeechRate(speechRate)
                        result.success(null)
                    }
                    "listVoices" -> {
                        listVoices(app, result)
                    }
                    "setVoice" -> {
                        val requested = call.argument<String>("name")?.trim().orEmpty()
                        selectedVoiceName = requested.ifEmpty { null }
                        if (ttsReady) applySelectedVoice()
                        result.success(null)
                    }
                    "speak" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val id = call.argument<String>("utteranceId").orEmpty()
                        if (text.isBlank() || id.isBlank()) result.error("invalid_argument", "文字和语音段标识不能为空", null)
                        else speak(app, text, id, result)
                    }
                    "playAudioFile" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val id = call.argument<String>("utteranceId").orEmpty()
                        val forCall = call.argument<Boolean>("forCall") == true
                        if (path.isBlank() || id.isBlank()) {
                            result.error("invalid_argument", "音频路径和语音段标识不能为空", null)
                        } else {
                            playAudioFile(path, id, forCall, result)
                        }
                    }
                    "stopSpeaking" -> {
                        if (stopSpeech()) result.success(null)
                        else result.error("tts_stop_failed", "无法停止系统语音播放", null)
                    }
                    "dispose" -> { stopCapture(); stopSpeech(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun startCapture(context: Context) {
        if (recorder != null) return
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            throw SecurityException("未获得麦克风权限")
        }
        val minimum = AudioRecord.getMinBufferSize(16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        check(minimum > 0) { "设备不支持录音格式" }
        val device = AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, 16000,
            AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(minimum, 6400))
        check(device.state == AudioRecord.STATE_INITIALIZED) { device.release(); "无法初始化录音设备" }
        recorder = device
        if (AcousticEchoCanceler.isAvailable()) echoCanceler = AcousticEchoCanceler.create(device.audioSessionId)?.apply { enabled = true }
        if (NoiseSuppressor.isAvailable()) noiseSuppressor = NoiseSuppressor.create(device.audioSessionId)?.apply { enabled = true }
        audioManager?.let { am ->
            previousMode = am.mode
            runCatching { am.mode = AudioManager.MODE_IN_COMMUNICATION }
            requestCallFocus(am)
            routeSpeaker()
        }
        device.startRecording()
        check(device.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "无法开始录音" }
        val generation = ++captureGeneration
        Thread({
            val buffer = ByteArray(3200)
            try {
                while (generation == captureGeneration) {
                    val count = device.read(buffer, 0, buffer.size)
                    if (count < 0) throw IllegalStateException("音频读取失败：$count")
                    if (count > 0 && !muted) {
                        val bytes = buffer.copyOf(count)
                        main.post { if (generation == captureGeneration) emit(mapOf("type" to "audio", "pcm" to bytes)) }
                    }
                }
            } catch (e: Exception) {
                main.post { if (generation == captureGeneration) { stopCapture(); emit(mapOf("type" to "error", "message" to (e.message ?: "录音中断"))) } }
            }
        }, "assistant-call-capture").start()
    }

    private fun stopCapture() {
        captureGeneration++
        val old = recorder
        recorder = null
        try { old?.stop() } catch (_: Exception) { }
        echoCanceler?.release(); echoCanceler = null
        noiseSuppressor?.release(); noiseSuppressor = null
        old?.release()
        restoreCallAudio()
        muted = false
        applicationContext?.let { AssistantVoiceCallService.stop(it) }
    }

    private fun requestCallFocus(am: AudioManager) {
        abandonCallFocus()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setOnAudioFocusChangeListener { /* 通话期间保持采集，麦克风丢失由录音异常上报。 */ }
            .build()
        if (runCatching { am.requestAudioFocus(request) }.getOrNull() == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            audioFocus = request
        } else {
            runCatching { am.abandonAudioFocusRequest(request) }
        }
    }

    private fun abandonCallFocus() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val request = audioFocus ?: return
        audioFocus = null
        runCatching { audioManager?.abandonAudioFocusRequest(request) }
    }

    private fun requestMediaFocus(forCall: Boolean) {
        if (recorder != null || audioFocus != null) return
        abandonMediaFocus()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val am = audioManager ?: return
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(
                        if (forCall) AudioAttributes.USAGE_VOICE_COMMUNICATION
                        else AudioAttributes.USAGE_MEDIA,
                    )
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setOnAudioFocusChangeListener { /* 短语音片段按需播放，不抢占长焦点。 */ }
            .build()
        if (runCatching { am.requestAudioFocus(request) }.getOrNull() == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            mediaAudioFocus = request
        } else {
            runCatching { am.abandonAudioFocusRequest(request) }
        }
    }

    private fun abandonMediaFocus() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val request = mediaAudioFocus ?: return
        mediaAudioFocus = null
        runCatching { audioManager?.abandonAudioFocusRequest(request) }
    }

    /** 免提扬声器或听筒；连接耳机时优先耳机。仅在通话音频会话期间调整。 */
    @Suppress("DEPRECATION")
    private fun routeSpeaker() {
        val am = audioManager ?: return
        if (previousMode == null) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = runCatching { am.availableCommunicationDevices }.getOrDefault(emptyList())
            val headset = devices.firstOrNull { it.type in HEADSETS }
            val target = if (speakerOn && headset == null) {
                devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
            } else {
                headset ?: devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
            }
            if (target != null) runCatching { am.setCommunicationDevice(target) }
        } else {
            val wired = runCatching {
                am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in HEADSETS }
            }.getOrDefault(false)
            runCatching { am.isSpeakerphoneOn = speakerOn && !wired }
        }
    }

    @Suppress("DEPRECATION")
    private fun restoreCallAudio() {
        abandonCallFocus()
        val am = audioManager ?: return
        val mode = previousMode
        previousMode = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            runCatching { am.clearCommunicationDevice() }
        } else {
            runCatching { am.isSpeakerphoneOn = false }
        }
        if (mode != null) runCatching { am.mode = mode }
    }

    private fun ensureTtsInitialized(context: Context) {
        if (ttsReady || tts != null) return
        val instance = ++ttsInstanceGeneration
        tts = TextToSpeech(context) { status ->
            main.post {
                if (instance != ttsInstanceGeneration) return@post
                if (methods == null || tts == null) {
                    failPendingSpeech("cancelled", "语音服务已关闭")
                    flushPendingVoiceQueries(emptyList())
                } else if (status != TextToSpeech.SUCCESS) {
                    tts?.shutdown(); tts = null
                    failPendingSpeech("tts_failed", "无法初始化系统语音引擎")
                    flushPendingVoiceQueries(emptyList())
                } else {
                    val language = tts?.setLanguage(Locale.CHINESE) ?: TextToSpeech.LANG_NOT_SUPPORTED
                    if (language < TextToSpeech.LANG_AVAILABLE) {
                        tts?.shutdown(); tts = null
                        failPendingSpeech("tts_failed", "系统语音引擎不支持中文朗读")
                        flushPendingVoiceQueries(emptyList())
                    } else {
                        tts?.setSpeechRate(speechRate)
                        applySelectedVoice()
                        ttsReady = true
                        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                            override fun onStart(utteranceId: String) = postTts("ttsStart", utteranceId)
                            override fun onDone(utteranceId: String) = postTts("ttsDone", utteranceId)
                            @Deprecated("Deprecated in Android")
                            override fun onError(utteranceId: String) = postTts("ttsError", utteranceId)
                        })
                        flushPendingVoiceQueries(collectInstalledVoices())
                        flushPendingSpeech()
                    }
                }
            }
        }
    }

    private fun listVoices(context: Context, result: MethodChannel.Result) {
        if (ttsReady) {
            result.success(collectInstalledVoices())
            return
        }
        pendingVoiceQueries.add(result)
        ensureTtsInitialized(context)
    }

    private fun flushPendingVoiceQueries(voices: List<Map<String, Any>>) {
        val pending = pendingVoiceQueries.toList()
        pendingVoiceQueries.clear()
        pending.forEach { it.success(voices) }
    }

    private fun collectInstalledVoices(): List<Map<String, Any>> {
        val engine = tts ?: return emptyList()
        val raw = runCatching { engine.voices }.getOrNull() ?: return emptyList()
        return raw
            .filter { voice ->
                val name = voice.name
                !name.isNullOrBlank() && !voice.features.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED)
            }
            .sortedWith(
                compareBy<android.speech.tts.Voice>(
                    { !it.locale.language.equals("zh", ignoreCase = true) },
                    { it.isNetworkConnectionRequired },
                    { it.locale.toLanguageTag() },
                    { it.name },
                ),
            )
            .map { voice ->
                mapOf(
                    "name" to voice.name,
                    "locale" to voice.locale.toLanguageTag(),
                    "networkRequired" to voice.isNetworkConnectionRequired,
                )
            }
    }

    private fun applySelectedVoice() {
        val engine = tts ?: return
        val wanted = selectedVoiceName
        if (wanted.isNullOrBlank()) {
            runCatching { engine.setLanguage(Locale.CHINESE) }
            return
        }
        val match = runCatching { engine.voices }
            .getOrNull()
            ?.firstOrNull { it.name == wanted }
        if (match != null) {
            runCatching { engine.voice = match }
        }
    }

    private fun speak(context: Context, text: String, id: String, result: MethodChannel.Result) {
        stopMediaPlayer()
        pendingSpeech.add(PendingSpeech(text, id, ttsGeneration, result))
        if (ttsReady) { flushPendingSpeech(); return }
        ensureTtsInitialized(context)
    }

    private fun playAudioFile(path: String, id: String, forCall: Boolean, result: MethodChannel.Result) {
        val file = File(path)
        if (!file.exists() || !file.isFile) {
            result.error("audio_missing", "找不到待播放音频文件", null)
            return
        }
        stopMediaPlayer()
        val generation = ++mediaGeneration
        val useCallStream = forCall || recorder != null
        requestMediaFocus(useCallStream)
        val player = MediaPlayer()
        try {
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(
                        if (useCallStream) AudioAttributes.USAGE_VOICE_COMMUNICATION
                        else AudioAttributes.USAGE_MEDIA,
                    )
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            player.setDataSource(path)
            player.setOnCompletionListener { mp ->
                main.post {
                    if (mediaPlayer === mp) mediaPlayer = null
                    runCatching { mp.release() }
                    abandonMediaFocus()
                    if (generation == mediaGeneration) postTts("ttsDone", id)
                }
            }
            player.setOnErrorListener { mp, what, extra ->
                main.post {
                    if (mediaPlayer === mp) mediaPlayer = null
                    runCatching { mp.release() }
                    abandonMediaFocus()
                    if (generation == mediaGeneration) {
                        postTts("ttsError", id, "音频播放失败（$what/$extra）")
                    }
                }
                true
            }
            player.prepare()
            mediaPlayer = player
            result.success(null)
            postTts("ttsStart", id)
            player.start()
        } catch (e: Exception) {
            if (mediaPlayer === player) mediaPlayer = null
            runCatching { player.release() }
            abandonMediaFocus()
            result.error("audio_play_failed", e.message ?: "无法播放合成音频", null)
        }
    }

    private fun stopMediaPlayer() {
        mediaGeneration++
        val old = mediaPlayer
        mediaPlayer = null
        if (old != null) {
            runCatching {
                old.setOnCompletionListener(null)
                old.setOnErrorListener(null)
                if (old.isPlaying) old.stop()
            }
            runCatching { old.release() }
        }
        abandonMediaFocus()
    }

    private fun flushPendingSpeech() {
        val pending = pendingSpeech.toList()
        pendingSpeech.clear()
        for (request in pending) {
            if (request.generation != ttsGeneration) {
                request.result.error("cancelled", "朗读已取消", null)
                continue
            }
            val params = Bundle().apply {
                putInt(TextToSpeech.Engine.KEY_PARAM_STREAM,
                    if (recorder != null) AudioManager.STREAM_VOICE_CALL else AudioManager.STREAM_MUSIC)
            }
            val accepted = runCatching {
                ttsReady && tts?.speak(request.text, TextToSpeech.QUEUE_ADD, params, request.id) == TextToSpeech.SUCCESS
            }.getOrDefault(false)
            if (accepted) request.result.success(null)
            else request.result.error("tts_failed", "系统语音引擎不可用", null)
        }
    }

    private fun failPendingSpeech(code: String, message: String) {
        val pending = pendingSpeech.toList()
        pendingSpeech.clear()
        pending.forEach { it.result.error(code, message, null) }
    }

    private fun stopSpeech(): Boolean {
        ttsGeneration++
        stopMediaPlayer()
        failPendingSpeech("cancelled", "朗读已取消")
        if (!ttsReady) return true
        return runCatching { tts?.stop() == TextToSpeech.SUCCESS }.getOrDefault(false)
    }

    private fun postTts(type: String, id: String, message: String? = null) {
        main.post {
            val payload = mutableMapOf<String, Any>("type" to type, "utteranceId" to id)
            if (!message.isNullOrBlank()) payload["message"] = message
            emit(payload)
        }
    }

    private fun emit(data: Map<String, Any>) { sink?.success(data) }

    fun detach() {
        stopCapture()
        stopSpeech()
        ttsInstanceGeneration++
        flushPendingVoiceQueries(emptyList())
        tts?.stop(); tts?.shutdown(); tts = null; ttsReady = false
        methods?.setMethodCallHandler(null); methods = null
        events?.setStreamHandler(null); events = null; sink = null
        applicationContext = null
        audioManager = null
        speakerOn = true
        speechRate = 1f
        selectedVoiceName = null
    }

    private val HEADSETS = setOf(
        AudioDeviceInfo.TYPE_WIRED_HEADSET,
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
        AudioDeviceInfo.TYPE_BLE_HEADSET,
    )
}
