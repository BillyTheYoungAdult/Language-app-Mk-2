package com.will.vocab_trainer

import com.ryanheise.audioservice.AudioServiceActivity

// AudioServiceActivity is a FlutterActivity that shares its Flutter engine with
// audio_service's background service, so Dart code keeps running when the
// screen is locked.
class MainActivity : AudioServiceActivity()
