import 'package:flutter/material.dart';

import '../l10n.dart';

Future<void> showNaqaaAboutDialog(BuildContext context) {
  final s = S.of(context);
  return showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('${s.appName} | ${s.station} ${s.frequency}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/branding/logo.png', height: 90),
          const SizedBox(height: 12),
          Text(
            s.isAr
                ? 'نقاء ينظّف تسجيلات الصوت البشري ويُخرج صوتاً بجودة البث الإذاعي، مع الحفاظ على طبيعة الصوت.'
                : 'Naqaa cleans human speech recordings and delivers broadcast-grade voice while preserving a natural timbre.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(s.developer,
              style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(s.tagline, style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 8),
          const Text('© 2026 Misurata Local Radio — FM 99.9',
              style: TextStyle(fontSize: 12)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(s.isAr ? 'إغلاق' : 'Close'),
        ),
      ],
    ),
  );
}
