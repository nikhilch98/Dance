"""Notification API routes."""

from typing import Optional

from fastapi import APIRouter, Body, Depends, HTTPException, status
from pydantic import BaseModel

from app.database.notifications import PushNotificationOperations
from app.models.auth import DeviceTokenRequest
from app.services.auth import verify_admin_user, verify_token
from app.services.notifications import notification_service
from utils.utils import get_mongo_client

router = APIRouter()


class UnregisterDeviceTokenRequest(BaseModel):
    device_token: str


class WeekendDigestTriggerRequest(BaseModel):
    city: Optional[str] = None
    force: bool = False


@router.post("/notifications/register-token")
async def register_device_token(
    token_data: DeviceTokenRequest,
    user_id: str = Depends(verify_token)
):
    """Register device token for push notifications."""
    success = PushNotificationOperations.register_device_token(
        user_id=user_id,
        device_token=token_data.device_token,
        platform=token_data.platform
    )
    
    if not success:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to register device token"
        )
    
    return {"message": "Device token registered successfully"}


@router.delete("/notifications/unregister-token")
async def unregister_device_token(
    payload: UnregisterDeviceTokenRequest = Body(...),
    user_id: str = Depends(verify_token),
):
    """Deactivate a device token when a user logs out or deletes their account."""
    PushNotificationOperations.deactivate_device_token(payload.device_token)
    return {"message": "Device token unregistered successfully"}


@router.get("/notifications/status")
async def get_notification_status(admin_user_id: str = Depends(verify_admin_user)):
    """Admin status check for APNs, FCM HTTP v1, and active device token counts."""
    client = get_mongo_client()
    coll = client["dance_app"]["device_tokens"]
    ios_count = coll.count_documents({"platform": "ios", "is_active": True})
    android_count = coll.count_documents({"platform": "android", "is_active": True})

    apns = notification_service.apns_service
    fcm = notification_service.fcm_service
    return {
        "apns": {
            "configured": bool(apns.auth_key_id and apns.team_id and apns._private_key),
            "use_sandbox": "sandbox" in (apns.base_url or ""),
            "bundle_id": apns.bundle_id,
            "active_tokens": ios_count,
        },
        "fcm": {
            "configured": fcm.is_configured(),
            "project_id": fcm.project_id or None,
            "active_tokens": android_count,
        },
    }


@router.post("/notifications/admin/send-weekend-digest")
async def trigger_weekend_digest(
    payload: WeekendDigestTriggerRequest = Body(default_factory=WeekendDigestTriggerRequest),
    admin_user_id: str = Depends(verify_admin_user),
):
    """Admin trigger to send the weekly weekend workshop digest immediately."""
    result = await notification_service.send_weekend_digest(
        city_filter=payload.city,
        force=payload.force,
    )
    return result



 