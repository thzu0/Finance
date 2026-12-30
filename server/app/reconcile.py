"""Scheduled full-store receipt reconciliation for all known purchases.

Run from the server container periodically:
    python -m app.reconcile
"""
from contextlib import closing
import logging

from .main import (
    InvalidReceipt,
    ProviderUnavailable,
    _connect,
    _expire_purchase,
    _fernet,
    save_verified_purchase,
    verify_store_subscription,
)

logger = logging.getLogger("noxa.billing.reconcile")


def reconcile_all() -> dict[str, int]:
    with closing(_connect()) as connection:
        records = connection.execute(
            "SELECT token_hash, store, product_id, encrypted_token FROM purchase_records"
        ).fetchall()

    counts = {"checked": 0, "renewed_or_active": 0, "expired": 0, "unavailable": 0}
    for record in records:
        counts["checked"] += 1
        try:
            token = _fernet().decrypt(
                record["encrypted_token"].encode("ascii")
            ).decode("utf-8")
            verified = verify_store_subscription(
                record["store"], record["product_id"], token
            )
            with closing(_connect()) as connection:
                claims = connection.execute(
                    "SELECT installation_id FROM purchase_claims WHERE token_hash = ?",
                    (record["token_hash"],),
                ).fetchall()
            for claim in claims:
                save_verified_purchase(claim["installation_id"], token, verified)
            counts["renewed_or_active"] += 1
        except InvalidReceipt:
            _expire_purchase(record["token_hash"])
            counts["expired"] += 1
        except ProviderUnavailable as error:
            logger.warning(
                "Reconciliation temporarily unavailable for one store record: %s",
                str(error),
            )
            counts["unavailable"] += 1

    logger.info("Billing reconciliation summary: %s", counts)
    return counts


if __name__ == "__main__":
    from .main import init_database
    init_database()
    print(reconcile_all())
