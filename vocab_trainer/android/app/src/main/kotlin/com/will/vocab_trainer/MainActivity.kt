package com.will.vocab_trainer

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

// AudioServiceActivity is a FlutterActivity that shares its Flutter engine with
// audio_service's background service, so Dart code keeps running when the
// screen is locked.
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Each flavor has its own FlavorSetup (src/ai/ or src/plain/): the AI
        // app connects its microphone service here; the plain app does nothing.
        FlavorSetup.register(flutterEngine, applicationContext)
    }
}
