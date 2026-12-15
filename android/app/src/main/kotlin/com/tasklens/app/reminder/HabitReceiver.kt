package com.tasklens.app.reminder

import android.app.*
import android.content.*
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

class HabitReceiver : BroadcastReceiver() {
    companion object {
        var changed: (() -> Unit)? = null
        private fun prefs(c: Context) = c.getSharedPreferences("checkins", Context.MODE_PRIVATE)
        fun pending(c: Context) = prefs(c).getStringSet("pending", emptySet()).orEmpty().toSet()
        private fun write(c: Context, keys: Set<String>) {
            prefs(c).edit().putStringSet("pending", keys).apply()
        }
        @Synchronized fun ack(c: Context, keys: List<String>) = write(c, pending(c) - keys.toSet())
        @Synchronized fun clearPending(c: Context) = write(c, emptySet())
        private fun plans(c: Context): List<JSONObject> {
            val rows = JSONArray(prefs(c).getString("plans", "[]") ?: "[]")
            return List(rows.length()) { rows.getJSONObject(it) }
        }
        private fun day(ms: Long) = ((ms + TimeZone.getDefault().getOffset(ms)) / 86400000L).toInt()
        private fun due(p: JSONObject, d: Int, keys: Set<String>): Boolean {
            if (System.currentTimeMillis() >= p.optLong("deadline",Long.MAX_VALUE)) return false
            val start = p.getInt("start")
            if (d !in start..p.optInt("end", 99999)) return false
            if ((d-start) % p.optInt("step",1) != 0) return false
            val index = (d+3)%7
            if ((p.optInt("mask",127) and (1 shl index)) == 0) return false
            val pauses = p.optJSONArray("pauses") ?: JSONArray()
            for (i in 0 until pauses.length()) {
                val r = pauses.getJSONObject(i)
                if (d in r.getInt("from") until r.optInt("to",99999)) return false
            }
            val id = p.getString("id")
            val logs = p.getJSONArray("done")
            val done = List(logs.length()) { logs.getInt(it) }
            fun has(i: Int) = i in done || "$id:$i" in keys
            val weekly = p.optInt("weekly")
            return !has(d) && (weekly == 0 || (d-index..d).count { has(it) } < weekly)
        }
        private fun action(c: Context, id: String, kind: String, d: Int): PendingIntent {
            val intent = Intent(c,HabitReceiver::class.java).apply {
                action = kind
                data = Uri.parse("tasklens://checkin/$id/$kind")
                putExtra("id",id)
                putExtra("day",d)
            }
            return PendingIntent.getBroadcast(c,0,intent,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        private fun schedule(c: Context, at: Long, intent: PendingIntent) {
            val alarm = requireNotNull(c.getSystemService(AlarmManager::class.java))
            try {
                if (Build.VERSION.SDK_INT < 31 || alarm.canScheduleExactAlarms()) {
                    alarm.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,at,intent)
                    return
                }
            } catch (_: SecurityException) { /* permission changed */ }
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,at,intent)
        }
        private fun clear(c: Context, id: String) {
            requireNotNull(c.getSystemService(NotificationManager::class.java)).cancel(id,1)
            requireNotNull(c.getSystemService(AlarmManager::class.java)).cancel(action(c,id,"later",0))
        }
        private fun clearTimer(c: Context, id: String) {
            requireNotNull(c.getSystemService(NotificationManager::class.java)).cancel(id,2)
            requireNotNull(c.getSystemService(AlarmManager::class.java)).cancel(action(c,id,"timer_done",0))
        }
        private fun scheduleTimer(c: Context, p: JSONObject) {
            val timerAt = p.optLong("timerAt", 0L)
            if (timerAt <= System.currentTimeMillis()) return
            schedule(c, timerAt, action(c, p.getString("id"), "timer_done", day(timerAt)))
        }
        private fun next(c: Context, p: JSONObject) {
            val id = p.getString("id")
            val now = System.currentTimeMillis()
            val today = day(now)
            val keys = pending(c)
            if (!due(p,today,keys)) clear(c,id)
            if (now >= p.optLong("deadline",Long.MAX_VALUE)) return
            val start = maxOf(today,p.getInt("start"))
            val pauses = p.optJSONArray("pauses")
            if (pauses != null && (0 until pauses.length()).any { pauses.getJSONObject(it).isNull("to") }) return
            val times = p.optJSONArray("times") ?: return
            if (times.length() == 0) return
            for (d in start..minOf(start+366,p.optInt("end",99999))) {
                if (!due(p,d,keys)) continue
                for (i in 0 until times.length()) {
                    val minute = times.getInt(i)
                    val t = Calendar.getInstance().apply {
                        timeInMillis = now
                        add(Calendar.DAY_OF_MONTH,d-today)
                        set(Calendar.HOUR_OF_DAY,minute/60)
                        set(Calendar.MINUTE,minute%60)
                        set(Calendar.SECOND,0)
                        set(Calendar.MILLISECOND,0)
                    }
                    if (t.timeInMillis >= p.optLong("deadline",Long.MAX_VALUE)) return
                    if (t.timeInMillis > now) {
                        schedule(c,t.timeInMillis,action(c,id,"ring",d))
                        return
                    }
                }
            }
        }
        @Synchronized fun refresh(c: Context, json: String? = null) {
            val old = plans(c)
            if (json != null) prefs(c).edit().putString("plans",json).apply()
            val rows = plans(c)
            val alarm = requireNotNull(c.getSystemService(AlarmManager::class.java))
            for (p in old) {
                val id = p.getString("id")
                alarm.cancel(action(c,id,"ring",0))
                alarm.cancel(action(c,id,"timer_done",0))
                val updated = rows.find { it.getString("id") == id }
                if (updated == null) {
                    clear(c,id)
                    clearTimer(c,id)
                } else if (updated.optLong("timerAt", 0L) <= 0L) {
                    clearTimer(c,id)
                }
            }
            rows.forEach {
                next(c,it)
                scheduleTimer(c,it)
            }
        }
        private val pattern = longArrayOf(0,450,200,450,200,600)
        private fun tone(c: Context) = if (NotificationFactory.urgent(c))
            android.provider.Settings.System.DEFAULT_ALARM_ALERT_URI
        else android.provider.Settings.System.DEFAULT_NOTIFICATION_URI

        private fun channel(c: Context, buzz: Boolean): String {
            val urgent = NotificationFactory.urgent(c)
            val key = "checkin_v2_${urgent}_$buzz"
            if (Build.VERSION.SDK_INT >= 26) {
                val manager = requireNotNull(c.getSystemService(NotificationManager::class.java))
                if (manager.getNotificationChannel(key) == null) {
                    val name = (if (urgent) "打卡闹钟" else "打卡提醒") + (if (buzz) "（声音与振动）" else "（仅声音）")
                    val usage = if (urgent) android.media.AudioAttributes.USAGE_ALARM else android.media.AudioAttributes.USAGE_NOTIFICATION
                    val attributes = android.media.AudioAttributes.Builder().setUsage(usage)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
                    manager.createNotificationChannel(NotificationChannel(key,name,NotificationManager.IMPORTANCE_HIGH).apply {
                        setSound(tone(c),attributes)
                        if (buzz) vibrationPattern = pattern
                        enableVibration(buzz)
                    })
                }
            }
            return key
        }
        fun settings(c: Context, buzz: Boolean) {
            val intent = if (Build.VERSION.SDK_INT >= 26) {
                Intent(android.provider.Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE,c.packageName)
                    .putExtra(android.provider.Settings.EXTRA_CHANNEL_ID,channel(c,buzz))
            } else Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.parse("package:${c.packageName}"))
            c.startActivity(intent)
        }
        fun test(c: Context, buzz: Boolean): String {
            val manager = requireNotNull(c.getSystemService(NotificationManager::class.java))
            if (!androidx.core.app.NotificationManagerCompat.from(c).areNotificationsEnabled()) return "系统通知未开启"
            if (Build.VERSION.SDK_INT >= 26) {
                val state = manager.getNotificationChannel(channel(c,buzz))
                if (state == null || state.importance < NotificationManager.IMPORTANCE_DEFAULT) return "打卡通知已关闭或设为静默"
                if (state.sound == null) return "打卡通知未设置提示音"
                if (buzz && !state.shouldVibrate()) return "系统已关闭此通道的振动"
            }
            notifyPlan(c,JSONObject().put("id","preview").put("name","打卡提醒测试").put("vibrate",buzz),0,true)
            val audio = requireNotNull(c.getSystemService(android.media.AudioManager::class.java))
            val stream = if (NotificationFactory.urgent(c)) android.media.AudioManager.STREAM_ALARM else android.media.AudioManager.STREAM_NOTIFICATION
            if (audio.getStreamVolume(stream) == 0) return "测试通知已发送，当前提示音音量为零"
            if (audio.ringerMode != android.media.AudioManager.RINGER_MODE_NORMAL) return "测试通知已发送，手机处于静音或振动模式"
            if (manager.currentInterruptionFilter != NotificationManager.INTERRUPTION_FILTER_ALL) return "测试通知已发送，请检查免打扰设置"
            return ""
        }
        private fun notifyPlan(c: Context, p: JSONObject, d: Int, preview: Boolean = false) {
            val manager = requireNotNull(c.getSystemService(NotificationManager::class.java))
            val buzz = p.optBoolean("vibrate",true)
            val id = p.getString("id")
            val open = c.packageManager.getLaunchIntentForPackage(c.packageName) ?: return
            val note = NotificationCompat.Builder(c,channel(c,buzz))
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setContentTitle(p.getString("name"))
                .setContentText(if (preview) "这是一次测试，不会修改打卡记录" else "今日计划还未达标，完成后可直接打卡")
                .setAutoCancel(true)
                .setContentIntent(PendingIntent.getActivity(c,0,open,PendingIntent.FLAG_IMMUTABLE))
            if (Build.VERSION.SDK_INT < 26) {
                note.setSound(tone(c),if (NotificationFactory.urgent(c)) android.media.AudioManager.STREAM_ALARM else android.media.AudioManager.STREAM_NOTIFICATION)
                if (buzz) note.setVibrate(pattern)
            }
            if (!preview) {
                note.addAction(0,"打卡",action(c,id,"done",d))
                    .addAction(0,"10 分钟后",action(c,id,"snooze",d))
            } else note.setTimeoutAfter(15000)
            try { manager.notify(id,1,note.build()) } catch (e: SecurityException) { if(preview) throw e }
        }
        private fun notifyTimerDone(c: Context, p: JSONObject) {
            val manager = requireNotNull(c.getSystemService(NotificationManager::class.java))
            val buzz = p.optBoolean("vibrate", true)
            val id = p.getString("id")
            val goalText = p.optString("goalText", "")
            val body = if (goalText.isNotBlank()) {
                "已达到今日目标 $goalText，点击打开保存本次计时"
            } else {
                "已达到今日计时目标，点击打开保存本次计时"
            }
            val open = c.packageManager.getLaunchIntentForPackage(c.packageName) ?: return
            val note = NotificationCompat.Builder(c, channel(c, buzz))
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setContentTitle("${p.getString("name")} · 计时已达标")
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(PendingIntent.getActivity(c, 0, open, PendingIntent.FLAG_IMMUTABLE))
            if (Build.VERSION.SDK_INT < 26) {
                note.setSound(
                    tone(c),
                    if (NotificationFactory.urgent(c)) {
                        android.media.AudioManager.STREAM_ALARM
                    } else {
                        android.media.AudioManager.STREAM_NOTIFICATION
                    }
                )
                if (buzz) note.setVibrate(pattern)
            }
            try {
                manager.notify(id, 2, note.build())
            } catch (_: SecurityException) {
                /* notification permission revoked */
            }
        }
        @Synchronized private fun receive(c: Context, intent: Intent) {
            val id = intent.getStringExtra("id") ?: return
            val p = plans(c).find { it.getString("id")==id } ?: return
            if (intent.action == "timer_done") {
                if (p.optLong("timerAt", 0L) > 0L) {
                    notifyTimerDone(c, p)
                }
                return
            }
            val d = intent.getIntExtra("day",0)
            val now = System.currentTimeMillis()
            if (d != day(now) || !due(p,d,pending(c))) {
                clear(c,id)
                next(c,p)
                return
            }
            when (intent.action) {
                "done" -> {
                    write(c,pending(c)+"$id:$d")
                    clear(c,id)
                    changed?.invoke()
                }
                "snooze" -> {
                    clear(c,id)
                    schedule(c,now+600000,action(c,id,"later",d))
                }
                else -> notifyPlan(c,p,d)
            }
            next(c,p)
        }
    }
    override fun onReceive(context: Context, intent: Intent) = receive(context,intent)
}
