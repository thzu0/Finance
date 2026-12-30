"""Noxa Plus receipt verification API.

The client never grants a paid entitlement. Store tokens are verified here and
stored encrypted; an installation receives access only while the store-reported
expiry is in the future.
"""
from __future__ import annotations

import hashlib
import json
import logging
import os
import re
import sqlite3
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Literal

from cryptography.fernet import Fernet, InvalidToken
from fastapi import FastAPI, Header, HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field

logger = logging.getLogger("noxa.billing")
logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"))

BAZAAR_BASE_URL = "https://pardakht.cafebazaar.ir"
MYKET_BASE_URL = "https://developer.myket.ir"
PACKAGE_NAME = os.getenv("ANDROID_PACKAGE_NAME", "com.example.finance").strip()
DATABASE_PATH = Path(os.getenv("DATABASE_PATH", "/data/noxa_billing.sqlite"))
ALLOWED_PRODUCTS = {
    "noxa_plus_monthly": 30,
    "noxa_plus_yearly": 365,
}
HTTP_TIMEOUT = float(os.getenv("STORE_HTTP_TIMEOUT_SECONDS", "12"))

_token_cache: tuple[str, float] | None = None
_token_lock = threading.Lock()
_rate_lock = threading.Lock()
_rate_hits: dict[str, list[float]] = {}


class InvalidReceipt(Exception):
    """The store says a receipt is invalid, cancelled, or expired."""


class ProviderUnavailable(Exception):
    """Verification could not safely complete; do not grant new access."""


class VerifiedSubscription(BaseModel):
    store: Literal["bazaar", "myket"]
    product_id: str
    purchase_time: datetime | None
    expires_at: datetime
    auto_renewing: bool


class PurchaseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    store: Literal["bazaar", "myket"]
    productId: str = Field(min_length=1, max_length=128)
    purchaseToken: str = Field(min_length=8, max_length=4096)


class RestoreInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    purchases: list[PurchaseInput] = Field(max_length=20)


app = FastAPI(
    title="Noxa Plus Billing API",
    version="1.0.0",
    docs_url=None,
    redoc_url=None,
)


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def to_iso(value: datetime) -> str:
    return value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def _parse_millis(value: object) -> datetime | None:
    try:
        milliseconds = int(value)  # type: ignore[arg-type]
        if milliseconds <= 0:
            return None
        return datetime.fromtimestamp(milliseconds / 1000, tz=timezone.utc)
    except (TypeError, ValueError, OverflowError, OSError):
        return None


def normalize_subscription_response(
    store: Literal["bazaar", "myket"],
    product_id: str,
    payload: dict,
    *,
    expiry_field: str = "validUntilTimestampMsec",
) -> VerifiedSubscription:
    """Normalise store JSON and fail closed when no verifiable expiry exists."""
    data = payload.get("data") if isinstance(payload.get("data"), dict) else payload

    if data.get("purchaseState") != 0:
        raise InvalidReceipt("The store did not report a completed purchase.")

    expiry = (
        _parse_millis(data.get(expiry_field))
        or _parse_millis(data.get("validUntilTimestampMsec"))
        or _parse_millis(data.get("expiryTimeMillis"))
    )
    if expiry is None:
        raise ProviderUnavailable(
            "The store response did not contain a subscription expiry timestamp."
        )
    if expiry <= utcnow():
        raise InvalidReceipt("The store reports that this subscription has expired.")

    purchase_time = (
        _parse_millis(data.get("initiationTimestampMsec"))
        or _parse_millis(data.get("purchaseTime"))
        or _parse_millis(data.get("purchaseTimeMillis"))
    )

    return VerifiedSubscription(
        store=store,
        product_id=product_id,
        purchase_time=purchase_time,
        expires_at=expiry,
        auto_renewing=bool(data.get("autoRenewing", False)),
    )


