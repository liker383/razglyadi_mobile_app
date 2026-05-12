package ru.bwc.razglyadi

import android.app.PictureInPictureParams
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioManager
import android.os.Build
import android.util.Log
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "razglyadi/pip"
    private var methodChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setSpeakerOn" -> {
                    try {
                        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        Log.d("Razglyadi", "setSpeakerOn: SDK=${Build.VERSION.SDK_INT} mode before=${audioManager.mode} speaker before=${audioManager.isSpeakerphoneOn}")
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            // Android 12+ — isSpeakerphoneOn устарел, используем setCommunicationDevice
                            val speakerDevice = audioManager.availableCommunicationDevices
                                .firstOrNull { it.type == android.media.AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                            if (speakerDevice != null) {
                                val success = audioManager.setCommunicationDevice(speakerDevice)
                                Log.d("Razglyadi", "setSpeakerOn: setCommunicationDevice(SPEAKER) success=$success")
                            } else {
                                Log.w("Razglyadi", "setSpeakerOn: BUILTIN_SPEAKER not found in availableCommunicationDevices")
                                audioManager.isSpeakerphoneOn = true
                            }
                        } else {
                            audioManager.mode = AudioManager.MODE_NORMAL
                            audioManager.isSpeakerphoneOn = true
                        }
                        Log.d("Razglyadi", "setSpeakerOn: done, speaker=${audioManager.isSpeakerphoneOn}")
                        result.success(null)
                    } catch (e: Exception) {
                        Log.e("Razglyadi", "setSpeakerOn error: ${e.message}")
                        result.error("AUDIO_ERROR", e.message, null)
                    }
                }
                "enterPipMode" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(Rational(16, 9))
                                .build()
                            val pipResult = enterPictureInPictureMode(params)
                            result.success(pipResult)
                        } catch (e: Exception) {
                            result.error("PIP_ERROR", e.message, null)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "isPipAvailable" -> {
                    val available = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                    } else {
                        false
                    }
                    result.success(available)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)

        // Уведомляем Flutter о смене режима PiP
        methodChannel?.invokeMethod("onPipModeChanged", isInPictureInPictureMode)
    }
}
