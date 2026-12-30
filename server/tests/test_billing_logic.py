import os
import tempfile
from datetime import datetime, timedelta, timezone

os.environ.setdefault("DATABASE_PATH", tempfile.mktemp(suffix=".sqlite"))
os.environ.setdefault("BILLING_TOKEN_ENCRYPTION_KEY", "MDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDA=")

import pytest

from app.main import (
    InvalidReceipt,
    ProviderUnavailable,
    normalize_subscription_response,
    utcnow,
)


def test_normalizes_active_bazaar_subscription_expiry():
    expiry = int((utcnow() + timedelta(days=30)).timestamp() * 1000)
    payload = {
        "purchaseState": 0,
        "validUntilTimestampMsec": expiry,
        "autoRenewing": True,
        "initiationTimestampMsec": int(utcnow().timestamp() * 1000),
    }

    result = normalize_subscription_response("bazaar", "noxa_plus_monthly", payload)

    assert result.auto_renewing is True
    assert result.expires_at > utcnow()


def test_supports_a_store_specific_expiry_field():
    expiry = int((utcnow() + timedelta(days=30)).timestamp() * 1000)
    result = normalize_subscription_response(
        "myket",
        "noxa_plus_monthly",
        {"purchaseState": 0, "myketSubscriptionExpiry": expiry},
        expiry_field="myketSubscriptionExpiry",
    )

    assert result.expires_at > utcnow()


def test_rejects_non_completed_purchase():
    with pytest.raises(InvalidReceipt):
        normalize_subscription_response(
            "bazaar",
            "noxa_plus_monthly",
            {"purchaseState": 1},
        )


def test_fails_closed_when_store_does_not_return_expiry():
    with pytest.raises(ProviderUnavailable):
        normalize_subscription_response(
            "myket",
            "noxa_plus_monthly",
            {"purchaseState": 0, "purchaseTime": 1700000000000},
        )


def test_rejects_expired_subscription():
    expiry = int((utcnow() - timedelta(seconds=1)).timestamp() * 1000)

    with pytest.raises(InvalidReceipt):
        normalize_subscription_response(
            "bazaar",
            "noxa_plus_monthly",
            {
                "purchaseState": 0,
                "validUntilTimestampMsec": expiry,
            },
        )
