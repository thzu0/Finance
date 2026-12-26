import 'app_database.dart';
import 'database_provider.dart';

Future<void> seedCategoriesIfEmpty({AppDatabase? databaseOverride}) async {
  final db = databaseOverride ?? database;

  await db.transaction(() async {
    final existing = await db.select(db.categories).get();

    if (existing.isNotEmpty) return;

    final expense = [
      ('خورد و خوراک', 'restaurant', '#FF6B6B'),
      ('حمل و نقل', 'directions_car', '#4C7DFF'),
      ('خرید', 'shopping_bag', '#F97316'),
      ('سرگرمی', 'movie', '#E11D48'),
      ('سلامت', 'health_and_safety', '#8B5CF6'),
      ('قبض‌ها', 'receipt_long', '#EAB308'),
      ('آموزش', 'school', '#0EA5E9'),
      ('مسکن', 'home', '#059669'),
      ('پوشاک', 'checkroom', '#DB2777'),
      ('سفر', 'flight', '#0891B2'),
      ('سایر', 'more_horiz', '#6B7280'),
    ];

    final income = [
      ('حقوق', 'account_balance_wallet'),
      ('فریلنس', 'laptop_mac'),
      ('هدیه', 'card_giftcard'),
      ('سرمایه‌گذاری', 'trending_up'),
      ('پاداش', 'redeem'),
      ('سایر', 'more_horiz'),
    ];

    const incomeColor = '#1FBF8F';

    for (final (name, icon, color) in expense) {
      await db
          .into(db.categories)
          .insert(
            CategoriesCompanion.insert(
              name: name,
              icon: icon,
              color: color,
              type: 'expense',
            ),
          );
    }

    for (final (name, icon) in income) {
      await db
          .into(db.categories)
          .insert(
            CategoriesCompanion.insert(
              name: name,
              icon: icon,
              color: incomeColor,
              type: 'income',
            ),
          );
    }
  });
}

Future<List<Category>> getCategoriesByType(
  String type, {
  AppDatabase? databaseOverride,
}) {
  final db = databaseOverride ?? database;
  return (db.select(
    db.categories,
  )..where((c) => c.type.equals(type))).get();
}
