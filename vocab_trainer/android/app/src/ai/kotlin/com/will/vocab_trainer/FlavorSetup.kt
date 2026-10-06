package com.will.vocab_trainer

import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// The AI app's extra Android code: lets the Dart side start and stop its two
// services: the microphone service (lib/ai/microphone.dart) and the one that
// keeps audio-making going with the screen off (lib/ai/background_work.dart).
object FlavorSetup {
    fun register(engine: FlutterEngine, context: Context) {
        val messenger = engine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "vocab_trainer/mic_service")
            .setMethodCallHandler { call, result ->
                val intent = Intent(context, MicService::class.java)
                when (call.method) {
                    "start" -> startService(context, intent, result)
                    "stop" -> {
                        context.stopService(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, "vocab_trainer/background_work")
            .setMethodCallHandler { call, result ->
                val intent = Intent(context, WorkService::class.java)
                val text = call.arguments as? String ?: ""
                when (call.method) {
                    "start" -> startService(context, intent.putExtra(WorkService.EXTRA_TEXT, text), result)
                    "update" -> {
                        WorkService.update(context, text)
                        result.success(null)
                    }
                    "stop" -> {
                        context.stopService(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startService(context: Context, intent: Intent, result: MethodChannel.Result) {
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
            result.success(null)
        } catch (e: Exception) {
            // E.g. Android refusing because the app isn't on screen. The work
            // still goes on while the app is open.
            result.error("start_failed", e.message, null)
        }
    }
}
