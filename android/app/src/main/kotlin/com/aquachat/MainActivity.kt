package com.aquachat

import android.app.PictureInPictureParams
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.aquachat/call"
    private var methodChannel: MethodChannel? = null
    
    private var isCallActive = false
    private var isVideoCall = false
    private var otherParticipantName = "User"
    private var isMuted = false

    private val callEventReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == CallForegroundService.ACTION_FLUTTER_CALL_EVENT) {
                val actionType = intent.getStringExtra(CallForegroundService.EXTRA_ACTION_TYPE)
                actionType?.let {
                    android.util.Log.d("AquaChat", "callEventReceiver received action: $it")
                    println("DEBUG: [Kotlin] callEventReceiver received action: $it")
                    methodChannel?.invokeMethod("onNotificationAction", mapOf("action" to it))
                }
            }
        }
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        val cached = FlutterEngineCache.getInstance().get("aquachat_engine")
        if (cached != null) {
            android.util.Log.d("AquaChat", "provideFlutterEngine - returning cached engine")
            println("DEBUG: [Kotlin] provideFlutterEngine - returning cached engine")
            return cached
        }
        android.util.Log.d("AquaChat", "provideFlutterEngine - creating new pre-warmed cached engine")
        println("DEBUG: [Kotlin] provideFlutterEngine - creating new pre-warmed cached engine")
        val engine = FlutterEngine(context.applicationContext)
        engine.dartExecutor.executeDartEntrypoint(
            io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint.createDefault()
        )
        FlutterEngineCache.getInstance().put("aquachat_engine", engine)
        return engine
    }

    override fun shouldDestroyEngineWithHost(): Boolean {
        android.util.Log.d("AquaChat", "shouldDestroyEngineWithHost() called - returning false")
        println("DEBUG: [Kotlin] shouldDestroyEngineWithHost() called - returning false")
        return false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startCallService" -> {
                    val name = call.argument<String>("name") ?: "User"
                    val isVideo = call.argument<Boolean>("isVideo") ?: false
                    val muted = call.argument<Boolean>("isMuted") ?: false
                    val isIncoming = call.argument<Boolean>("isIncoming") ?: false
                    val status = call.argument<String>("status") ?: "ringing"
                    val callId = call.argument<String>("callId") ?: ""
                    
                    isCallActive = true
                    isVideoCall = isVideo
                    otherParticipantName = name
                    isMuted = muted
                    
                    startCallForegroundService(name, isVideo, muted, isIncoming, status, callId)
                    if (isVideo) {
                        updatePiPParams()
                    }
                    result.success(true)
                }
                "stopCallService" -> {
                    isCallActive = false
                    isVideoCall = false
                    stopCallForegroundService()
                    result.success(true)
                }
                "updateMuteStatus" -> {
                    val muted = call.argument<Boolean>("isMuted") ?: false
                    isMuted = muted
                    updateMuteInForegroundService(muted)
                    result.success(true)
                }
                "updateCallStatus" -> {
                    val status = call.argument<String>("status") ?: ""
                    updateCallStatusInForegroundService(status)
                    if (isVideoCall) {
                        updatePiPParams()
                    }
                    result.success(true)
                }
                "enterPiP" -> {
                    val entered = enterPiPMode()
                    result.success(entered)
                }
                "isPiPSupported" -> {
                    val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                    result.success(supported)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        android.util.Log.d("AquaChat", "MainActivity onCreate")
        println("DEBUG: [Kotlin] MainActivity onCreate")
        
        // Register receiver for events from service
        val filter = IntentFilter(CallForegroundService.ACTION_FLUTTER_CALL_EVENT)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(callEventReceiver, filter, RECEIVER_EXPORTED)
        } else {
            registerReceiver(callEventReceiver, filter)
        }
    }

    override fun onPause() {
        super.onPause()
        android.util.Log.d("AquaChat", "MainActivity onPause")
        println("DEBUG: [Kotlin] MainActivity onPause")
    }

    override fun onResume() {
        super.onResume()
        android.util.Log.d("AquaChat", "MainActivity onResume")
        println("DEBUG: [Kotlin] MainActivity onResume")
        if (isCallActive && isVideoCall) {
            updatePiPParams()
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        android.util.Log.d("AquaChat", "MainActivity onDestroy")
        println("DEBUG: [Kotlin] MainActivity onDestroy")
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        try {
            unregisterReceiver(callEventReceiver)
        } catch (e: Exception) {
            // Ignore
        }
    }

    private fun startCallForegroundService(name: String, isVideo: Boolean, isMuted: Boolean, isIncoming: Boolean, status: String, callId: String) {
        val intent = Intent(applicationContext, CallForegroundService::class.java).apply {
            action = CallForegroundService.ACTION_START_CALL
            putExtra("name", name)
            putExtra("isVideo", isVideo)
            putExtra("isMuted", isMuted)
            putExtra("isIncoming", isIncoming)
            putExtra("status", status)
            putExtra("callId", callId)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            applicationContext.startForegroundService(intent)
        } else {
            applicationContext.startService(intent)
        }
    }

    private fun stopCallForegroundService() {
        val intent = Intent(applicationContext, CallForegroundService::class.java).apply {
            action = CallForegroundService.ACTION_STOP_CALL
        }
        applicationContext.startService(intent)
    }

    private fun updateMuteInForegroundService(isMuted: Boolean) {
        val intent = Intent(applicationContext, CallForegroundService::class.java).apply {
            action = CallForegroundService.ACTION_UPDATE_MUTE
            putExtra("isMuted", isMuted)
        }
        applicationContext.startService(intent)
    }

    private fun updateCallStatusInForegroundService(status: String) {
        val intent = Intent(applicationContext, CallForegroundService::class.java).apply {
            action = CallForegroundService.ACTION_UPDATE_STATUS
            putExtra("status", status)
        }
        applicationContext.startService(intent)
    }

    private fun enterPiPMode(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val paramsBuilder = PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(9, 16))

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    paramsBuilder
                        .setAutoEnterEnabled(true)
                        .setSeamlessResizeEnabled(true)
                }

                val params = paramsBuilder.build()
                return enterPictureInPictureMode(params)
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
        return false
    }

    private fun updatePiPParams() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val paramsBuilder = PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(9, 16))

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    paramsBuilder
                        .setAutoEnterEnabled(true)
                        .setSeamlessResizeEnabled(true)
                }

                val params = paramsBuilder.build()
                setPictureInPictureParams(params)
                android.util.Log.d("AquaChat", "Pre-registered PictureInPictureParams on Activity")
                println("DEBUG: [Kotlin] Pre-registered PictureInPictureParams on Activity")
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
    }

    override fun onBackPressed() {
        android.util.Log.d("AquaChat", "Back button pressed - isCallActive: $isCallActive, isVideoCall: $isVideoCall")
        println("DEBUG: [Kotlin] Back button pressed - isCallActive: $isCallActive, isVideoCall: $isVideoCall")
        if (isCallActive) {
            if (isVideoCall) {
                val entered = enterPiPMode()
                if (entered) return
            }
            moveTaskToBack(true)
        } else {
            super.onBackPressed()
        }
    }

    // Automatically enter PiP when user presses Home during video call
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        android.util.Log.d("AquaChat", "Home button pressed (onUserLeaveHint)")
        println("DEBUG: [Kotlin] Home button pressed (onUserLeaveHint)")
        if (isCallActive && isVideoCall) {
            val entered = enterPiPMode()
            android.util.Log.d("AquaChat", "onUserLeaveHint PiP enter requested, success: $entered")
            println("DEBUG: [Kotlin] onUserLeaveHint PiP enter requested, success: $entered")
        }
    }

    // Notify Flutter of PiP changes
    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: android.content.res.Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (isInPictureInPictureMode) {
            android.util.Log.d("AquaChat", "PiP entered")
            println("DEBUG: [Kotlin] PiP entered")
        } else {
            android.util.Log.d("AquaChat", "PiP exited")
            println("DEBUG: [Kotlin] PiP exited")
        }
        methodChannel?.invokeMethod("onPiPModeChanged", mapOf("inPiP" to isInPictureInPictureMode))
    }
}
