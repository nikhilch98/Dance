"""Razorpay webhook and callback API routes."""

import logging
from typing import Optional
from urllib.parse import quote

from fastapi import APIRouter, Query, Request
from fastapi.responses import RedirectResponse

from app.database.orders import OrderOperations, WebhookOperations
from app.models.orders import OrderStatusEnum, WebhookResponse
from app.services.payment_status import (
    RAZORPAY_LINK_STATUS_TO_ORDER_STATUS,
    apply_payment_result,
    verify_payment_link_callback,
)

logger = logging.getLogger(__name__)
router = APIRouter()


def map_razorpay_status_to_order_status(razorpay_status: str) -> Optional[OrderStatusEnum]:
    """Map a Razorpay payment-link status to an order status (None = leave the order as is)."""
    return RAZORPAY_LINK_STATUS_TO_ORDER_STATUS.get((razorpay_status or "").lower())


def _order_status_redirect(order_id: str) -> RedirectResponse:
    url = f"https://nachna.com/order/status?order_id={quote(order_id, safe='')}"
    logger.info(f"Redirecting to order status page: {url}")
    return RedirectResponse(url=url, status_code=302)


@router.get("/webhook", response_model=WebhookResponse)
async def razorpay_webhook(
    request: Request,
    razorpay_payment_id: Optional[str] = Query(None),
    razorpay_payment_link_id: Optional[str] = Query(None),
    razorpay_payment_link_reference_id: Optional[str] = Query(None),
    razorpay_payment_link_status: Optional[str] = Query(None),
    razorpay_signature: Optional[str] = Query(None)
):
    """Handle the Razorpay payment-link callback (the customer's browser is redirected here).

    The query string is attacker-controllable, so nothing in it is trusted until Razorpay's
    signature over (link id | reference id | status | payment id) verifies with our key secret,
    and the payment link is the one stored on the order. Only then is the order updated.

    Query Parameters:
    - razorpay_payment_id: Razorpay payment ID
    - razorpay_payment_link_id: Razorpay payment link ID
    - razorpay_payment_link_reference_id: Our order ID
    - razorpay_payment_link_status: Payment status from Razorpay
    - razorpay_signature: Razorpay's HMAC-SHA256 signature of the parameters above
    """
    reference_id = razorpay_payment_link_reference_id
    link_status = (razorpay_payment_link_status or "").lower()
    logger.info(f"Received Razorpay callback: payment_id={razorpay_payment_id}, link_id={razorpay_payment_link_id}, "
                f"reference_id={reference_id}, status={razorpay_payment_link_status}")

    order_updated = False
    processing_error = None
    webhook_id = None
    try:
        # Audit log (query string only - request headers can carry cookies/tokens)
        webhook_id = WebhookOperations.log_webhook(
            razorpay_payment_id=razorpay_payment_id,
            razorpay_payment_link_id=razorpay_payment_link_id,
            razorpay_payment_link_reference_id=reference_id,
            razorpay_payment_link_status=razorpay_payment_link_status,
            razorpay_signature=razorpay_signature,
            raw_webhook_data={
                "query_params": dict(request.query_params),
                "method": request.method,
                "url": str(request.url),
                "timestamp": str(request.headers.get("date", "")),
            },
        )

        if not reference_id or not link_status:
            processing_error = "Missing required webhook parameters"
        elif not verify_payment_link_callback(
            razorpay_payment_link_id, reference_id, razorpay_payment_link_status, razorpay_payment_id, razorpay_signature
        ):
            processing_error = "Invalid or missing Razorpay signature; order not changed"
        else:
            order = OrderOperations.get_order_by_id(reference_id)
            new_status = map_razorpay_status_to_order_status(link_status)
            if not order:
                processing_error = f"Order not found with reference_id: {reference_id}"
            elif order.get("payment_link_id") != razorpay_payment_link_id:
                processing_error = (f"Payment link {razorpay_payment_link_id} does not belong to order {reference_id} "
                                    f"(stored link: {order.get('payment_link_id')})")
            elif new_status is None:
                processing_error = f"Payment link status '{link_status}' does not change the order"
            else:
                order_updated = apply_payment_result(
                    order, new_status, razorpay_payment_id=razorpay_payment_id,
                    gateway_status=link_status, source="razorpay_callback",
                )
    except Exception as e:
        processing_error = f"Error processing webhook: {e}"
        logger.error(processing_error)

    if processing_error:
        logger.warning(f"Razorpay callback for {reference_id}: {processing_error}")
    if webhook_id:
        try:
            WebhookOperations.update_webhook_processing_status(
                webhook_id=webhook_id, processed=True, order_updated=order_updated, processing_error=processing_error
            )
        except Exception as e:
            logger.error(f"Failed to record webhook processing status for {webhook_id}: {e}")

    # Send the customer to the order status page, which shows the order's real (stored) status.
    if reference_id and (order_updated or link_status in ("paid", "completed")):
        return _order_status_redirect(reference_id)

    message = "Webhook processed successfully" + (f" with warnings: {processing_error}" if processing_error else "")
    return WebhookResponse(success=True, message=message, order_updated=order_updated)
