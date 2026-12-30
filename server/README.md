# Noxa Plus Billing API

This folder contains the server-side subscription verifier for Noxa Plus. The
Flutter client sends a store purchase token; this API contacts the selected
store and only then records a paid entitlement.

## What this backend does

- Verifies the Cafe Bazaar subscription token against Cafe Bazaar's developer API.
- Keeps store credentials out of the Flutter app.
- Encrypts stored purchase tokens at rest with Fernet.
- Binds a verified receipt to an installation ID and supports explicit restore
  on another device after that device can query the purchase from its store.
- Stores the store-reported expiry and auto-renewal flag.
- Refreshes known receipts on app launch/resume. A scheduled refresh can also
  be run by an operator.
- Rejects unknown SKUs, expired/rejected receipts, mismatched token/SKU/store
  reuse, and unverified client-side purchase callbacks.

## Important marketplace limitation

The current public Myket server-to-server documentation describes an
in-app-product verification endpoint and response, but does not document the
subscription-expiry response needed for recurring billing. For safety,
Myket subscription verification is disabled unless you confirm the exact
subscription endpoint and response fields with Myket and set
`MYKET_SUBSCRIPTION_VERIFY_URL_TEMPLATE`. The app/server will fail closed
rather than inventing an expiry or granting access without verification.

## Local setup

1. Install Python 3.12+ and Docker Compose.
2. Copy `.env.example` to `.env`.
3. Set `ANDROID_PACKAGE_NAME` to the exact package/application ID registered
   in both marketplaces.
4. Generate a stable encryption key:

   ```bash
   python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
   ```

   Put it in `BILLING_TOKEN_ENCRYPTION_KEY`. Back it up securely. If this key
   is lost or rotated without migration, previously stored purchase tokens
   cannot be revalidated.
5. Configure Bazaar OAuth credentials (recommended) or a current access token.
6. Set the verified Myket subscription URL only after confirming it with Myket.
7. Start the API:

   ```bash
   docker compose up -d --build
   curl http://127.0.0.1:8000/healthz
   ```

For production, expose it only through HTTPS (for example, Caddy or Nginx with
a valid certificate). Keep port 8000 private, restrict server access, protect
the `.env` file, and back up both `/data/noxa_billing.sqlite` and the
encryption key. SQLite is adequate for an early single-instance deployment;
move to a managed PostgreSQL database before running multiple API replicas.

## Flutter configuration

Build the app with:

```bash
flutter pub get
dart run iran_iap doctor --store bazaar
dart run iran_iap build appbundle --store bazaar -- --release \
  --dart-define=NOXA_PLUS_API_BASE_URL=https://billing.example.com
```

For Myket:

```bash
dart run iran_iap doctor --store myket
dart run iran_iap build appbundle --store myket -- --release \
  --dart-define=NOXA_PLUS_API_BASE_URL=https://billing.example.com \
  --dart-define=MYKET_PUBLIC_KEY=YOUR_PUBLIC_KEY
```

The Myket public key is a client-side verification key; the Myket access token
must remain on the server. Never put Bazaar or Myket private access tokens in
`--dart-define`, Flutter assets, or source code.

## API

All endpoints except `/healthz` require `X-Installation-Id`, a random 64-char
hex identifier generated and stored by Flutter Secure Storage.

- `POST /v1/billing/verify`: verify one completed purchase after checkout.
- `POST /v1/billing/restore`: re-verify owned subscriptions returned by the
  store SDK. The same verified token may be restored to another install.
- `POST /v1/billing/refresh`: re-query tokens already claimed by this install.
- `GET /v1/billing/entitlement`: return the current entitlement and expiry.
- `GET /v1/billing/capabilities`: tells the client which store's server verification is configured, so unsupported checkout is disabled.
- `GET /healthz`: health probe.

The installation ID is an unguessable installation credential, not a full
user-account system. A user can restore on another device through the store
account and the purchase-token verification process. If Noxa later adds user
accounts or cloud sync, migrate entitlements to authenticated user IDs.

## Renewal and expiry

The app calls `refresh` on startup and whenever it returns to the foreground.
The backend re-asks the store for the current purchase status and updates the
stored expiry. A cancelled auto-renewal remains active until the verified
`expiresAt`; after expiry, access closes. Temporary store outages do not
extend expiry or create new paid access.

For installations that must be reconciled while users are not opening the app,
run a scheduled job that calls `POST /v1/billing/refresh` for known installation
IDs or add a server-side reconciliation worker before a large-scale launch.

The Compose stack includes a dedicated `noxa-billing-reconciler` worker. It
revalidates every saved receipt hourly, even when users have not opened the app.
Change `RECONCILE_INTERVAL_SECONDS` in the Compose configuration to adjust the
interval (the worker enforces a five-minute minimum). You can also trigger a
manual pass:

```bash
docker compose exec -T noxa-billing-reconciler python -m app.reconcile
```

A store outage does not extend an expiry; the last known verified expiry remains
the hard access limit.

## Before launch

- Register `noxa_plus_monthly` and `noxa_plus_yearly` as subscription SKUs
  with matching spelling and plan periods in each store.
- Replace `com.example.finance` with the exact production package ID before
  registering the app and products.
- Configure production credentials in server environment variables only.
- Confirm Myket's official subscription S2S validation endpoint/expiry fields.
- Verify purchase, cancellation, renewal, expiry, restore, token replay, and
  cross-install restore on physical devices for both marketplace builds.
- Run Flutter analyzer/tests and Python tests; this connected environment does
  not provide the Flutter/Android build toolchain.
