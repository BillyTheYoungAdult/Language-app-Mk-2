package com.will.vocab_trainer

import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// The AI app's extra Android code: lets the Dart side start and stop the
// microphone service (lib/ai/microphone.dart calls "start" and "stop").
object FlavorSetup {
    fun register(engine: FlutterEngine, context: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "vocab_trainer/mic_service")
            .setMethodCallHandler { call, result ->
                val intent = Intent(context, MicService::class.java)
                when (call.method) {
                    "start" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= 26) {
                                context.startForegroundService(intent)
                            } else {
                                context.startService(intent)
                            }
                            result.success(null)
                        } catch (e: Exception) {
                            // E.g. Android refusing because the app is in the
                            // background. Grading still works with the screen on.
                            result.error("start_failed", e.message, null)
                        }
                    }
                    "stop" -> {
                        context.stopService(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
