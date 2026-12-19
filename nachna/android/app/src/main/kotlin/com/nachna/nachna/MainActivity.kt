package com.nachna.nachna

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val DEEP_LINK_CHANNEL = "nachna/deep_links"
    private val NOTIFICATIONS_CHANNEL = "nachna/notifications"
    private val REQ_POST_NOTIFICATIONS = 1041

    private var pendingDeepLink: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    companion object {
        private val mainHandler = Handler(Looper.getMainLooper())
        private var notificationChannel: MethodChannel? = null
        private var cachedFcmToken: String? = null
        private var pendingNotificationTap: Map<String, Any>? = null

        private val NOTIFICATION_PAYLOAD_KEYS = setOf(
            "type",
            "artist_id",
            "studio_id",
            "order_id",
            "city",
            "week_key",
            "workshop_uuid"
        )

        fun onFcmTokenRefreshed(token: String) {
            cachedFcmToken = token
            mainHandler.post {
                notificationChannel?.invokeMethod(
                    "onTokenRefresh",
                    mapOf("token" to token, "isNewToken" to true)
                )
            }
        }

        fun onForegroundFcmMessage(payload: Map<String, Any>) {
            mainHandler.post {
                notificationChannel?.invokeMethod("onNotificationReceived", payload)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEEP_LINK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialLink" -> {
                        result.success(pendingDeepLink)
                        pendingDeepLink = null
                    }
                    else -> result.notImplemented()
                }
            }

        val notifChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATIONS_CHANNEL)
        notificationChannel = notifChannel
        notifChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> handleInitializeNotifications(result)
                "checkPermissionStatus" -> handleCheckPermissionStatus(result)
                "requestPermissionsAndGetToken" -> handleRequestPermissionsAndGetToken(result)
                "openNotificationSettings" -> {
                    openAppNotificationSettings()
                    result.success(true)
                }
                "retryTokenRegistration" -> fetchFcmToken { token, error ->
                    if (token != null) {
                        result.success(mapOf("success" to true, "token" to token))
                    } else {
                        result.success(mapOf("success" to false, "error" to (error ?: "FCM not configured")))
                    }
                }
                "isRegisteredForNotifications" -> {
                    result.success(isNotificationPermissionGranted() && !cachedFcmToken.isNullOrEmpty())
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        notificationChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun isFirebaseConfigured(): Boolean {
        return try {
            FirebaseApp.getApps(applicationContext).isNotEmpty() ||
                FirebaseApp.initializeApp(applicationContext) != null
        } catch (_: Throwable) {
            false
        }
    }

    private fun isNotificationPermissionGranted(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun fetchFcmToken(callback: (String?, String?) -> Unit) {
        if (!isFirebaseConfigured()) {
            callback(cachedFcmToken, "Firebase google-services.json not configured yet")
            return
        }
        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                if (task.isSuccessful) {
                    val token = task.result
                    if (!token.isNullOrEmpty()) {
                        cachedFcmToken = token
                    }
                    callback(token, null)
                } else {
                    callback(null, task.exception?.localizedMessage ?: "Failed to fetch FCM token")
                }
            }
        } catch (t: Throwable) {
            callback(null, t.localizedMessage ?: "FCM error")
        }
    }

    private fun handleInitializeNotifications(result: MethodChannel.Result) {
        val granted = isNotificationPermissionGranted()
        val statusStr = if (granted) "authorized" else "notDetermined"

        // Flush any notification tap that cold-started the activity
        pendingNotificationTap?.let { tapPayload ->
            pendingNotificationTap = null
            mainHandler.postDelayed({
                notificationChannel?.invokeMethod("onNotificationTapped", tapPayload)
            }, 450)
        }

        if (granted) {
            fetchFcmToken { token, _ ->
                result.success(
                    mapOf(
                        "deviceToken" to token,
                        "isAuthorized" to true,
                        "authorizationStatus" to "authorized"
                    )
                )
            }
        } else {
            result.success(
                mapOf(
                    "deviceToken" to cachedFcmToken,
                    "isAuthorized" to false,
                    "authorizationStatus" to statusStr
                )
            )
        }
    }

    private fun handleCheckPermissionStatus(result: MethodChannel.Result) {
        val granted = isNotificationPermissionGranted()
        result.success(
            mapOf(
                "status" to if (granted) "authorized" else "denied",
                "token" to cachedFcmToken,
                "isRegistered" to (granted && !cachedFcmToken.isNullOrEmpty())
            )
        )
    }

    private fun handleRequestPermissionsAndGetToken(result: MethodChannel.Result) {
        if (isNotificationPermissionGranted()) {
            fetchFcmToken { token, error ->
                if (!token.isNullOrEmpty()) {
                    result.success(
                        mapOf(
                            "success" to true,
                            "token" to token,
                            "shouldOpenSettings" to false
                        )
                    )
                } else {
                    result.success(
                        mapOf(
                            "success" to false,
                            "error" to (error ?: "FCM token unavailable"),
                            "shouldOpenSettings" to false
                        )
                    )
                }
            }
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pendingPermissionResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_POST_NOTIFICATIONS
            )
        } else {
            result.success(
                mapOf(
                    "success" to false,
                    "error" to "Notifications disabled in system settings",
                    "shouldOpenSettings" to true
                )
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS) {
            val pending = pendingPermissionResult
            pendingPermissionResult = null
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED

            if (granted) {
                fetchFcmToken { token, error ->
                    notificationChannel?.invokeMethod(
                        "onPermissionStatusChanged",
                        mapOf("granted" to true, "token" to token)
                    )
                    pending?.success(
                        mapOf(
                            "success" to !token.isNullOrEmpty(),
                            "token" to token,
                            "error" to error,
                            "shouldOpenSettings" to false
                        )
                    )
                }
            } else {
                val permanentlyDenied = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    !ActivityCompat.shouldShowRequestPermissionRationale(
                        this,
                        Manifest.permission.POST_NOTIFICATIONS
                    )
                } else {
                    true
                }
                notificationChannel?.invokeMethod(
                    "onPermissionStatusChanged",
                    mapOf("granted" to false)
                )
                pending?.success(
                    mapOf(
                        "success" to false,
                        "error" to "Notification permission denied",
                        "shouldOpenSettings" to permanentlyDenied
                    )
                )
            }
        }
    }

    private fun openAppNotificationSettings() {
        try {
            val settingsIntent = Intent().apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    action = Settings.ACTION_APP_NOTIFICATION_SETTINGS
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                } else {
                    action = Settings.ACTION_APPLICATION_DETAILS_SETTINGS
                    data = Uri.fromParts("package", packageName, null)
                }
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(settingsIntent)
        } catch (_: Throwable) {
        }
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return

        // 1. Check deep link URLs (nachna:// or https://nachna.com/...)
        if (intent.action == Intent.ACTION_VIEW) {
            val deepLinkUri = intent.data
            if (deepLinkUri != null) {
                val url = deepLinkUri.toString()
                flutterEngine?.let { engine ->
                    MethodChannel(engine.dartExecutor.binaryMessenger, DEEP_LINK_CHANNEL)
                        .invokeMethod("handleDeepLink", url)
                } ?: run {
                    pendingDeepLink = url
                }
                return
            }
        }

        // 2. Check FCM push notification tap extras (when OS delivers background notification tap)
        val extras = intent.extras ?: return
        val extracted = HashMap<String, Any>()
        for (key in extras.keySet()) {
            if (key in NOTIFICATION_PAYLOAD_KEYS) {
                val v = extras.get(key)
                if (v != null) {
                    extracted[key] = v.toString()
                }
            }
        }
        if (extracted.isNotEmpty()) {
            // Clear matched extras so rotation / resume does not re-trigger navigation
            for (k in extracted.keys) {
                intent.removeExtra(k)
            }
            val ch = notificationChannel
            if (ch != null) {
                mainHandler.post {
                    ch.invokeMethod("onNotificationTapped", extracted)
                }
            } else {
                pendingNotificationTap = extracted
            }
        }
    }
}
