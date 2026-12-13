package chat.liuxin.mission_book

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings

/**
 * 应用感知的系统授权中转页。
 *
 * 悬浮服务本身没有可靠的“从系统设置返回”回调。用一个透明 Activity 承接这次
 * 往返，在用户返回时重读 UsageStats 权限、恢复监督服务并刷新悬浮菜单。
 */
internal class AssistantUsageAccessActivity : Activity() {
    private var settingsOpened = false
    private var leftForSettings = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val opened = runCatching {
            if (Build.VERSION.SDK_INT >= 29) {
                startActivity(
                    Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, Uri.parse("package:$packageName")),
                )
            } else {
                startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
            }
            true
        }.getOrElse {
            runCatching {
                startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                true
            }.getOrDefault(false)
        }
        if (opened) {
            settingsOpened = true
        } else {
            finish()
        }
    }

    override fun onPause() {
        super.onPause()
        if (settingsOpened) leftForSettings = true
    }

    override fun onResume() {
        super.onResume()
        if (!settingsOpened || !leftForSettings) return
        AssistantUsageMonitorService.resumeIfAuthorized(this)
        AssistantOverlayService.refreshPermissionState()
        // 授权返回后立即刷新使用统计组件：缓存可能还是「未授权」时的旧值。
        runCatching { UsageWidgetProvider.updateAll(this) }
        runCatching {
            UsageWidgetRefreshJob.schedulePeriodic(
                this, UsageWidgetAppearanceStore.read(this).refreshMinutes,
            )
            UsageWidgetRefreshJob.request(this, 1_000)
        }
        finish()
    }
}
