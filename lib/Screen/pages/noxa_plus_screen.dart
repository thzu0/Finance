import 'package:finance/Constans/constans.dart';
import 'package:finance/subscription/noxa_plus.dart';
import 'package:finance/widget/glass_box_widget.dart';
import 'package:flutter/material.dart';

class NoxaPlusScreen extends StatelessWidget {
  const NoxaPlusScreen({super.key, this.requestedFeature});

  final String? requestedFeature;

  @override
  Widget build(BuildContext context) {
    final hasPlus = NoxaPlusAccess.instance.hasPlus;

    return GlassPage(
      title: 'Noxa Plus',
      children: [
        const SizedBox(height: 8),
        GlassBox(
          color: const Color(0xFF7C5CFF),
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const Icon(
                Icons.workspace_premium_rounded,
                size: 42,
                color: Colors.white,
              ),
              const SizedBox(height: 10),
              Text(
                hasPlus ? 'اشتراک Noxa Plus فعاله' : 'مدیریت مالی پیشرفته‌تر',
                textAlign: TextAlign.center,
                style: glassText(22, color: Colors.white),
              ),
              const SizedBox(height: 8),
              Text(
                requestedFeature == null
                    ? 'با Plus گزارش‌ها و تحلیل‌های بلندمدت مالی‌ت رو کامل‌تر بررسی کن.'
                    : 'برای استفاده از «$requestedFeature» به Noxa Plus نیاز داری.',
                textAlign: TextAlign.center,
                style: glassText(14, color: Colors.white.withValues(alpha: 0.9)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        const SectionLabel('امکانات Noxa Plus'),
        GlassGroup(
          children: const [
            GlassTile(
              icon: Icons.insights_outlined,
              title: 'تحلیل سالانه',
              subtitle: 'بررسی روند هزینه‌ها در ۱۲ ماه و مقایسه با سال قبل',
            ),
            GlassTile(
              icon: Icons.picture_as_pdf_outlined,
              title: 'گزارش PDF پیشرفته',
              subtitle: 'خروجی گردش مالی سه‌ماهه و کل سوابق',
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SectionLabel('پلن‌های پیشنهادی'),
        GlassGroup(
          children: [
            GlassTile(
              icon: Icons.calendar_month_outlined,
              title: 'اشتراک ماهانه',
              subtitle: 'تمدید هر ۳۰ روز',
              trailing: Text(
                NoxaPlusPricing.monthlyPriceLabel,
                style: glassText(15, color: Constans.textPrimary),
              ),
            ),
            GlassTile(
              icon: Icons.calendar_today_outlined,
              title: 'اشتراک سالانه',
              subtitle: 'حدود ۲۹٪ ارزان‌تر از پرداخت ماهانه در یک سال',
              trailing: Text(
                NoxaPlusPricing.yearlyPriceLabel,
                style: glassText(15, color: Constans.textPrimary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        GlassBox(
          color: const Color(0xFF4C7DFF),
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.info_outline,
                color: Color(0xFF7FB2FF),
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'خرید اشتراک هنوز فعال نشده است. ابتدا باید محصولات در پنل بازار و مایکت ثبت شوند و تأیید خرید از طریق سرور انجام شود. تا آن زمان هیچ پرداختی از این صفحه دریافت نمی‌شود.',
                  style: glassText(13, color: Constans.textSecondary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'قیمت‌ها پیشنهاد اولیه برای عرضه هستند و باید با قیمت SKU ثبت‌شده در فروشگاه هماهنگ شوند.',
          textAlign: TextAlign.center,
          style: glassText(12, color: Constans.textSecondary),
        ),
      ],
    );
  }
}
