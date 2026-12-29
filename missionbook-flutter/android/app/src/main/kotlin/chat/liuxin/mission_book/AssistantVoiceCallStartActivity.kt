package chat.liuxin.mission_book

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

/** 在可见界面获得使用中权限，并等麦克风前台服务完成启动。 */
class AssistantVoiceCallStartActivity : Activity() {
    private var starting = false
    private var resumed = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val colors = AssistantNativeTheme.palette(this)
        setContentView(TextView(this).apply {
            text = "正在连接规划助手通话…"
            gravity = Gravity.CENTER
            AssistantNativeTheme.text(this, AssistantNativeTheme.overlayText, colors.textPrimary)
            setBackgroundColor(colors.pageBackground)
        })
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 702)
        }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            startCall()
        }
    }

    override fun onPause() {
        resumed = false
        super.onPause()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, results)
        if (requestCode != 702) return
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            if (resumed) startCall()
        }
        else fail("需要麦克风权限才能开始通话")
    }

    private fun startCall() {
        if (starting) return
        starting = true
        AssistantWorkspaceHost.call("callStart", failure = { fail(it) }) { result ->
            val data = result as? Map<*, *>
            if (data?.get("status") in setOf("error", "failed", "unavailable")) {
                fail(data?.get("message") as? String ?: "无法开始通话")
            } else finish()
        }
    }

    private fun fail(message: String) {
        AssistantOverlayService.callStartFailed(message)
        finish()
    }
}
