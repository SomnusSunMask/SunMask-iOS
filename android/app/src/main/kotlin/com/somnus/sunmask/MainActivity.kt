package com.somnus.sunmask

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.AlarmClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Mitteilung, die auf die Erlaubnis wartet (Android 13+ fragt einmal nach)
    private var pendingStatus: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Liefert der App die Android-Version (für die Frage, ob Standort-Freigabe nötig ist)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "somnus/system")
            .setMethodCallHandler { call, result ->
                if (call.method == "sdkInt") result.success(Build.VERSION.SDK_INT) else result.notImplemented()
            }

        // Handywecker: Wecker bzw. Timer in der Uhr-App stellen
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "somnus/alarm")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "supported", "authorize" -> result.success(true)
                    "setAlarm" -> {
                        val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                            putExtra(AlarmClock.EXTRA_HOUR, call.argument<Int>("hour") ?: 7)
                            putExtra(AlarmClock.EXTRA_MINUTES, call.argument<Int>("minute") ?: 0)
                            putExtra(AlarmClock.EXTRA_MESSAGE, call.argument<String>("message") ?: "Somnus")
                            putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                        }
                        result.success(startSafely(intent))
                    }
                    "setTimer" -> {
                        val seconds = (call.argument<Int>("seconds") ?: 0).coerceIn(1, 86400)
                        val intent = Intent(AlarmClock.ACTION_SET_TIMER).apply {
                            putExtra(AlarmClock.EXTRA_LENGTH, seconds)
                            putExtra(AlarmClock.EXTRA_MESSAGE, call.argument<String>("message") ?: "Somnus")
                            putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                        }
                        result.success(startSafely(intent))
                    }
                    "showStatus" -> {
                        val args = call.arguments as? Map<String, Any?>
                        if (args == null) { result.success(false); return@setMethodCallHandler }
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            pendingStatus = args
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFY)
                            result.success(false)
                        } else {
                            result.success(showStatus(args))
                        }
                    }
                    "cancelStatus" -> {
                        val id = (call.argument<Number>("id"))?.toInt() ?: 0
                        if (pendingStatus?.get("id") == id) pendingStatus = null
                        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(id)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_NOTIFY) {
            val args = pendingStatus
            pendingStatus = null
            if (args != null && grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                showStatus(args)
            }
        }
    }

    // Laufende Mitteilung "Lichtwecker 06:30 · Mit Handywecker/Lautlos"; verschwindet nach der Weckzeit von selbst.
    private fun showStatus(args: Map<String, Any?>): Boolean = try {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CHANNEL_ID) == null) {
            val ch = NotificationChannel(CHANNEL_ID, "Gestellter Lichtwecker", NotificationManager.IMPORTANCE_LOW)
            ch.description = "Zeigt den gestellten Wecker bzw. Timer der Schlafmaske."
            ch.setShowBadge(false)
            nm.createNotificationChannel(ch)
        }
        val id = (args["id"] as? Number)?.toInt() ?: 0
        val whenMs = (args["when"] as? Number)?.toLong() ?: System.currentTimeMillis()
        val countdown = args["countdown"] as? Boolean ?: false
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID) else Notification.Builder(this)
        b.setSmallIcon(R.drawable.ic_stat_somnus)
            .setContentTitle(args["title"] as? String ?: "Lichtwecker")
            .setContentText(args["text"] as? String ?: "")
            .setSubText(args["sub"] as? String)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setColor(0xFF7A9CA3.toInt())
            .setCategory(Notification.CATEGORY_ALARM)
            .setWhen(whenMs)
            .setShowWhen(true)
        if (countdown && Build.VERSION.SDK_INT >= 24) {
            b.setUsesChronometer(true)
            b.setChronometerCountDown(true)
        }
        if (Build.VERSION.SDK_INT >= 26) {
            val rest = whenMs - System.currentTimeMillis() + 60_000L
            if (rest > 0) b.setTimeoutAfter(rest)
        }
        nm.notify(id, b.build())
        true
    } catch (e: Exception) {
        false
    }

    companion object {
        private const val CHANNEL_ID = "lichtwecker"
        private const val REQ_NOTIFY = 4711
    }

    private fun startSafely(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (e: Exception) {
        false
    }
}
