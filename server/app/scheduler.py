"""Periodic renewal and expiry reconciliation worker.

The worker runs independently from the HTTP API so subscriptions are refreshed
even when an app has not been opened recently.
"""
import logging
import os
import time

from .main import init_database
from .reconcile import reconcile_all

logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"))
logger = logging.getLogger("noxa.billing.scheduler")


def run() -> None:
    init_database()
    interval = max(300, int(os.getenv("RECONCILE_INTERVAL_SECONDS", "3600")))
    logger.info("Starting subscription reconciliation every %s seconds.", interval)

    while True:
        try:
            summary = reconcile_all()
            logger.info("Subscription reconciliation finished: %s", summary)
        except Exception:
            logger.exception("Subscription reconciliation failed unexpectedly.")
        time.sleep(interval)


if __name__ == "__main__":
    run()
