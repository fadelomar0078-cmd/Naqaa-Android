import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n.dart';
import 'ui/recorder_screen.dart';
import 'ui/studio_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NaqaaApp());
}

class NaqaaApp extends StatefulWidget {
  const NaqaaApp({super.key});

  @override
  State<NaqaaApp> createState() => _NaqaaAppState();
}

class _NaqaaAppState extends State<NaqaaApp> {
  bool _isAr = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final en = prefs.getBool('lang_en');
      if (en != null && mounted) setState(() => _isAr = !en);
    });
  }

  void _toggleLang() {
    setState(() => _isAr = !_isAr);
    SharedPreferences.getInstance()
        .then((p) => p.setBool('lang_en', !_isAr));
  }

  @override
  Widget build(BuildContext context) {
    final orange = const Color(0xFFF39C12);
    final navy = const Color(0xFF26323F);
    return SScope(
      isAr: _isAr,
      child: MaterialApp(
        title: 'نقاء | Misurata Local Radio FM 99.9',
        debugShowCheckedModeBanner: false,
        locale: _isAr ? const Locale('ar') : const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: ThemeData(
          useMaterial3: true,
          fontFamily: 'Cairo',
          colorScheme: ColorScheme.fromSeed(
            seedColor: orange,
            primary: orange,
            secondary: navy,
            brightness: Brightness.light,
          ),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF26323F),
            foregroundColor: Colors.white,
            centerTitle: true,
          ),
        ),
        home: Directionality(
          textDirection: _isAr ? TextDirection.rtl : TextDirection.ltr,
          child: _Home(isAr: _isAr, onToggleLang: _toggleLang),
        ),
      ),
    );
  }
}

class _Home extends StatelessWidget {
  const _Home({required this.isAr, required this.onToggleLang});
  final bool isAr;
  final VoidCallback onToggleLang;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(isAr ? 'نقاء — إذاعة مصراتة المحلية (FM 99.9)' : 'Naqaa — Misurata Local Radio (FM 99.9)'),
          actions: [
            TextButton.icon(
              onPressed: onToggleLang,
              icon: const Icon(Icons.language, color: Colors.white),
              label: Text(isAr ? 'EN' : 'عربي',
                  style: const TextStyle(color: Colors.white)),
            ),
          ],
          bottom: TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: const Color(0xFFF39C12),
            tabs: [
              Tab(text: isAr ? 'الاستوديو' : 'Studio', icon: Icon(Icons.library_music)),
              Tab(text: isAr ? 'المسجّل' : 'Recorder', icon: Icon(Icons.mic)),
            ],
          ),
        ),
        body: const TabBarView(
          children: [StudioScreen(), RecorderScreen()],
        ),
      ),
    );
  }
}