def _read_json_response(
    request: urllib.request.Request,
    *,
    invalid_statuses: tuple[int, ...] = (400, 404, 410),
) -> dict:
    try:
        with urllib.request.urlopen(request, timeout=HTTP_TIMEOUT) as response:
            value = json.loads(response.read().decode("utf-8"))
        if not isinstance(value, dict):
            raise ProviderUnavailable("The store returned an unexpected response.")
        return value
    except urllib.error.HTTPError as error:
        # Never include the purchase token or full provider URL in logs/errors.
        if error.code in invalid_statuses:
            raise InvalidReceipt("The store rejected this purchase token.") from error
        raise ProviderUnavailable(
            f"The store verification service returned HTTP {error.code}."
        ) from error
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError) as error:
        raise ProviderUnavailable("Could not reach the store verification service.") from error


def _bazaar_access_token() -> str:
    global _token_cache
    static_token = os.getenv("BAZAAR_ACCESS_TOKEN", "").strip()
    if static_token:
        return static_token

    client_id = os.getenv("BAZAAR_CLIENT_ID", "").strip()
    client_secret = os.getenv("BAZAAR_CLIENT_SECRET", "").strip()
    refresh_token = os.getenv("BAZAAR_REFRESH_TOKEN", "").strip()
    if not (client_id and client_secret and refresh_token):
        raise ProviderUnavailable(
            "Cafe Bazaar OAuth credentials are not configured on the server."
        )

    with _token_lock:
        now = time.monotonic()
        if _token_cache is not None and _token_cache[1] > now + 30:
            return _token_cache[0]

        body = urllib.parse.urlencode({
            "grant_type": "refresh_token",
            "client_id": client_id,
            "client_secret": client_secret,
            "refresh_token": refresh_token,
        }).encode("utf-8")
        request = urllib.request.Request(
            f"{BAZAAR_BASE_URL}/devapi/v2/auth/token/",
            data=body,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
            method="POST",
        )
        payload = _read_json_response(request, invalid_statuses=())
        access_token = str(payload.get("access_token", "")).strip()
        if not access_token:
            raise ProviderUnavailable("Cafe Bazaar did not return an access token.")
        expires_in = int(payload.get("expires_in", 3600))
        _token_cache = (access_token, now + max(60, expires_in))
        return access_token


def verify_bazaar_subscription(
    product_id: str,
    purchase_token: str,
) -> VerifiedSubscription:
    token = _bazaar_access_token()
    package = urllib.parse.quote(PACKAGE_NAME, safe="")
    sku = urllib.parse.quote(product_id, safe="")
    purchase = urllib.parse.quote(purchase_token, safe="")
    query = urllib.parse.urlencode({"access_token": token})
    url = (
        f"{BAZAAR_BASE_URL}/devapi/v2/api/applications/{package}"
        f"/subscriptions/{sku}/purchases/{purchase}/?{query}"
    )
    payload = _read_json_response(urllib.request.Request(url, method="GET"))
    return normalize_subscription_response("bazaar", product_id, payload)


def verify_myket_subscription(
    product_id: str,
    purchase_token: str,
) -> VerifiedSubscription:
    access_token = os.getenv("MYKET_ACCESS_TOKEN", "").strip()
    if not access_token:
        raise ProviderUnavailable("Myket access token is not configured on the server.")

    # Current public Myket S2S documentation covers in-app product validation,
    # but does not publish a subscription-expiry endpoint. Keep this explicit
    # adapter disabled unless the exact subscription URL is confirmed with
    # Myket and configured by the developer.
    template = os.getenv("MYKET_SUBSCRIPTION_VERIFY_URL_TEMPLATE", "").strip()
    if not template:
        raise ProviderUnavailable(
            "Myket subscription S2S endpoint is not configured. Confirm the "
            "subscription verification URL with Myket before enabling this store."
        )

    try:
        url = template.format(
            package=urllib.parse.quote(PACKAGE_NAME, safe=""),
            sku=urllib.parse.quote(product_id, safe=""),
            token=urllib.parse.quote(purchase_token, safe=""),
        )
    except (KeyError, ValueError) as error:
        raise ProviderUnavailable(
            "MYKET_SUBSCRIPTION_VERIFY_URL_TEMPLATE is malformed."
        ) from error

    if not url.startswith("https://"):
        raise ProviderUnavailable("Myket verification endpoint must use HTTPS.")

    method = os.getenv("MYKET_SUBSCRIPTION_VERIFY_METHOD", "POST").strip().upper()
    if method not in {"GET", "POST"}:
        raise ProviderUnavailable(
            "MYKET_SUBSCRIPTION_VERIFY_METHOD must be GET or POST."
        )

    headers = {
        "X-Access-Token": access_token,
        "Accept": "application/json",
    }
    body = None
    if method == "POST":
        headers["Content-Type"] = "application/json"
        body = json.dumps({"tokenId": purchase_token}).encode("utf-8")

    request = urllib.request.Request(
        url,
        data=body,
        headers=headers,
        method=method,
    )
    payload = _read_json_response(request)
    expiry_field = os.getenv(
        "MYKET_SUBSCRIPTION_EXPIRY_FIELD",
        "validUntilTimestampMsec",
    ).strip()
    if not expiry_field:
        raise ProviderUnavailable(
            "MYKET_SUBSCRIPTION_EXPIRY_FIELD cannot be empty."
        )
    return normalize_subscription_response(
        "myket",
        product_id,
        payload,
        expiry_field=expiry_field,
    )


