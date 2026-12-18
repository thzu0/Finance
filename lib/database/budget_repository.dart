import 'package:drift/drift.dart';
import 'package:persian_datetime_picker/persian_datetime_picker.dart';

import 'app_database.dart';
import 'database_provider.dart';

/// بازه مؤثر بودجه به شکل [start, endExclusive).
///
/// در بودجه ماهانه، ابتدا و انتهای ماه شمسی محاسبه می‌شود.
/// در بودجه سفارشی، کل روز شروع و پایان در بازه قرار می‌گیرند.
(DateTime, DateTime) budgetEffectiveRange(Budget budget) {
  if (budget.period == 'monthly' || budget.period == 'month') {
    final j = Jalali.fromDateTime(budget.startDate);
    final start = Jalali(j.year, j.month, 1).toDateTime();

    final nextMonth = j.month == 12
        ? Jalali(j.year + 1, 1, 1)
        : Jalali(j.year, j.month + 1, 1);

    return (start, nextMonth.toDateTime());
  }

  final start = DateTime(
    budget.startDate.year,
    budget.startDate.month,
    budget.startDate.day,
  );

  final rawEnd = budget.endDate ?? budget.startDate;

  final endExclusive = DateTime(
    rawEnd.year,
    rawEnd.month,
    rawEnd.day,
  ).add(const Duration(days: 1));

  return (start, endExclusive);
}

/// آیا بودجه در تاریخ مشخص فعال است؟
bool isBudgetActiveOnDate(Budget budget, DateTime date) {
  final (start, endExclusive) = budgetEffectiveRange(budget);

  return !date.isBefore(start) && date.isBefore(endExclusive);
}

Future<int> addBudget({
  required int categoryId,
  required double amount,
  required String period,
  required DateTime startDate,
  DateTime? endDate,
}) async {
  final id = await database
      .into(database.budgets)
      .insert(
        BudgetsCompanion.insert(
          categoryId: Value(categoryId),
          amount: amount,
          period: period,
          startDate: startDate,
          endDate: Value(endDate),
        ),
      );

  budgetsTicker.value++;
  return id;
}

Future<void> updateBudget({
  required int id,
  required int categoryId,
  required double amount,
  required String period,
  required DateTime startDate,
  DateTime? endDate,
}) async {
  await (database.update(
    database.budgets,
  )..where((b) => b.id.equals(id))).write(
    BudgetsCompanion(
      categoryId: Value(categoryId),
      amount: Value(amount),
      period: Value(period),
      startDate: Value(startDate),
      endDate: Value(endDate),
    ),
  );

  budgetsTicker.value++;
}

Future<void> deleteBudget(int id) async {
  await (database.delete(database.budgets)..where((b) => b.id.equals(id))).go();

  budgetsTicker.value++;
}

class BudgetWithSpent {
  final Budget budget;
  final Category category;
  final double spent;

  BudgetWithSpent({
    required this.budget,
    required this.category,
    required this.spent,
  });
}

/// بودجه‌هایی که با ماه شمسی انتخاب‌شده هم‌پوشانی دارند.
///
/// محاسبه هزینه در بازه نیمه‌باز انجام می‌شود:
/// تاریخ شروع شامل است، تاریخ پایان انحصاری است.
Future<List<BudgetWithSpent>> getBudgetsForMonth(int jYear, int jMonth) async {
  final firstDay = Jalali(jYear, jMonth, 1);
  final monthStart = firstDay.toDateTime();

  final nextMonth = jMonth == 12
      ? Jalali(jYear + 1, 1, 1)
      : Jalali(jYear, jMonth + 1, 1);

  final monthEndExclusive = nextMonth.toDateTime();

  final rows = await database.select(database.budgets).join([
    innerJoin(
      database.categories,
      database.categories.id.equalsExp(database.budgets.categoryId),
    ),
  ]).get();

  final result = <BudgetWithSpent>[];

  for (final row in rows) {
    final budget = row.readTable(database.budgets);
    final category = row.readTable(database.categories);

    final (start, endExclusive) = budgetEffectiveRange(budget);

    // فقط بودجه‌هایی که با ماه انتخاب‌شده هم‌پوشانی دارند.
    final overlaps =
        start.isBefore(monthEndExclusive) && endExclusive.isAfter(monthStart);

    if (!overlaps) continue;

    if (!endExclusive.isAfter(start)) continue;

    final sumQuery = database.selectOnly(database.transactions)
      ..addColumns([database.transactions.amount.sum()])
      ..where(database.transactions.categoryId.equals(budget.categoryId ?? -1))
      ..where(database.transactions.type.equals('expense'))
      ..where(database.transactions.date.isBiggerOrEqualValue(start))
      ..where(database.transactions.date.isSmallerThanValue(endExclusive));

    final sumRow = await sumQuery.getSingleOrNull();

    final spent = sumRow?.read(database.transactions.amount.sum()) ?? 0.0;

    result.add(
      BudgetWithSpent(budget: budget, category: category, spent: spent),
    );
  }

  return result;
}
