"""Apply a gateway-confirmed payment result to an order.

Shared by the Razorpay callback (after its signature is verified) and the order-expiry
reconciliation (after Razorpay's API confirms the payment link's status). Never call this with a
status that came from an unverified source such as a raw query string.
"""

import logging
from datetime import datetime
from typing import Any, Dict, Optional

from app.database.orders import OrderOperations
from app.models.orders import OrderStatusEnum

logger = logging.getLogger(__name__)

# Razorpay payment-link statuses -> order statuses. "created" / "partially_paid" leave the order as is.
RAZORPAY_LINK_STATUS_TO_ORDER_STATUS = {
    "paid": OrderStatusEnum.PAID,
    "cancelled": OrderStatusEnum.CANCELLED,
    "expired": OrderStatusEnum.EXPIRED,
    "failed": OrderStatusEnum.FAILED,
}


def verify_payment_link_callback(
    payment_link_id: Optional[str],
    reference_id: Optional[str],
    link_status: Optional[str],
    payment_id: Optional[str],
    signature: Optional[str],
) -> bool:
    """True only if Razorpay signed these callback parameters with our key secret."""
    if not all([payment_link_id, reference_id, link_status, payment_id, signature]):
        return False
    try:
        from app.services.razorpay_service import get_razorpay_service

        client = get_razorpay_service().client
        return bool(client.utility.verify_payment_link_signature({
            "payment_link_id": payment_link_id,
            "payment_link_reference_id": reference_id,
            "payment_link_status": link_status,
            "razorpay_payment_id": payment_id,
            "razorpay_signature": signature,
        }))
    except Exception as e:  # SignatureVerificationError on mismatch
        logger.warning(f"Razorpay payment-link signature check failed for {reference_id}: {e}")
        return False


def apply_payment_result(
    order: Dict[str, Any],
    new_status: OrderStatusEnum,
    razorpay_payment_id: Optional[str] = None,
    gateway_status: Optional[str] = None,
    source: str = "razorpay_callback",
) -> bool:
    """Set the order's status from a confirmed gateway result and settle any reward redemption.

    Returns True if the order was updated. update_order_status refuses to move an order out of
    PAID, so late or replayed failure results cannot undo a payment.
    """
    order_id = order["order_id"]
    details = dict(order.get("payment_gateway_details") or {})
    if razorpay_payment_id:
        details["razorpay_payment_id"] = razorpay_payment_id
    if gateway_status:
        details["webhook_status"] = gateway_status
    details["status_source"] = source
    details["status_confirmed_at"] = datetime.utcnow().isoformat()

    updated = OrderOperations.update_order_status(
        order_id=order_id, status=new_status, additional_data={"payment_gateway_details": details}
    )
    if not updated:
        logger.info(f"Order {order_id}: status {new_status.value} from {source} not applied (unchanged or already paid)")
        return False
    logger.info(f"Order {order_id}: status set to {new_status.value} from {source}")

    rewards_redeemed = order.get("rewards_redeemed") or 0
    if rewards_redeemed > 0:
        from app.database.rewards import RewardOperations

        try:
            if new_status == OrderStatusEnum.PAID:
                if not RewardOperations.complete_pending_redemption(order_id):
                    logger.warning(f"Order {order_id}: failed to complete pending redemption of ₹{rewards_redeemed}")
            elif new_status in (OrderStatusEnum.CANCELLED, OrderStatusEnum.FAILED):
                if not RewardOperations.rollback_pending_redemption(order_id):
                    logger.warning(f"Order {order_id}: failed to roll back pending redemption of ₹{rewards_redeemed}")
        except Exception as e:
            logger.error(f"Order {order_id}: error settling reward redemption: {e}")

    if new_status == OrderStatusEnum.PAID:
        try:
            from app.services.notifications import notification_service

            notification_service.dispatch_booking_notification_background(
                order, "booking_confirmed"
            )
        except Exception as e:
            logger.warning(f"Order {order_id}: failed to dispatch booking_confirmed push: {e}")
    return True
