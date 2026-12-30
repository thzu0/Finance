# Noxa monetization proposal

## Product boundary

Noxa remains useful as a free, offline-first personal finance manager. Core
money-management actions must not be paywalled.

### Free

- Home dashboard and balance overview.
- Manual income and expense transactions, including transaction history.
- Monthly and custom-period budgets and budget alerts.
- Weekly and monthly spending insights.
- Current-month and previous-month PDF reports.
- PIN lock, biometric unlock, privacy settings, currency and digit preferences.
- Existing bank SMS import flow.

### Noxa Plus

- Annual spending insights and year-over-year comparison.
- Extended PDF exports covering the last three months or all available history.

Do not advertise cloud sync, multiple cards, automatic categorization, AI forecasts,
or other features until they are implemented and covered by tests. CSV export and
basic data portability should remain free when introduced.

## Suggested launch price

| Plan | Suggested price | Notes |
|---|---:|---|
| Monthly | 29,000 toman | Introductory monthly access |
| Yearly | 249,000 toman | About 29% below twelve monthly payments |

These are proposed launch prices, not live store prices. The configured product
prices in Cafe Bazaar and Myket must be the source of truth shown at checkout.

The proposal is intentionally below current examples from Iranian personal
finance products because Noxa Plus initially includes a narrower feature set:
- Maliyar Plus lists 69,000 toman/month and 690,000 toman/year:
  https://maliyar.app/pricing
- Hesabica lists 89,000 toman/month and tiered multi-month plans:
  https://hesabica.com/pricing

Price pages checked on 2026-12-30. Recheck before publishing; competitor prices
and store fees can change.

## Current implementation

- The Plus plan catalog and product IDs are defined in
  `lib/subscription/noxa_plus.dart`.
- The profile contains a Noxa Plus entry point and the paywall explains the
  plan and proposed prices.
- Annual insights are gated behind a server-verified Plus entitlement.
- Three-month and all-history PDF reports are gated; current-month and
  previous-month reports stay free.
- Access fails closed when there is no verified entitlement provider.

## Required before real payments go live

1. Register `noxa_plus_monthly` and `noxa_plus_yearly` as subscription SKUs
   in both Cafe Bazaar and Myket, using the final approved prices.
2. Select and test a maintained store billing SDK for each marketplace build.
3. Add a backend endpoint that verifies each store receipt/token and stores
   subscription expiry/status. Never trust a client-side success callback as
   entitlement authorization.
4. Implement restore/refresh, cancellation and expiry handling.
5. Test real purchase and restore flows on physical Android devices with
   Bazaar and Myket installed.
6. Only then configure `NoxaPlusAccess.configureProvider(...)` with a provider
   that reads the verified backend entitlement.

Until these steps are complete, the app must not collect money or unlock Plus
features. This avoids granting paid access based only on a locally editable flag
or reporting a payment as successful when it has not been verified.
