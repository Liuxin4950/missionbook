package chat.liuxin.mission_book

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper

internal object AssistantRequestNotifications {
    private const val CHANNEL = "assistant_requests"
    internal const val REQUEST = "assistant_request"
    internal const val VERSION = "assistant_request_version"
    internal const val NUMBER = "assistant_notification_number"
    internal const val ACTION = "assistant_request_action"
    internal const val REPLY = "assistant_request_reply"

    fun clearLegacy(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.cancel(7417)
        if (Build.VERSION.SDK_INT < 26) return
        manager.activeNotifications.filter {
            it.notification.channelId in setOf("pending_request_assistant", "proactive_assistant")
        }.forEach { manager.cancel(it.tag, it.id) }
    }

    fun show(context: Context, map: Map<*, *>): Boolean {
        val id = map["id"] as? String ?: return false
        val number = map["notificationId"] as? Int ?: return false
        val version = map["version"] as? String ?: return false
        val openPayload = map["openPayload"] as? String ?: return false
        val title = map["title"] as? String ?: return false
        val body = map["body"] as? String ?: return false
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "助手提问与待处理", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "在其他应用使用时提醒用户回答问题或处理助手请求"
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                },
            )
            if (manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        }
        val open = MainActivity.assistantHostIntent(context)
            .putExtra(REQUEST, openPayload)
            .setData(Uri.Builder().scheme("missionbook").authority("assistant-request")
                .appendPath(id).appendPath(version).build())
        val assistantName = (map["assistantName"] as? String)?.trim().orEmpty().ifEmpty { "书祺" }
        val public = builder(context).setContentTitle(assistantName).setContentText("有待处理请求").build()
        val notification = builder(context)
            .addExtras(android.os.Bundle().apply { putString(VERSION, version) })
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(PendingIntent.getActivity(context, number, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))

        val actions = map["actions"] as? List<*> ?: emptyList<Any>()
        for (raw in actions.take(3)) {
            val action = raw as? Map<*, *> ?: continue
            val payload = action["payload"] as? String ?: continue
            val label = action["label"] as? String ?: continue
            val reply = action["text"] == true
            val intent = Intent(context, AssistantRequestActionReceiver::class.java)
                .setData(Uri.Builder().scheme("missionbook").authority("assistant-action").appendPath(payload).build())
                .putExtra(VERSION, version).putExtra(REQUEST, id).putExtra(NUMBER, number).putExtra(ACTION, payload)
            val flags = if (reply) {
                if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            } else PendingIntent.FLAG_IMMUTABLE
            val button = Notification.Action.Builder(
                null, label, PendingIntent.getBroadcast(context, number, intent, flags or PendingIntent.FLAG_UPDATE_CURRENT),
            )
            if (reply) button.addRemoteInput(RemoteInput.Builder(REPLY).setLabel(label).build())
            notification.addAction(button.build())
        }
        manager.notify(id, number, notification.build())
        return true
    }

    fun cancel(context: Context, map: Map<*, *>) {
        val id = map["id"] as? String ?: return
        val number = map["notificationId"] as? Int ?: return
        context.getSystemService(NotificationManager::class.java).cancel(id, number)
    }

    @Suppress("DEPRECATION")
    private fun builder(context: Context): Notification.Builder =
        (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL)
        else Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH))
            .setSmallIcon(R.drawable.ic_stat_mission)
}

class AssistantRequestActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val payload = intent.getStringExtra(AssistantRequestNotifications.ACTION) ?: return
        val id = intent.getStringExtra(AssistantRequestNotifications.REQUEST) ?: return
        val version = intent.getStringExtra(AssistantRequestNotifications.VERSION) ?: return
        val number = intent.getIntExtra(AssistantRequestNotifications.NUMBER, 0)
        val text = RemoteInput.getResultsFromIntent(intent)
            ?.getCharSequence(AssistantRequestNotifications.REPLY)?.toString()?.take(2000)
        val receipt = goAsync()
        val app = context.applicationContext
        val handler = Handler(Looper.getMainLooper())
        val lease = Any()
        var ended = false
        var broadcastFinished = false
        fun finishBroadcast() {
            if (broadcastFinished) return
            broadcastFinished = true
            receipt.finish()
        }
        fun finish() {
            if (ended) return
            ended = true
            finishBroadcast()
            AssistantWorkspaceHost.release(lease)
        }
        val system = app.getSystemService(NotificationManager::class.java)
        // 同一请求的新版通知会复用 tag 和编号，旧回复完成时不得撤销新版。
        fun currentNotice() = system.activeNotifications.firstOrNull {
            it.id == number && it.tag == id &&
                it.notification.extras.getString(AssistantRequestNotifications.VERSION) == version
        }
        fun showFailure(message: String) {
            val active = currentNotice() ?: return
            if (Build.VERSION.SDK_INT < 24) return
            val notice = Notification.Builder.recoverBuilder(app, active.notification)
                .setSubText(message)
                .setOnlyAlertOnce(true)
                .build()
            system.notify(id, number, notice)
        }
        AssistantWorkspaceHost.acquireForNotification(app, lease)
        handler.postDelayed({ finishBroadcast() }, 7500L)
        handler.postDelayed({ finish() }, 90_000L)
        val waitUntil = android.os.SystemClock.elapsedRealtime() + 7000
        fun dispatch() {
            if (ended) return
            if (AssistantWorkspaceHost.generation == null) {
                if (android.os.SystemClock.elapsedRealtime() < waitUntil) handler.postDelayed(::dispatch, 100)
                else { showFailure("助手尚未就绪，点按查看"); finish() }
                return
            }
            AssistantWorkspaceHost.call(
                "notificationAction", mapOf("payload" to payload, "text" to text),
                failure = { showFailure("提交未完成，点按查看"); finish() },
            ) { value ->
                if (ended) return@call
                val result = value as? Map<*, *>
                when (result?.get("status")) {
                    "handled", "submitted", "stale" -> if (currentNotice() != null) system.cancel(id, number)
                    else -> showFailure(result?.get("message") as? String ?: "提交未完成，点按查看")
                }
                finish()
            }
        }
        dispatch()
    }
}
