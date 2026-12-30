# Noxa monetization proposal

## Free access

Noxa keeps its core personal-finance functions free:

- Home dashboard and balance overview.
- Manual income/expense transactions, editing, and history.
- Monthly/custom budgets and budget alerts.
- Weekly insights without a time limit.
- Monthly insights for the first 30 days from first use of the monthly-insights feature.
- Bank SMS transaction import for the first 30 days from first activation.
- PDF export for the most recent 7 days.
- PIN/biometric lock, privacy settings, currency and digit preferences.

The 30-day feature trials are independent: the SMS trial starts when the user first
activates or configures bank SMS import; the monthly-insights trial starts when the
user first selects monthly analysis. Disabling a feature does not reset its timer.
Trial timestamps and the installation identity live in Secure Storage and survive
the app's "clear user data" action. Like any device-local trial, a rooted device
or a full app-data removal can still reset it; do not treat these trials as a
server-side payment entitlement.

## Noxa Plus

- Bank SMS transaction import after its 30-day trial ends.
- Monthly insights after its separate 30-day trial ends.
- Annual insights and year-over-year comparison.
- PDF reports covering more than the most recent 7 days (this month, last month,
  three months, and all history).

Manual transaction entry, core budgets, weekly insights, and the 7-day PDF remain
available without a paid subscription.

## Proposed launch prices

| Plan | Proposed price | Product ID |
|---|---:|---|
| Monthly | 29,000 toman | `noxa_plus_monthly` |
| Yearly | 249,000 toman | `noxa_plus_yearly` |

These are proposals, not live store prices. The app reads the localized product
price from the selected store at runtime. Bazaar/Myket SKU prices are the
checkout source of truth. The yearly proposal is about 28.4% below twelve
monthly payments at the proposed monthly price.

Do not advertise cloud sync, multiple cards, automatic categorization, AI
forecasts, or other features until implemented and tested. Basic data export
should remain free when introduced.

## Current implementation

- Feature-specific 30-day trials for SMS import and monthly insights.
- One-week PDF export is free; all longer PDF ranges are Plus-gated both in the
  settings UI and in the PDF service.
- Annual insights require Plus.
- Purchase and restore go through the selected store SDK.
- Paid access is controlled by a server response containing the store-verified
  expiry; the client never unlocks Plus from the local purchase callback.
- The backend stores encrypted purchase tokens, verifies them with the store,
  supports restore to another installation, and refreshes expiration on app
  launch/resume.
- Cancelled auto-renewal does not immediately revoke paid access: the verified
  subscription stays active until its store-reported expiry.

## Store and backend setup still required

1. Register the two subscription SKUs with identical IDs in Cafe Bazaar and
   Myket, using the final approved price and the correct app package name.
2. Configure Bazaar OAuth credentials and the billing-token encryption key in
   server environment variables.
3. Confirm Myket's official subscription Server-to-Server verification endpoint
   and expiry field. Its current public S2S purchase-validation page documents
   in-app product validation; this implementation keeps Myket subscriptions
   locked until their subscription-expiry endpoint is explicitly configured.
   See: https://myket.ir/docs/technical/services/purchase-validation/
4. Deploy the backend behind HTTPS with persistent database storage and backups.
5. Build separate marketplace artifacts using `iran_iap`:
   `dart run iran_iap build appbundle --store bazaar` and
   `dart run iran_iap build appbundle --store myket`.
6. Test purchase, cancellation, renewal, expiry, restore, and cross-install
   restore on physical devices with both store accounts.
7. Run `flutter analyze`, `flutter test`, and the Android build for both
   stores before release.

Until the production server URL, marketplace product SKUs, and provider
credentials are configured, no checkout should be treated as successful.