def verify_store_subscription(
    store: Literal["bazaar", "myket"],
    product_id: str,
    purchase_token: str,
) -> VerifiedSubscription:
    if product_id not in ALLOWED_PRODUCTS:
        raise InvalidReceipt("Unknown Noxa Plus product.")
    if store == "bazaar":
        return verify_bazaar_subscription(product_id, purchase_token)
    return verify_myket_subscription(product_id, purchase_token)


def _fernet() -> Fernet:
    key = os.getenv("BILLING_TOKEN_ENCRYPTION_KEY", "").strip()
    if not key:
        raise ProviderUnavailable(
            "BILLING_TOKEN_ENCRYPTION_KEY must be configured on the server."
        )
    try:
        return Fernet(key.encode("ascii"))
    except (ValueError, UnicodeEncodeError) as error:
        raise ProviderUnavailable(
            "BILLING_TOKEN_ENCRYPTION_KEY is invalid."
        ) from error


def _connect() -> sqlite3.Connection:
    DATABASE_PATH.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(DATABASE_PATH, timeout=20)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA foreign_keys = ON")
    connection.execute("PRAGMA journal_mode = WAL")
    return connection


def init_database() -> None:
    with closing(_connect()) as connection:
        connection.executescript(
            """
            CREATE TABLE IF NOT EXISTS purchase_records (
                token_hash TEXT PRIMARY KEY,
                store TEXT NOT NULL,
                product_id TEXT NOT NULL,
                encrypted_token TEXT NOT NULL,
                purchase_time TEXT,
                expires_at TEXT NOT NULL,
                auto_renewing INTEGER NOT NULL DEFAULT 0,
                verified_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS purchase_claims (
                installation_id TEXT NOT NULL,
                token_hash TEXT NOT NULL REFERENCES purchase_records(token_hash)
                    ON DELETE CASCADE,
                claimed_at TEXT NOT NULL,
                PRIMARY KEY (installation_id, token_hash)
            );

            CREATE INDEX IF NOT EXISTS idx_purchase_claims_installation
                ON purchase_claims(installation_id);

            CREATE INDEX IF NOT EXISTS idx_purchase_expiry
                ON purchase_records(expires_at);
            """
        )


@app.on_event("startup")
def startup() -> None:
    init_database()


def _validate_installation_id(value: str | None) -> str:
    if value is None or re.fullmatch(r"[a-f0-9]{64}", value) is None:
        raise HTTPException(
            status_code=400,
            detail="X-Installation-Id must be a 64-character hexadecimal ID.",
        )
    return value


def _rate_limit(installation_id: str, limit: int = 50) -> None:
    now = time.monotonic()
    with _rate_lock:
        hits = [value for value in _rate_hits.get(installation_id, []) if now - value < 60]
        if len(hits) >= limit:
            raise HTTPException(status_code=429, detail="Too many billing requests.")
        hits.append(now)
        _rate_hits[installation_id] = hits


def _token_hash(purchase_token: str) -> str:
    return hashlib.sha256(purchase_token.encode("utf-8")).hexdigest()


