package com.will.vocab_trainer

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine

// The plain app has no extra Android code. (The AI app's FlavorSetup, in
// src/ai/, connects its microphone service.)
object FlavorSetup {
    fun register(engine: FlutterEngine, context: Context) {}
}
