package com.somnus.sunmask

import android.content.Intent
import android.os.Build
import android.provider.AlarmClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
                    else -> result.notImplemented()
                }
            }
    }

    private fun startSafely(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (e: Exception) {
        false
    }
}
