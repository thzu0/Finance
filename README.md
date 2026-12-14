# Noxa — Personal Finance Manager

<p align="center">
  <strong>A Flutter-based personal finance application</strong>
</p>

Noxa is a personal finance management application built with Flutter and Dart. It helps users organize their financial activities, track income and expenses, manage budgets, and gain insights into their spending habits through a clean and user-friendly interface.

## Overview

Managing personal finances can be challenging without a clear overview of income, expenses, and budgets.

Noxa aims to make financial management easier by bringing essential tools together in one application, allowing users to monitor their transactions, manage spending, and stay informed about their financial activity.

## Features

### Dashboard
- Overview of financial activity.
- Quick access to important application sections.
- A centralized view of personal finances.

### Transactions
- Manage income and expense transactions.
- Organize financial activities.
- View transaction history.

### Budget Management
- Create and manage budgets.
- Monitor spending against budget limits.
- Receive budget-related notifications.

### Financial Insights
- Analyze financial activity.
- Review spending patterns.
- Get a clearer understanding of personal finances.

### Security
- PIN-based application protection.
- Biometric authentication support.
- Application lock functionality.

### Notifications
- Local notifications.
- Budget-related alerts.
- Notification history and scheduling.

### Reports
- Generate financial reports in PDF format.

### Personalization and Settings
- Manage profile information.
- Customize application settings.
- Configure security and notification preferences.

## Screenshots

Application screenshots will be added here.

<!-- Add your screenshots below -->

## Tech Stack

| Technology | Purpose |
|---|---|
| Flutter | Cross-platform application development |
| Dart | Application programming language |
| SQLite | Local database storage |
| Drift | Database management and persistence |
| Git & GitHub | Version control and source code management |

## Project Structure

```text
lib/
├── Constans/
├── Onboard/
├── Screen/
│   ├── button/
│   ├── pages/
│   │   ├── budget_screen.dart
│   │   ├── home_screen.dart
│   │   ├── insights_screen.dart
│   │   ├── pin_screen.dart
│   │   ├── profile_screen.dart
│   │   └── transactions_screen.dart
│   └── setting/
├── database/
│   ├── app_database.dart
│   ├── budget_repository.dart
│   ├── insights_repository.dart
│   ├── tables.dart
│   └── ...
├── security/
│   ├── service/
│   └── widget/
├── services/
│   ├── avatar/
│   ├── background/
│   ├── notification/
│   ├── pdf/
│   └── ...
├── sms/
├── utils/
├── widget/
└── main.dart
```

## Getting Started

### Prerequisites

Make sure you have the following installed:

- Flutter SDK
- Dart SDK
- Android Studio or Visual Studio Code
- An Android emulator or physical device

### Installation

1. Clone the repository:

```bash
git clone https://github.com/thzu0/Finance.git
```

2. Navigate to the project directory:

```bash
cd Finance
```

3. Get the dependencies:

```bash
flutter pub get
```

4. Run the application:

```bash
flutter run
```

## Development Goals

Noxa is designed with a focus on:

- Clean and maintainable code.
- Organized project architecture.
- Reliable local data management.
- Application security.
- User-friendly interface and experience.
- Continuous improvement and feature development.

## Future Improvements

- Enhanced financial analytics.
- More detailed reporting.
- Additional customization options.
- Further improvements to user experience and performance.

## Author

**GitHub:** [@thzu0](https://github.com/thzu0)

## Repository

[https://github.com/thzu0/Finance](https://github.com/thzu0/Finance)

---

<p align="center">
  <strong>Noxa — Take Control of Your Finances.</strong>
</p>