def save_verified_purchase(
    installation_id: str,
    purchase_token: str,
    verified: VerifiedSubscription,
) -> None:
    token_hash = _token_hash(purchase_token)
    encrypted_token = _fernet().encrypt(purchase_token.encode("utf-8")).decode("ascii")
    now = to_iso(utcnow())

    with closing(_connect()) as connection:
        connection.execute("BEGIN IMMEDIATE")
        existing = connection.execute(
            "SELECT store, product_id FROM purchase_records WHERE token_hash = ?",
            (token_hash,),
        ).fetchone()
        if existing and (
            existing["store"] != verified.store
            or existing["product_id"] != verified.product_id
        ):
            connection.rollback()
            raise HTTPException(
                status_code=409,
                detail="Purchase token is already associated with a different store product.",
            )

        connection.execute(
            """
            INSERT INTO purchase_records (
                token_hash, store, product_id, encrypted_token,
                purchase_time, expires_at, auto_renewing, verified_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(token_hash) DO UPDATE SET
                encrypted_token = excluded.encrypted_token,
                purchase_time = excluded.purchase_time,
                expires_at = excluded.expires_at,
                auto_renewing = excluded.auto_renewing,
                verified_at = excluded.verified_at
            """,
            (
                token_hash,
                verified.store,
                verified.product_id,
                encrypted_token,
                to_iso(verified.purchase_time) if verified.purchase_time else None,
                to_iso(verified.expires_at),
                1 if verified.auto_renewing else 0,
                now,
            ),
        )
        connection.execute(
            """
            INSERT OR IGNORE INTO purchase_claims
                (installation_id, token_hash, claimed_at)
            VALUES (?, ?, ?)
            """,
            (installation_id, token_hash, now),
        )
        connection.commit()


def _claimed_records(installation_id: str) -> list[sqlite3.Row]:
    with closing(_connect()) as connection:
        rows = connection.execute(
            """
            SELECT p.*
            FROM purchase_records p
            INNER JOIN purchase_claims c ON c.token_hash = p.token_hash
            WHERE c.installation_id = ?
            ORDER BY p.expires_at DESC
            """,
            (installation_id,),
        ).fetchall()
    return rows


def _expire_purchase(token_hash: str) -> None:
    now = to_iso(utcnow())
    with closing(_connect()) as connection:
        connection.execute(
            """
            UPDATE purchase_records
            SET expires_at = ?, auto_renewing = 0, verified_at = ?
            WHERE token_hash = ?
            """,
            (now, now, token_hash),
        )
        connection.commit()


def _entitlement_payload(installation_id: str) -> dict:
    now = to_iso(utcnow())
    with closing(_connect()) as connection:
        record = connection.execute(
            """
            SELECT p.store, p.product_id, p.expires_at, p.auto_renewing,
                   p.verified_at
            FROM purchase_records p
            INNER JOIN purchase_claims c ON c.token_hash = p.token_hash
            WHERE c.installation_id = ? AND p.expires_at > ?
            ORDER BY p.expires_at DESC
            LIMIT 1
            """,
            (installation_id, now),
        ).fetchone()

    if record is None:
        return {
            "hasPlus": False,
            "productId": None,
            "store": None,
            "expiresAt": None,
            "autoRenewing": False,
            "checkedAt": now,
        }

    return {
        "hasPlus": True,
        "productId": record["product_id"],
        "store": record["store"],
        "expiresAt": record["expires_at"],
        "autoRenewing": bool(record["auto_renewing"]),
        "checkedAt": record["verified_at"],
    }


def _map_provider_error(error: Exception) -> HTTPException:
    if isinstance(error, InvalidReceipt):
        return HTTPException(status_code=402, detail="The store rejected this purchase.")
    logger.warning("Store verification unavailable: %s", str(error))
    return HTTPException(status_code=503, detail="Store verification is temporarily unavailable.")


def _verify_and_save(
    installation_id: str,
    purchase: PurchaseInput,
) -> VerifiedSubscription:
    try:
        verified = verify_store_subscription(
            purchase.store,
            purchase.productId,
            purchase.purchaseToken,
        )
        save_verified_purchase(
            installation_id,
            purchase.purchaseToken,
            verified,
        )
        return verified
    except HTTPException:
        raise
    except (InvalidReceipt, ProviderUnavailable) as error:
        raise _map_provider_error(error) from error


