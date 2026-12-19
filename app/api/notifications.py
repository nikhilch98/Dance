"""Notification API routes."""

from fastapi import APIRouter, Body, Depends, HTTPException, status
from pydantic import BaseModel

from app.database.notifications import PushNotificationOperations
from app.models.auth import DeviceTokenRequest
from app.services.auth import verify_token

router = APIRouter()


class UnregisterDeviceTokenRequest(BaseModel):
    device_token: str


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


 