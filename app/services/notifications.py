"""Notification services."""

import asyncio
import json
import os
import threading
import time as time_module
from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional
from zoneinfo import ZoneInfo

import httpx
import jwt
from cryptography.hazmat.primitives import serialization

from app.config.constants import APNsConfig
from app.config.settings import get_settings
from app.database.reactions import ReactionOperations
from app.database.notifications import PushNotificationOperations, NotificationOperations
from utils.utils import get_mongo_client

settings = get_settings()

# APNs reasons meaning the device token itself is permanently invalid for this app
INVALID_TOKEN_REASONS = {"BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"}


class APNsResult:
    """Outcome of one APNs send. Truthy when delivered, so `if success:` callers keep working."""

    def __init__(self, ok: bool, status_code: Optional[int] = None, reason: Optional[str] = None):
        self.ok = ok
        self.status_code = status_code
        self.reason = reason

    def __bool__(self) -> bool:
        return self.ok

    @property
    def token_invalid(self) -> bool:
        """Only these mean the token should be deactivated; timeouts, 5xx, 429 or auth/JWT
        problems are transient or server-side and must not wipe users' tokens."""
        return self.status_code == 410 or (self.status_code == 400 and self.reason in INVALID_TOKEN_REASONS)


class APNsService:
    """Apple Push Notification service integration with proper JWT authentication."""
    
    def __init__(self, use_sandbox: bool = True):
        self.base_url = APNsConfig.SANDBOX_URL if use_sandbox else APNsConfig.PRODUCTION_URL
        self.auth_key_id = settings.apns_auth_key_id
        self.team_id = settings.apns_team_id
        self.bundle_id = settings.apns_bundle_id
        self.key_path = settings.apns_key_path
        self._private_key = None
        self._load_private_key()
        
    def _load_private_key(self):
        """Load the private key from the .p8 file."""
        try:
            with open(self.key_path, 'rb') as key_file:
                self._private_key = serialization.load_pem_private_key(
                    key_file.read(),
                    password=None
                )
            print(f"✅ APNs private key loaded successfully from {self.key_path}")
        except FileNotFoundError:
            print(f"❌ APNs private key file not found: {self.key_path}")
            self._private_key = None
        except Exception as e:
            print(f"❌ Error loading APNs private key: {str(e)}")
            self._private_key = None
    
    def _generate_jwt_token(self):
        """Generate JWT token for APNs authentication."""
        if not self._private_key:
            raise Exception("Private key not loaded")
            
        # JWT payload
        now = datetime.utcnow()
        payload = {
            'iss': self.team_id,  # Issuer (Team ID)
            'iat': int(now.timestamp()),  # Issued at
            'exp': int((now + timedelta(minutes=55)).timestamp()),  # Expires (max 1 hour)
        }
        
        # JWT headers
        headers = {
            'alg': 'ES256',
            'kid': self.auth_key_id,  # Key ID
        }
        
        # Generate the token
        token = jwt.encode(
            payload, 
            self._private_key, 
            algorithm='ES256', 
            headers=headers
        )
        
        return token
        
    async def send_notification(self, device_token: str, title: str, body: str, data: dict = None):
        """Send push notification via APNs."""
        if not self._private_key:
            print("❌ APNs private key not available")
            return APNsResult(False, reason="no_private_key")
            
        payload = {
            "aps": {
                "alert": {
                    "title": title,
                    "body": body
                },
                "sound": "default",
                "badge": 1,
                "mutable-content": 1
            }
        }
        
        if data:
            payload.update(data)
        
        try:
            jwt_token = self._generate_jwt_token()
        except Exception as e:
            print(f"❌ Failed to generate JWT token: {str(e)}")
            return APNsResult(False, reason="jwt_error")
        
        headers = {
            "authorization": f"bearer {jwt_token}",
            "apns-topic": self.bundle_id,
            "apns-push-type": "alert",
            "apns-priority": "10",
            "apns-expiration": "0"
        }
        
        try:
            # Use HTTP/2 with proper configuration
            async with httpx.AsyncClient(
                http2=True,
                timeout=30.0,
                verify=True
            ) as client:
                response = await client.post(
                    f"{self.base_url}/3/device/{device_token}",
                    headers=headers,
                    json=payload
                )
                
                if response.status_code == 200:
                    print(f"✅ APNs notification sent successfully to {device_token[:10]}...")
                    return APNsResult(True, 200)
                else:
                    print(f"❌ APNs error: {response.status_code} - {response.text}")
                    reason = None
                    try:
                        reason = response.json().get("reason")
                    except Exception:
                        pass
                    return APNsResult(False, response.status_code, reason)
                    
        except httpx.TimeoutException:
            print("❌ APNs request timeout")
            return APNsResult(False, reason="timeout")
        except Exception as e:
            print(f"❌ APNs exception: {str(e)}")
            import traceback
            traceback.print_exc()
            return APNsResult(False, reason="exception")


