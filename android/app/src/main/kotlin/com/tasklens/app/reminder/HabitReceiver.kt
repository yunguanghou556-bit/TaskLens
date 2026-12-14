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
            val times = p.getJSONArray("times")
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
            for (p in old) {
                val id = p.getString("id")
                requireNotNull(c.getSystemService(AlarmManager::class.java)).cancel(action(c,id,"ring",0))
                if (rows.none { it.getString("id") == id }) clear(c,id)
            }
            rows.forEach { next(c,it) }
        }
        private fun notifyPlan(c: Context, p: JSONObject, d: Int) {
            val manager = requireNotNull(c.getSystemService(NotificationManager::class.java))
            val buzz = p.optBoolean("vibrate",true)
            val channel = "habit_$buzz"
            if (Build.VERSION.SDK_INT >= 26) {
                val name = if (buzz) "打卡提醒" else "打卡提醒（无振动）"
                manager.createNotificationChannel(NotificationChannel(channel,name,NotificationManager.IMPORTANCE_DEFAULT).apply { enableVibration(buzz) })
            }
            val id = p.getString("id")
            val open = c.packageManager.getLaunchIntentForPackage(c.packageName) ?: return
            val note = NotificationCompat.Builder(c,channel)
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle(p.getString("name")).setContentText("今日计划还未达标，完成后可直接打卡")
                .setAutoCancel(true).setVibrate(if (buzz) longArrayOf(0,250) else longArrayOf(0))
                .setContentIntent(PendingIntent.getActivity(c,0,open,PendingIntent.FLAG_IMMUTABLE))
                .addAction(0,"打卡",action(c,id,"done",d))
                .addAction(0,"10 分钟后",action(c,id,"snooze",d))
            try { manager.notify(id,1,note.build()) } catch (_: SecurityException) { }
        }
        @Synchronized private fun receive(c: Context, intent: Intent) {
            val id = intent.getStringExtra("id") ?: return
            val p = plans(c).find { it.getString("id")==id } ?: return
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