@app.get("/healthz")
def health() -> dict:
    return {"ok": True}


@app.get("/v1/billing/capabilities")
def billing_capabilities() -> dict:
    # Do not open a checkout sheet unless the server can persist tokens safely
    # and is configured for the production package registered in the stores.
    try:
        _fernet()
        encryption_ready = True
    except ProviderUnavailable:
        encryption_ready = False

    package_ready = bool(
        PACKAGE_NAME and PACKAGE_NAME != "com.example.finance"
    )
    bazaar_credentials = bool(
        os.getenv("BAZAAR_ACCESS_TOKEN", "").strip()
        or (
            os.getenv("BAZAAR_CLIENT_ID", "").strip()
            and os.getenv("BAZAAR_CLIENT_SECRET", "").strip()
            and os.getenv("BAZAAR_REFRESH_TOKEN", "").strip()
        )
    )
    myket_method = os.getenv(
        "MYKET_SUBSCRIPTION_VERIFY_METHOD",
        "POST",
    ).strip().upper()
    myket_credentials = bool(
        os.getenv("MYKET_ACCESS_TOKEN", "").strip()
        and os.getenv("MYKET_SUBSCRIPTION_VERIFY_URL_TEMPLATE", "").strip()
        and myket_method in {"GET", "POST"}
        and os.getenv(
            "MYKET_SUBSCRIPTION_EXPIRY_FIELD",
            "validUntilTimestampMsec",
        ).strip()
    )
    return {
        "bazaarSubscriptions": encryption_ready and package_ready and bazaar_credentials,
        "myketSubscriptions": encryption_ready and package_ready and myket_credentials,
    }


@app.get("/v1/billing/entitlement")
def get_entitlement(
    installation_header: str | None = Header(default=None, alias="X-Installation-Id"),
) -> dict:
    installation_id = _validate_installation_id(installation_header)
    _rate_limit(installation_id)
    return _entitlement_payload(installation_id)


@app.post("/v1/billing/verify")
def verify_purchase(
    purchase: PurchaseInput,
    installation_header: str | None = Header(default=None, alias="X-Installation-Id"),
) -> dict:
    installation_id = _validate_installation_id(installation_header)
    _rate_limit(installation_id)
    _verify_and_save(installation_id, purchase)
    return _entitlement_payload(installation_id)


@app.post("/v1/billing/restore")
def restore_purchases(
    payload: RestoreInput,
    installation_header: str | None = Header(default=None, alias="X-Installation-Id"),
) -> dict:
    installation_id = _validate_installation_id(installation_header)
    _rate_limit(installation_id)

    for purchase in payload.purchases:
        try:
            _verify_and_save(installation_id, purchase)
        except HTTPException as error:
            if error.status_code == 402:
                continue
            raise

    return _entitlement_payload(installation_id)


@app.post("/v1/billing/refresh")
def refresh_entitlement(
    installation_header: str | None = Header(default=None, alias="X-Installation-Id"),
) -> dict:
    installation_id = _validate_installation_id(installation_header)
    _rate_limit(installation_id)

    # Revalidate every token ever restored by this install. An outage does not
    # revoke an unexpired last-known entitlement; its saved store expiry remains
    # the upper bound. Expired/rejected receipts are revoked immediately.
    for row in _claimed_records(installation_id):
        try:
            token = _fernet().decrypt(row["encrypted_token"].encode("ascii")).decode("utf-8")
            verified = verify_store_subscription(
                row["store"], row["product_id"], token
            )
            save_verified_purchase(installation_id, token, verified)
        except InvalidToken as error:
            logger.error("Stored purchase token could not be decrypted; check encryption key.")
            raise HTTPException(
                status_code=503,
                detail="Stored billing data could not be decrypted.",
            ) from error
        except InvalidReceipt:
            _expire_purchase(row["token_hash"])
        except ProviderUnavailable:
            # Keep the last known state only until its recorded expiry.
            continue
        except HTTPException:
            raise

    return _entitlement_payload(installation_id)


if __name__ == "__main__":
    init_database()