# FCM HTTP v1 error codes that mean the device registration token is permanently dead
INVALID_FCM_ERRORS = {"UNREGISTERED", "INVALID_ARGUMENT"}


class FCMResult:
    """Outcome of one FCM HTTP v1 send."""

    def __init__(self, ok: bool, status_code: Optional[int] = None, reason: Optional[str] = None):
        self.ok = ok
        self.status_code = status_code
        self.reason = reason

    def __bool__(self) -> bool:
        return self.ok

    @property
    def token_invalid(self) -> bool:
        return self.status_code == 404 or (self.reason in INVALID_FCM_ERRORS)


class FCMService:
    """Firebase Cloud Messaging (Android) HTTP v1 sender using Google Service Account OAuth2 JWT."""

    TOKEN_URL = "https://oauth2.googleapis.com/token"
    SCOPE = "https://www.googleapis.com/auth/firebase.messaging"

    def __init__(self):
        self.service_account_path = settings.fcm_service_account_path
        self.project_id = settings.fcm_project_id
        self._sa_info: Optional[Dict[str, Any]] = None
        self._access_token: Optional[str] = None
        self._access_token_exp: float = 0.0
        self._lock = threading.Lock()
        self._load_service_account()

    @property
    def is_configured(self) -> bool:
        return bool(self._sa_info and self.project_id)

    def _load_service_account(self):
        if not self.service_account_path:
            return
        try:
            with open(self.service_account_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if not data.get("private_key") or not data.get("client_email"):
                print("❌ FCM service account JSON missing private_key or client_email")
                return
            self._sa_info = data
            if not self.project_id:
                self.project_id = data.get("project_id")
            print(f"✅ FCM HTTP v1 configured for project {self.project_id}")
        except FileNotFoundError:
            print(f"⚠️ FCM service account file not found: {self.service_account_path}")
        except Exception as e:
            print(f"❌ Error loading FCM service account: {e}")

    async def _get_access_token(self) -> Optional[str]:
        if not self.is_configured:
            return None
        now = time_module.time()
        with self._lock:
            if self._access_token and now < self._access_token_exp - 60:
                return self._access_token

        iat = int(now)
        assertion = jwt.encode(
            {
                "iss": self._sa_info["client_email"],
                "scope": self.SCOPE,
                "aud": self.TOKEN_URL,
                "iat": iat,
                "exp": iat + 3600,
            },
            self._sa_info["private_key"],
            algorithm="RS256",
        )
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.post(
                self.TOKEN_URL,
                data={
                    "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                    "assertion": assertion,
                },
            )
            if resp.status_code != 200:
                print(f"❌ FCM OAuth2 token error: {resp.status_code} - {resp.text[:200]}")
                return None
            tok_data = resp.json()
            token = tok_data.get("access_token")
            expires_in = int(tok_data.get("expires_in", 3600))
            with self._lock:
                self._access_token = token
                self._access_token_exp = now + expires_in
            return token

    async def send_notification(
        self,
        device_token: str,
        title: str,
        body: str,
        data: Optional[dict] = None,
    ) -> FCMResult:
        if not self.is_configured:
            return FCMResult(False, reason="fcm_not_configured")

        try:
            access_token = await self._get_access_token()
            if not access_token:
                return FCMResult(False, reason="fcm_auth_failed")

            # FCM v1 requires all data values to be strings
            str_data = {str(k): str(v) for k, v in (data or {}).items() if v is not None}
            payload = {
                "message": {
                    "token": device_token,
                    "notification": {
                        "title": title,
                        "body": body,
                    },
                    "android": {
                        "priority": "high",
                        "notification": {
                            "channel_id": "high_importance_channel",
                            "sound": "default",
                        },
                    },
                    "data": str_data,
                }
            }
            url = f"https://fcm.googleapis.com/v1/projects/{self.project_id}/messages:send"
            async with httpx.AsyncClient(timeout=20.0) as client:
                resp = await client.post(
                    url,
                    headers={
                        "Authorization": f"Bearer {access_token}",
                        "Content-Type": "application/json",
                    },
                    json=payload,
                )
            if resp.status_code == 200:
                print(f"✅ FCM notification sent to {device_token[:10]}...")
                return FCMResult(True, 200)

            reason = None
            try:
                err_obj = resp.json().get("error", {})
                reason = err_obj.get("status")
                for det in err_obj.get("details", []):
                    if det.get("errorCode"):
                        reason = det["errorCode"]
                        break
            except Exception:
                pass
            print(f"❌ FCM error: {resp.status_code} ({reason}) - {resp.text[:200]}")
            return FCMResult(False, resp.status_code, reason)
        except Exception as e:
            print(f"❌ FCM exception: {e}")
            return FCMResult(False, reason="exception")


class NotificationService:
    """Service for handling workshop notifications, studio alerts, digests, and booking pushes."""
    
    def __init__(self):
        self.apns_service = APNsService(use_sandbox=settings.apns_use_sandbox)
        self.fcm_service = FCMService()

    async def send_push_to_tokens(
        self,
        tokens: List[dict],
        title: str,
        body: str,
        data: Optional[dict] = None,
    ) -> Dict[str, int]:
        """Deliver a push notification to a list of iOS (APNs) and Android (FCM) device token docs."""
        ios_sent = 0
        android_sent = 0
        failed = 0

        for token_doc in tokens:
            device_token = token_doc.get("device_token")
            platform = (token_doc.get("platform") or "ios").lower()
            if not device_token:
                continue
            try:
                if platform == "ios":
                    res = await self.apns_service.send_notification(
                        device_token=device_token, title=title, body=body, data=data
                    )
                    if res:
                        ios_sent += 1
                    else:
                        failed += 1
                        if getattr(res, "token_invalid", False):
                            PushNotificationOperations.deactivate_device_token(device_token)
                elif platform == "android":
                    if not self.fcm_service.is_configured:
                        continue
                    res = await self.fcm_service.send_notification(
                        device_token=device_token, title=title, body=body, data=data
                    )
                    if res:
                        android_sent += 1
                    else:
                        failed += 1
                        if getattr(res, "token_invalid", False):
                            PushNotificationOperations.deactivate_device_token(device_token)
            except Exception as e:
                failed += 1
                print(f"Error sending {platform} push to {device_token[:10]}...: {e}")

        return {
            "sent": ios_sent + android_sent,
            "ios_sent": ios_sent,
            "android_sent": android_sent,
            "failed": failed,
        }
    
    def start_workshop_notification_watcher(self):
        """Start watching for new workshop insertions and updates to send notifications."""
        import threading
        
        def workshop_notification_watcher():
            # Reconnect forever: a single Atlas failover or network blip used to end this thread
            # for the life of the process. Resume from the last seen event when possible.
            state = {"resume_token": None, "connected": False}
            backoff = 1
            while True:
                state["connected"] = False
                try:
                    watch_workshop_changes(state)
                except Exception as e:
                    if state["connected"]:
                        backoff = 1  # it was working; reconnect quickly
                    print(f"Workshop notification watcher error (reconnecting in {backoff}s): {e}")
                    if "resume" in str(e).lower() or "ChangeStreamHistoryLost" in type(e).__name__:
                        state["resume_token"] = None  # history gone: start fresh
                    time_module.sleep(backoff)
                    backoff = min(backoff * 2, 60)

        def watch_workshop_changes(state):
            client = get_mongo_client()
            db = client["discovery"]
            workshops_collection = db["workshops_v2"]
            
            # Watch for both insert and update operations
            pipeline = [
                {
                    "$match": {
                        "operationType": {"$in": ["insert", "update", "replace"]}
                    }
                }
            ]
            
            with workshops_collection.watch(pipeline=pipeline, full_document="updateLookup",
                                            resume_after=state["resume_token"]) as stream:
                state["connected"] = True
                for change in stream:
                    state["resume_token"] = stream.resume_token
                    try:
                        operation_type = change['operationType']
                        print(f"Workshop change detected: {operation_type}")
                            
                        # Get the full document
                        workshop = change.get('fullDocument')
                        if not workshop:
                            continue
                            
                        workshop_uuid = workshop.get('uuid')
                        if not workshop_uuid:
                            print(f"Workshop UUID not found, skipping")
                            continue
                            
                        # Extract artist IDs from the workshop
                        artist_ids = workshop.get('artist_id_list', []) or []
                        studio_id = workshop.get('studio_id')

                        # Determine notification type based on operation and changes
                        if operation_type == "insert":
                            already_notified_users = set()
                            # 1) Followed-artist alerts
                            for artist_id in artist_ids:
                                if artist_id and artist_id not in [None, "", "TBA", "tba", "N/A", "n/a"]:
                                    sent_users = asyncio.run(
                                        self.send_workshop_notifications(artist_id, workshop, "new_workshop")
                                    )
                                    if sent_users:
                                        already_notified_users.update(sent_users)
                            # 2) Followed-studio alerts (skipping users already pinged via artist follow)
                            if studio_id:
                                asyncio.run(
                                    self.send_studio_workshop_notifications(
                                        studio_id,
                                        workshop,
                                        exclude_user_ids=already_notified_users,
                                    )
                                )
                            
                        elif operation_type in ["update", "replace"]:
                            # Check if this is a significant change
                            has_changed, change_type = NotificationOperations.has_workshop_changed_significantly(workshop_uuid)
                                
                            if has_changed and change_type:
                                # Send update notifications
                                for artist_id in artist_ids:
                                    if artist_id and artist_id not in [None, "", "TBA", "tba", "N/A", "n/a"]:
                                        asyncio.run(self.send_workshop_notifications(artist_id, workshop, change_type))
                            
                    except Exception as e:
                        print(f"Error processing workshop change: {e}")
                        import traceback
                        traceback.print_exc()
        
        def reminder_notification_scheduler():
            """Periodically check for workshops that need 24-hour reminders."""
            import time as time_module
            from datetime import datetime, timedelta
            
            while True:
                try:
                    # Sleep for 1 hour between checks
                    time_module.sleep(3600)
                    
                    client = get_mongo_client()
                    
                    # Get all workshops happening in the next 24-48 hours
                    current_time = datetime.utcnow()
                    tomorrow = current_time + timedelta(days=1)
                    day_after = current_time + timedelta(days=2)
                    
                    # Find workshops in the reminder window
                    workshops = client["discovery"]["workshops_v2"].find({
                        "event_type": {"$nin": ["regulars"]},
                        "is_archived": {"$ne": True}
                    })
                    
                    for workshop in workshops:
                        workshop_uuid = workshop.get('uuid')
                        if not workshop_uuid:
                            continue
                        
                        artist_ids = workshop.get('artist_id_list', [])
                        if not artist_ids:
                            continue
                        
                        # Check each time detail
                        for time_detail in workshop.get('time_details', []):
                            try:
                                workshop_date = datetime(
                                    year=time_detail.get('year'),
                                    month=time_detail.get('month'),
                                    day=time_detail.get('day')
                                )
                                
                                # Check if in reminder window (24-48 hours)
                                if tomorrow <= workshop_date <= day_after:
                                    # Get all users who have notifications enabled for any artist in this workshop
                                    for artist_id in artist_ids:
                                        if artist_id and artist_id not in [None, "", "TBA", "tba", "N/A", "n/a"]:
                                            notified_users = ReactionOperations.get_notified_users_of_artist(artist_id)
                                            
                                            # Check each user if they need a reminder
                                            for user_id in notified_users:
                                                if NotificationOperations.should_send_reminder(workshop_uuid, user_id):
                                                    # Send reminder notification
                                                    asyncio.run(self.send_workshop_notifications(artist_id, workshop, "reminder_24h"))
                                                    break  # Only send one reminder per workshop
                            except Exception as e:
                                print(f"Error checking workshop for reminder: {e}")
                                continue
                    
                except Exception as e:
                    print(f"Error in reminder notification scheduler: {e}")
                    import traceback
                    traceback.print_exc()
        
        def weekend_digest_scheduler():
            """Send a city-scoped Weekend Digest push every Thursday evening (18:00–19:00 IST)."""
            ist = ZoneInfo("Asia/Kolkata")
            while True:
                try:
                    time_module.sleep(900)  # Check every 15 minutes
                    now_ist = datetime.now(ist)
                    # Thursday (weekday == 3) between 18:00 and 18:59 IST
                    if now_ist.weekday() == 3 and now_ist.hour == 18:
                        asyncio.run(self.send_weekend_digest())
                except Exception as e:
                    print(f"Error in weekend digest scheduler: {e}")

        # Start the watcher in a separate thread
        threading.Thread(target=workshop_notification_watcher, daemon=True).start()
        
        # Start the reminder scheduler in a separate thread
        threading.Thread(target=reminder_notification_scheduler, daemon=True).start()

        # Start the weekly Thursday evening Weekend Digest scheduler
        threading.Thread(target=weekend_digest_scheduler, daemon=True).start()
    
    async def send_workshop_notifications(self, artist_id: str, workshop_data: dict, notification_type: str = "new_workshop"):
        """Send push notifications to users with notifications enabled when a new workshop is added."""
        try:
            workshop_uuid = workshop_data.get('uuid', '')
            if not workshop_uuid:
                print(f"Workshop UUID not found, skipping notification")
                return
                
            # Get all users who have notifications enabled for the artist
            notified_user_ids = ReactionOperations.get_notified_users_of_artist(artist_id)
            
            if not notified_user_ids:
                print(f"No users with notifications enabled found for artist {artist_id}")
                return
            
            # Log recent notification statistics for this artist. (This used to call
            # get_recent_notification_stats(artist_id, days=7), which raised TypeError and was
            # swallowed below, so no workshop push was ever sent.)
            recent_stats = NotificationOperations.get_recent_artist_notification_stats(artist_id, days=7)
            print(f"📊 Notifications sent for artist {artist_id} in the last 7 days: "
                  f"{recent_stats.get('notifications_sent', 0)}")
            
            # Filter out users who have already received this specific notification
            users_to_notify = []
            for user_id in notified_user_ids:
                # Check if this specific workshop notification has been sent
                if not NotificationOperations.has_notification_been_sent(user_id, workshop_uuid, notification_type):
                    # For reminder notifications, always send regardless of recent notifications
                    # For other notifications, check if any notification for this artist has been sent in the last week
                    if notification_type == "reminder_24h":
                        users_to_notify.append(user_id)
                    elif not NotificationOperations.has_artist_notification_been_sent_recently(user_id, artist_id, days=7):
                        users_to_notify.append(user_id)
                    else:
                        print(f"Skipping notification for user {user_id} - already notified about artist {artist_id} within last 7 days")
                else:
                    print(f"Skipping notification for user {user_id} - already notified about workshop {workshop_uuid}")
            
            if not users_to_notify:
                print(f"All users have either been notified about workshop {workshop_uuid} or received artist {artist_id} notifications within the last week")
                return
            
            # Get device tokens for users to notify
            device_tokens = PushNotificationOperations.get_device_tokens(users_to_notify)
            
            if not device_tokens:
                print(f"No device tokens found for users to notify")
                return
            
            # Get artist name from database
            client = get_mongo_client()
            artist = client["discovery"]["artists_v2"].find_one({"artist_id": artist_id})
            artist_name = artist.get("artist_name", "Your favorite artist") if artist else "Your favorite artist"
            
            # Create notification content based on type
            from app.config.locations import get_city_name
            city_name = get_city_name(workshop_data.get("city"))
            if notification_type == "new_workshop":
                title = f"🎉 {artist_name} is back!"
                body = f"New workshop tickets are now available in {city_name}! Book ASAP before they run out! 💃"
            elif notification_type == "schedule_change":
                title = f"📅 Schedule Update: {artist_name}"
                body = f"The workshop schedule has been updated. Check the new timings!"
            elif notification_type == "price_drop":
                title = f"💰 Price Drop Alert: {artist_name}"
                body = f"Great news! The workshop price has been reduced. Book now!"
            elif notification_type == "reopened":
                title = f"🎟️ Tickets Available Again: {artist_name}"
                body = f"Previously sold-out workshop now has tickets available!"
            elif notification_type == "reminder_24h":
                title = f"⏰ Workshop Tomorrow: {artist_name}"
                body = f"Don't forget! Your workshop is tomorrow. Get ready to dance! 🕺"
            else:
                title = f"Update: {artist_name}"
                body = f"There's an update about the workshop. Check it out!"
            
            # Data for deep linking
            notification_data = {
                'artist_id': artist_id,
                'workshop_id': workshop_uuid,
                'type': notification_type
            }
            
            print(f"Sending {notification_type} notification to {len(users_to_notify)} users (filtered from {len(notified_user_ids)} total):")
            print(f"Title: {title}")
            print(f"Body: {body}")
            print(f"Workshop UUID: {workshop_uuid}")
            print(f"Artist ID: {artist_id}")
            
            # Send to iOS (APNs) and Android (FCM) with atomic multi-worker dedup
            success_count = 0
            total_sent = 0
            notified_ok_users = set()

            for token_data in device_tokens:
                device_token = token_data.get('device_token')
                user_id = token_data.get('user_id')
                platform = (token_data.get('platform') or 'ios').lower()
                if not device_token or not user_id:
                    continue

                dedup_key = f"ws:{notification_type}:{workshop_uuid}:{artist_id}:{user_id}:{platform}"
                if not NotificationOperations.claim_notification_slot(
                    dedup_key,
                    {"user_id": user_id, "workshop_uuid": workshop_uuid, "artist_id": artist_id, "type": notification_type},
                ):
                    continue

                try:
                    if platform == 'ios':
                        res = await self.apns_service.send_notification(
                            device_token=device_token,
                            title=title,
                            body=body,
                            data=notification_data,
                        )
                    elif platform == 'android':
                        if not self.fcm_service.is_configured:
                            NotificationOperations.release_notification_slot(dedup_key)
                            continue
                        res = await self.fcm_service.send_notification(
                            device_token=device_token,
                            title=title,
                            body=body,
                            data=notification_data,
                        )
                    else:
                        continue

                    total_sent += 1
                    if res:
                        success_count += 1
                        notified_ok_users.add(user_id)
                        NotificationOperations.record_notification_sent(
                            user_id=user_id,
                            workshop_uuid=workshop_uuid,
                            artist_id=artist_id,
                            notification_type=notification_type,
                            title=title,
                            body=body,
                            workshop=workshop_data,
                        )
                    elif getattr(res, "token_invalid", False):
                        PushNotificationOperations.deactivate_device_token(device_token)
                        print(f"Deactivated invalid {platform} device token: {device_token[:10]}...")
                    else:
                        NotificationOperations.release_notification_slot(dedup_key)
                except Exception as e:
                    NotificationOperations.release_notification_slot(dedup_key)
                    print(f"Error sending to {platform} device {device_token[:10]}...: {e}")
            
            print(f"✅ Notification sending complete: {success_count}/{total_sent} successful")
            print(f"📊 Filtered out {len(notified_user_ids) - len(users_to_notify)} users due to recent notifications")
            return notified_ok_users
            
        except Exception as e:
            print(f"❌ Error sending workshop notifications: {str(e)}")
            import traceback
            traceback.print_exc()
            return set()

    async def send_studio_workshop_notifications(
        self,
        studio_id: str,
        workshop_data: dict,
        exclude_user_ids: Optional[set] = None,
    ) -> Dict[str, int]:
        """Notify users who follow/subscribed to a studio when a new workshop is posted (24h cooldown per studio)."""
        try:
            workshop_uuid = workshop_data.get("uuid", "")
            if not studio_id or not workshop_uuid:
                return {"sent": 0, "failed": 0}

            followers = ReactionOperations.get_notified_users_of_studio(studio_id)
            if not followers:
                return {"sent": 0, "failed": 0}

            excluded = exclude_user_ids or set()
            eligible = [
                uid for uid in followers
                if uid not in excluded
                and not NotificationOperations.has_studio_notification_been_sent_recently(uid, studio_id, hours=24)
            ]
            if not eligible:
                return {"sent": 0, "failed": 0}

            tokens = PushNotificationOperations.get_device_tokens(eligible)
            if not tokens:
                return {"sent": 0, "failed": 0}

            client = get_mongo_client()
            studio_doc = client["discovery"]["studios"].find_one({"studio_id": studio_id}) or {}
            studio_name = studio_doc.get("studio_name") or studio_id
            song = (workshop_data.get("song") or "").strip()
            artist_by = (workshop_data.get("by") or "").strip()

            title = f"🔥 New class at {studio_name}"
            if song and artist_by:
                body = f"{song.title()} with {artist_by.title()} just dropped — tap to check slots & Early Bird pricing!"
            elif song:
                body = f"{song.title()} just dropped at {studio_name} — tap to view the lineup!"
            else:
                body = f"New workshop schedule is live at {studio_name}. Check slots before Early Bird sells out!"

            payload_data = {
                "type": "new_studio_workshop",
                "studio_id": studio_id,
                "workshop_id": workshop_uuid,
            }

            ist_day = datetime.now(ZoneInfo("Asia/Kolkata")).strftime("%Y-%m-%d")
            sent = 0
            failed = 0
            for tok in tokens:
                uid = tok.get("user_id")
                platform = (tok.get("platform") or "ios").lower()
                dedup_key = f"studio_new:{studio_id}:{uid}:{ist_day}:{platform}"
                if not NotificationOperations.claim_notification_slot(
                    dedup_key, {"user_id": uid, "studio_id": studio_id, "type": "new_studio_workshop"}
                ):
                    continue
                res = await self.send_push_to_tokens([tok], title, body, payload_data)
                if res["sent"] > 0:
                    sent += res["sent"]
                    NotificationOperations.record_generic_notification(
                        user_id=uid,
                        notification_type="new_studio_workshop",
                        title=title,
                        body=body,
                        extra={"studio_id": studio_id, "workshop_uuid": workshop_uuid},
                    )
                else:
                    failed += res["failed"]
                    NotificationOperations.release_notification_slot(dedup_key)

            print(f"✅ Studio alert ({studio_name}): sent={sent}, failed={failed}")
            return {"sent": sent, "failed": failed}
        except Exception as e:
            print(f"❌ Error sending studio notifications for {studio_id}: {e}")
            return {"sent": 0, "failed": 1}

    async def send_weekend_digest(
        self,
        city_filter: Optional[str] = None,
        target_user_ids: Optional[List[str]] = None,
        force: bool = False,
    ) -> Dict[str, Any]:
        """Send a city-aware Weekly Weekend Digest push highlighting Fri–Sun workshops."""
        from app.config.locations import DEFAULT_CITY, get_city_name, normalize_city_slug

        ist = ZoneInfo("Asia/Kolkata")
        now_ist = datetime.now(ist)
        today = now_ist.date()
        iso_year, iso_week, _ = today.isocalendar()
        week_key = f"{iso_year}-W{iso_week:02d}"

        # Compute upcoming Fri–Sun date window (today through coming Sunday, max 4 days ahead)
        days_until_sun = (6 - today.weekday()) % 7
        window_end = today + timedelta(days=max(days_until_sun, 3))

        client = get_mongo_client()
        disc = client["discovery"]

        # Load artist follower counts for highlighting top choreographers
        artist_docs = {
            a["artist_id"]: {
                "name": a.get("artist_name") or a["artist_id"],
                "followers": int(a.get("follower_count") or 0),
            }
            for a in disc["artists_v2"].find({}, {"artist_id": 1, "artist_name": 1, "follower_count": 1})
        }

        # Aggregate weekend workshops per city
        city_stats: Dict[str, Dict[str, Any]] = {}
        for ws in disc["workshops_v2"].find({"is_archived": {"$ne": True}}):
            c_slug = normalize_city_slug(ws.get("city")) or DEFAULT_CITY
            if city_filter and c_slug != normalize_city_slug(city_filter):
                continue
            in_weekend = False
            for td in ws.get("time_details") or []:
                try:
                    d = datetime(int(td["year"]), int(td["month"]), int(td["day"])).date()
                    if today <= d <= window_end and d.weekday() in (4, 5, 6):
                        in_weekend = True
                        break
                except Exception:
                    continue
            if not in_weekend:
                continue

            entry = city_stats.setdefault(c_slug, {"count": 0, "studios": set(), "artists": {}})
            entry["count"] += 1
            if ws.get("studio_id"):
                entry["studios"].add(ws["studio_id"])
            for aid in ws.get("artist_id_list") or []:
                info = artist_docs.get(aid)
                if info and aid not in entry["artists"]:
                    entry["artists"][aid] = info

        if not city_stats:
            return {"status": "no_weekend_workshops", "week_key": week_key, "sent": 0}

        # Pick active device tokens (all active users or specific target_user_ids)
        if target_user_ids:
            all_tokens = PushNotificationOperations.get_device_tokens(target_user_ids)
        else:
            all_tokens = PushNotificationOperations.get_all_active_device_tokens()

        if not all_tokens:
            return {"status": "no_active_tokens", "week_key": week_key, "sent": 0}

        # Map users to their preferred city if stored, defaulting to DEFAULT_CITY
        uids = list({t["user_id"] for t in all_tokens if t.get("user_id")})
        user_city_map: Dict[str, str] = {}
        try:
            from bson import ObjectId
            oids = [ObjectId(u) for u in uids if ObjectId.is_valid(u)]
            for udoc in client["dance_app"]["users"].find({"_id": {"$in": oids}}, {"city": 1, "preferred_city": 1}):
                raw_c = udoc.get("preferred_city") or udoc.get("city")
                norm_c = normalize_city_slug(raw_c)
                if norm_c and norm_c in city_stats:
                    user_city_map[str(udoc["_id"])] = norm_c
        except Exception:
            pass

        fallback_city = normalize_city_slug(city_filter) if city_filter else DEFAULT_CITY
        if fallback_city not in city_stats:
            fallback_city = next(iter(city_stats.keys()))

        sent_total = 0
        failed_total = 0
        skipped_total = 0

        for tok in all_tokens:
            uid = tok.get("user_id")
            platform = (tok.get("platform") or "ios").lower()
            if not uid:
                continue
            c_slug = normalize_city_slug(city_filter) if city_filter else user_city_map.get(uid, fallback_city)
            stats = city_stats.get(c_slug)
            if not stats:
                continue

            dedup_key = f"weekend_digest:{week_key}:{c_slug}:{uid}:{platform}"
            if not force and not NotificationOperations.claim_notification_slot(
                dedup_key, {"user_id": uid, "city": c_slug, "week_key": week_key, "type": "weekend_digest"}
            ):
                skipped_total += 1
                continue

            city_name = get_city_name(c_slug)
            top_artists = sorted(stats["artists"].values(), key=lambda x: x["followers"], reverse=True)
            names = [a["name"] for a in top_artists[:2]]
            ws_cnt = stats["count"]
            st_cnt = len(stats["studios"])

            title = f"🔥 This Weekend in {city_name}"
            if len(names) >= 2:
                body = f"{ws_cnt} dance workshops across {st_cnt} studios — featuring {names[0]}, {names[1]} & more!"
            elif len(names) == 1:
                body = f"{ws_cnt} dance workshops across {st_cnt} studios — featuring {names[0]} & more!"
            else:
                body = f"{ws_cnt} dance workshops across {st_cnt} studios this weekend. Tap to see the lineup!"

            payload_data = {
                "type": "weekend_digest",
                "city": c_slug,
                "week_key": week_key,
            }
            res = await self.send_push_to_tokens([tok], title, body, payload_data)
            if res["sent"] > 0:
                sent_total += res["sent"]
                NotificationOperations.record_generic_notification(
                    user_id=uid,
                    notification_type="weekend_digest",
                    title=title,
                    body=body,
                    extra={"city": c_slug, "week_key": week_key},
                )
            else:
                failed_total += res["failed"]
                if not force:
                    NotificationOperations.release_notification_slot(dedup_key)

        return {
            "status": "completed",
            "week_key": week_key,
            "cities": {k: {"workshops": v["count"], "studios": len(v["studios"])} for k, v in city_stats.items()},
            "sent": sent_total,
            "failed": failed_total,
            "skipped": skipped_total,
        }

    async def send_booking_notification(
        self,
        order_doc: dict,
        notification_type: str = "booking_confirmed",
    ) -> Dict[str, int]:
        """Send transactional push for 'booking_confirmed' or 'qr_pass_ready'."""
        try:
            order_id = order_doc.get("order_id")
            user_id = order_doc.get("user_id")
            if not order_id or not user_id:
                return {"sent": 0, "failed": 0}

            tokens = PushNotificationOperations.get_device_tokens([user_id])
            if not tokens:
                return {"sent": 0, "failed": 0}

            ws_details = order_doc.get("workshop_details") or {}
            title_raw = ws_details.get("title") or order_doc.get("bundle_name") or "your dance workshop"
            studio_raw = ws_details.get("studio_name") or ""
            where = f" at {studio_raw}" if studio_raw else ""

            if notification_type == "qr_pass_ready":
                title = "🎟️ Your Check-In QR Pass is Ready"
                body = f"Your QR pass for {title_raw}{where} is ready — tap to view it anytime."
            else:
                title = "✅ Booking Confirmed!"
                body = f"You're booked for {title_raw}{where}! We're generating your check-in QR pass now."

            payload_data = {
                "type": notification_type,
                "order_id": order_id,
            }

            sent = 0
            failed = 0
            for tok in tokens:
                platform = (tok.get("platform") or "ios").lower()
                dedup_key = f"order:{notification_type}:{order_id}:{user_id}:{platform}"
                if not NotificationOperations.claim_notification_slot(
                    dedup_key, {"user_id": user_id, "order_id": order_id, "type": notification_type}
                ):
                    continue
                res = await self.send_push_to_tokens([tok], title, body, payload_data)
                if res["sent"] > 0:
                    sent += res["sent"]
                    NotificationOperations.record_generic_notification(
                        user_id=user_id,
                        notification_type=notification_type,
                        title=title,
                        body=body,
                        extra={"order_id": order_id},
                    )
                else:
                    failed += res["failed"]
                    NotificationOperations.release_notification_slot(dedup_key)

            return {"sent": sent, "failed": failed}
        except Exception as e:
            print(f"❌ Error sending {notification_type} push for order {order_doc.get('order_id')}: {e}")
            return {"sent": 0, "failed": 1}

    def dispatch_booking_notification_background(self, order_doc: dict, notification_type: str) -> None:
        """Fire-and-forget helper safe to call from sync or async contexts."""
        def _runner():
            try:
                asyncio.run(self.send_booking_notification(order_doc, notification_type))
            except Exception as e:
                print(f"Background {notification_type} push error: {e}")

        threading.Thread(target=_runner, daemon=True).start()


# Global instances
notification_service = NotificationService()
apns_service = notification_service.apns_service


def start_workshop_notification_watcher():
    """Start the workshop notification watcher."""
    notification_service.start_workshop_notification_watcher()


async def send_workshop_notifications(artist_id: str, workshop_data: dict, notification_type: str = "new_workshop"):
    """Send workshop notifications."""
    await notification_service.send_workshop_notifications(artist_id, workshop_data, notification_type) 