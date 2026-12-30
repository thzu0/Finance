import os
import tempfile
from datetime import datetime, timedelta, timezone

os.environ.setdefault("DATABASE_PATH", tempfile.mktemp(suffix=".sqlite"))
os.environ.setdefault("BILLING_TOKEN_ENCRYPTION_KEY", "MDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDA=")

import pytest
from cryptography.fernet import Fernet

from app.main import (
    InvalidReceipt,
    ProviderUnavailable,
    normalize_subscription_response,
    save_verified_purchase,
    _entitlement_payload,
    _expire_purchase,
    _token_hash,
    VerifiedSubscription,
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



def test_verified_purchase_is_persisted_and_can_be_restored_to_another_install(
    tmp_path, monkeypatch
):
    from app import main

    monkeypatch.setattr(main, "DATABASE_PATH", tmp_path / "billing.sqlite")
    monkeypatch.setenv(
        "BILLING_TOKEN_ENCRYPTION_KEY",
        Fernet.generate_key().decode("ascii"),
    )
    main.init_database()

    token = "test-purchase-token-0123456789"
    expiry = utcnow() + timedelta(days=30)
    verified = VerifiedSubscription(
        store="bazaar",
        product_id="noxa_plus_monthly",
        purchase_time=utcnow(),
        expires_at=expiry,
        auto_renewing=True,
    )

    save_verified_purchase("a" * 64, token, verified)
    assert _entitlement_payload("a" * 64)["hasPlus"] is True

    # The same store-verified token can be attached to a second installation
    # after the store has returned it through the account's restore flow.
    save_verified_purchase("b" * 64, token, verified)
    restored = _entitlement_payload("b" * 64)
    assert restored["hasPlus"] is True
    assert restored["productId"] == "noxa_plus_monthly"
    assert restored["autoRenewing"] is True
    assert restored["expiresAt"] is not None


def test_expiring_a_purchase_removes_paid_entitlement(tmp_path, monkeypatch):
    from app import main

    monkeypatch.setattr(main, "DATABASE_PATH", tmp_path / "billing.sqlite")
    monkeypatch.setenv(
        "BILLING_TOKEN_ENCRYPTION_KEY",
        Fernet.generate_key().decode("ascii"),
    )
    main.init_database()

    token = "test-purchase-token-expiring-0123"
    verified = VerifiedSubscription(
        store="bazaar",
        product_id="noxa_plus_yearly",
        purchase_time=utcnow(),
        expires_at=utcnow() + timedelta(days=365),
        auto_renewing=False,
    )
    installation = "c" * 64
    save_verified_purchase(installation, token, verified)
    assert _entitlement_payload(installation)["hasPlus"] is True

    _expire_purchase(_token_hash(token))
    expired = _entitlement_payload(installation)
    assert expired["hasPlus"] is False
    assert expired["expiresAt"] is None
