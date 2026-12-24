import 'package:flutter/widgets.dart';

/// Lightweight AR/EN string table. Default locale is Arabic (RTL).
class S {
  const S(this.isAr);
  final bool isAr;

  static S of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_S>();
    return scope?.s ?? const S(true);
  }

  static const fallback = S(true);

  String get appName => 'نقاء';
  String get station => isAr ? 'إذاعة مصراتة المحلية' : 'Misurata Local Radio';
  String get frequency => 'FM 99.9';
  String get developer =>
      isAr ? 'المهندس فضل الله أبوشعالة' : 'Eng. Fadlallah Abushaala';
  String get tagline =>
      isAr ? 'نقاء صوتي بمعايير البث الإذاعي' : 'Broadcast-Grade Audio Clarity';

  String get studio => isAr ? 'الاستوديو' : 'Studio';
  String get recorder => isAr ? 'المسجّل' : 'Recorder';
  String get importFile => isAr ? 'استيراد ملف صوتي' : 'Import Audio File';
  String get recordStart => isAr ? 'ابدأ التسجيل' : 'Start Recording';
  String get recordStop => isAr ? 'إيقاف' : 'Stop';
  String get recordPause => isAr ? 'إيقاف مؤقت' : 'Pause';
  String get recordResume => isAr ? 'استئناف' : 'Resume';
  String get processing => isAr ? 'جارٍ المعالجة…' : 'Processing…';
  String get denoiseStrength =>
      isAr ? 'قوة إزالة الضوضاء' : 'Denoise Strength';
  String get original => isAr ? 'الأصلي' : 'Original';
  String get cleaned => isAr ? 'المنظّف' : 'Cleaned';
  String get shareStudio =>
      isAr ? 'مشاركة للاستوديو' : 'Share to Studio';
  String get exportWav => isAr ? 'تصدير WAV' : 'Export WAV';
  String get exportMp3 => isAr ? 'تصدير MP3' : 'Export MP3';
  String get presets => isAr ? 'الإعدادات المسبقة' : 'Presets';
  String get about => isAr ? 'حول التطبيق' : 'About';
  String get level => isAr ? 'المستوى' : 'Level';
  String get noFile => isAr ? 'لا يوجد ملف' : 'No file loaded';
  String get bits24 => '24-bit';
  String get kbps192 => '192 kbps';
  String get kbps320 => '320 kbps';
  String get offline =>
      isAr ? 'يعمل بدون إنترنت — كل المعالجة على الجهاز' : 'Fully offline — on-device processing';

  static const presetList = <({String ar, String en, double atten})>[
    (ar: 'تقرير ميداني', en: 'Field Report', atten: 18),
    (ar: 'مقابلة', en: 'Interview', atten: 14),
    (ar: 'بودكاست', en: 'Podcast', atten: 12),
    (ar: 'ضوضاء شارع عالية', en: 'Heavy Street Noise', atten: 30),
  ];
}

class _S extends InheritedWidget {
  const _S({required this.s, required super.child});
  final S s;

  @override
  bool updateShouldNotify(_S old) => old.s.isAr != s.isAr;
}

class SScope extends StatelessWidget {
  const SScope({super.key, required this.isAr, required this.child});
  final bool isAr;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _S(s: S(isAr), child: child);
}
