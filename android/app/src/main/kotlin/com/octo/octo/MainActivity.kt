package com.octo.octo

import com.ryanheise.audioservice.AudioServiceActivity

// audio_service keeps one FlutterEngine for the activity and the media
// service, so playback survives the activity being closed.
class MainActivity : AudioServiceActivity()
