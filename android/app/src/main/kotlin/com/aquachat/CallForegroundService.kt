package com.aquachat

import android.app.*
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.util.Timer
import java.util.TimerTask

class CallForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "call_channel"
        const val NOTIFICATION_ID = 1001
        
        const val ACTION_START_CALL = "com.aquachat.START_CALL"
        const val ACTION_STOP_CALL = "com.aquachat.STOP_CALL"
        const val ACTION_UPDATE_MUTE = "com.aquachat.UPDATE_MUTE"
        const val ACTION_UPDATE_STATUS = "com.aquachat.UPDATE_STATUS"
        
        // Broadcast actions from notification
        const val ACTION_MUTE_CLICKED = "com.aquachat.MUTE_CLICKED"
        const val ACTION_HANGUP_CLICKED = "com.aquachat.HANGUP_CLICKED"
        
        // Broadcast action sent to MainActivity
        const val ACTION_FLUTTER_CALL_EVENT = "com.aquachat.FLUTTER_CALL_EVENT"
        const val EXTRA_ACTION_TYPE = "action_type"
        
        var isServiceRunning = false
        var isMuted = false
        var otherParticipantName = "User"
        var isVideoCall = false
        var isIncomingCall = false
        var callStatus = "ringing"
        var activeCallId = ""
    }

    private var durationTimer: Timer? = null
    private var elapsedSeconds: Long = 0

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                ACTION_MUTE_CLICKED -> {
                    isMuted = !isMuted
                    android.util.Log.d("AquaChat", "Mute clicked on notification - isMuted: $isMuted")
                    println("DEBUG: [Kotlin] Mute clicked on notification - isMuted: $isMuted")
                    // Update notification UI
                    updateNotification()
                    // Broadcast to Flutter/MainActivity
                    sendEventToFlutter("mute")
                }
                ACTION_HANGUP_CLICKED -> {
                    android.util.Log.d("AquaChat", "Hangup clicked on notification")
                    println("DEBUG: [Kotlin] Hangup clicked on notification")
                    // Broadcast to Flutter/MainActivity
                    sendEventToFlutter("hangup")
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        isServiceRunning = true
        android.util.Log.d("AquaChat", "Foreground service started (onCreate)")
        println("DEBUG: [Kotlin] Foreground service started (onCreate)")
        
        // Register receiver for notification actions
        val filter = IntentFilter().apply {
            addAction(ACTION_MUTE_CLICKED)
            addAction(ACTION_HANGUP_CLICKED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(receiver, filter)
        }
        
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.let {
            val action = it.action
            android.util.Log.d("AquaChat", "Foreground service onStartCommand action: $action")
            println("DEBUG: [Kotlin] Foreground service onStartCommand action: $action")
            if (action == ACTION_START_CALL) {
                otherParticipantName = it.getStringExtra("name") ?: "User"
                isVideoCall = it.getBooleanExtra("isVideo", false)
                isMuted = it.getBooleanExtra("isMuted", false)
                isIncomingCall = it.getBooleanExtra("isIncoming", false)
                callStatus = it.getStringExtra("status") ?: "ringing"
                activeCallId = it.getStringExtra("callId") ?: activeCallId
                
                android.util.Log.d("AquaChat", "startCall params - otherParticipantName: $otherParticipantName, isVideo: $isVideoCall, isIncoming: $isIncomingCall, status: $callStatus")
                println("DEBUG: [Kotlin] startCall params - otherParticipantName: $otherParticipantName, isVideo: $isVideoCall, isIncoming: $isIncomingCall, status: $callStatus")
                
                if (callStatus.equals("connected", ignoreCase = true)) {
                    startDurationTimer()
                } else {
                    stopDurationTimer()
                }
                
                startForeground(NOTIFICATION_ID, buildNotification())
            } else if (action == ACTION_STOP_CALL) {
                android.util.Log.d("AquaChat", "stopCall action received, stopping service")
                println("DEBUG: [Kotlin] stopCall action received, stopping service")
                stopDurationTimer()
                stopSelf()
            } else if (action == ACTION_UPDATE_MUTE) {
                isMuted = it.getBooleanExtra("isMuted", false)
                android.util.Log.d("AquaChat", "updateMute action received - isMuted: $isMuted")
                println("DEBUG: [Kotlin] updateMute action received - isMuted: $isMuted")
                updateNotification()
            } else if (action == ACTION_UPDATE_STATUS) {
                val status = it.getStringExtra("status") ?: ""
                callStatus = status
                android.util.Log.d("AquaChat", "updateStatus action received - status: $status")
                println("DEBUG: [Kotlin] updateStatus action received - status: $status")
                if (status.equals("connected", ignoreCase = true)) {
                    startDurationTimer()
                } else {
                    stopDurationTimer()
                }
                updateNotification()
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        android.util.Log.d("AquaChat", "Foreground service onTaskRemoved() triggered - App swiped away from Recents")
        println("DEBUG: [Kotlin] Foreground service onTaskRemoved() triggered - App swiped away from Recents")
        // Keep the call notification/service alive when the task is removed from Recents.
        if (isServiceRunning) {
            updateNotification()
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        isServiceRunning = false
        android.util.Log.d("AquaChat", "Foreground service stopped (onDestroy)")
        println("DEBUG: [Kotlin] Foreground service stopped (onDestroy)")
        stopDurationTimer()
        try {
            unregisterReceiver(receiver)
        } catch (e: Exception) {
            // Ignore
        }
    }

    private fun startDurationTimer() {
        if (durationTimer == null) {
            android.util.Log.d("AquaChat", "Starting call duration notification timer")
            println("DEBUG: [Kotlin] Starting call duration notification timer")
            elapsedSeconds = 0
            durationTimer = Timer()
            durationTimer?.scheduleAtFixedRate(object : TimerTask() {
                override fun run() {
                    elapsedSeconds++
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        updateNotification()
                    }
                }
            }, 1000, 1000)
        }
    }

    private fun stopDurationTimer() {
        if (durationTimer != null) {
            android.util.Log.d("AquaChat", "Stopping call duration notification timer")
            println("DEBUG: [Kotlin] Stopping call duration notification timer")
            durationTimer?.cancel()
            durationTimer = null
            elapsedSeconds = 0
        }
    }

    private fun formatDuration(totalSeconds: Long): String {
        val hours = totalSeconds / 3600
        val minutes = (totalSeconds % 3600) / 60
        val seconds = totalSeconds % 60
        return String.format("%02d:%02d:%02d", hours, minutes, seconds)
    }

    private fun sendEventToFlutter(actionType: String) {
        val engine = FlutterEngineCache.getInstance().get("aquachat_engine")
        if (engine != null) {
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.aquachat/call")
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                channel.invokeMethod("onNotificationAction", mapOf("action" to actionType))
            }
        }
        
        val intent = Intent(ACTION_FLUTTER_CALL_EVENT).apply {
            putExtra(EXTRA_ACTION_TYPE, actionType)
            setPackage(packageName)
        }
        sendBroadcast(intent)
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Ongoing Call",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Notification for active voice or video call"
                setSound(null, null)
                enableVibration(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val returnIntent = packageManager.getLaunchIntentForPackage(packageName)
        val returnPendingIntent = PendingIntent.getActivity(
            this,
            3,
            returnIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val muteIntent = Intent(ACTION_MUTE_CLICKED).setPackage(packageName)
        val mutePendingIntent = PendingIntent.getBroadcast(
            this,
            1,
            muteIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val hangupIntent = Intent(ACTION_HANGUP_CLICKED).setPackage(packageName)
        val hangupPendingIntent = PendingIntent.getBroadcast(
            this,
            2,
            hangupIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val title = "AquaChat Call Active"
        val body = if (callStatus.equals("connected", ignoreCase = true)) {
            formatDuration(elapsedSeconds)
        } else {
            if (isIncomingCall) {
                if (isVideoCall) "Incoming Video Call..." else "Incoming Voice Call..."
            } else {
                "Calling $otherParticipantName..."
            }
        }

        val muteLabel = if (isMuted) "Unmute" else "Mute"
        val muteIcon = if (isMuted) android.R.drawable.button_onoff_indicator_off else android.R.drawable.button_onoff_indicator_on
        val hangupIcon = android.R.drawable.ic_menu_close_clear_cancel
        val returnIcon = android.R.drawable.ic_menu_revert

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(android.R.drawable.sym_action_call)
            .setOngoing(true)
            .setContentIntent(pendingIntent)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setLocalOnly(true)
            .addAction(returnIcon, "Return to Call", returnPendingIntent)
            .addAction(muteIcon, muteLabel, mutePendingIntent)
            .addAction(hangupIcon, "End Call", hangupPendingIntent)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setStyle(NotificationCompat.DecoratedCustomViewStyle())
        }

        return builder.build()
    }

    private fun updateNotification() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification())
    }
}
