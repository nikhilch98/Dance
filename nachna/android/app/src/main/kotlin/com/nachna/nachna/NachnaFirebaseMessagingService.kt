package com.nachna.nachna

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class NachnaFirebaseMessagingService : FirebaseMessagingService() {

    override fun onNewToken(token: String) {
        super.onNewToken(token)
        MainActivity.onFcmTokenRefreshed(token)
    }

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        super.onMessageReceived(remoteMessage)

        val payload = HashMap<String, Any>()
        val title = remoteMessage.notification?.title ?: remoteMessage.data["title"]
        val body = remoteMessage.notification?.body ?: remoteMessage.data["body"]
        if (title != null) payload["title"] = title
        if (body != null) payload["body"] = body

        val dataMap = HashMap<String, Any>()
        for ((k, v) in remoteMessage.data) {
            dataMap[k] = v
            payload[k] = v
        }
        payload["data"] = dataMap

        MainActivity.onForegroundFcmMessage(payload)
    }
}
