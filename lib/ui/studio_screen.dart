import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../dsp/df_engine.dart';
import '../dsp/dsp_chain.dart';
import '../dsp/media.dart';
import '../l10n.dart';
import 'about_dialog.dart';
import 'waveform.dart';

class StudioScreen extends StatefulWidget {
  const StudioScreen({super.key});

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen> {
  static const _orange = Color(0xFFF39C12);
  static const _navy = Color(0xFF26323F);

  Float32List? _original;
  Float32List? _cleaned;
  String? _fileName;
  double _durationSec = 0;
  bool _processing = false;
  double _progress = 0;
  bool _showCleaned = false;
  bool _engineReady = false;
  double _denoise = 75; // percent
  int _wavBits = 16;
  int _mp3Kbps = 320;

  final AudioPlayer _player = AudioPlayer();
  String? _origWavPath;
  String? _cleanWavPath;
  bool _playing = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  StreamSubscription? _posSub;
  StreamSubscription? _stateSub;
  StreamSubscription? _durSub;

  @override
  void initState() {
    super.initState();
    DfEngine.instance.init().then((_) {
      if (mounted) setState(() => _engineReady = true);
    });
    _posSub = _player.onPositionChanged.listen((d) {
      if (mounted) setState(() => _pos = d);
    });
    _durSub = _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _dur = d);
    });
    _stateSub = _player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _playing = s == PlayerState.playing);
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _stateSub?.cancel();
    _durSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final res = await FilePicker.platform
        .pickFiles(type: FileType.audio, withData: false);
    final path = res?.files.single.path;
    if (path == null) return;
    setState(() {
      _processing = true;
      _progress = 0;
      _cleaned = null;
      _fileName = p.basename(path);
    });
    try {
      final pcm = await MediaService.instance.decodeToPcm48(path);
      _durationSec = pcm.length / MediaService.sampleRate;
      await _writePreviewWavs(pcm, null);
      if (!mounted) return;
      setState(() {
        _original = pcm;
        _processing = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _processing = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  Future<void> _writePreviewWavs(Float32List orig, Float32List? clean) async {
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final o = await MediaService.instance.writeWav(orig,
        p.join(dir.path, 'naqaa_orig_$stamp.wav'));
    _origWavPath = o.path;
    if (clean != null) {
      final c = await MediaService.instance.writeWav(clean,
          p.join(dir.path, 'naqaa_clean_$stamp.wav'));
      _cleanWavPath = c.path;
    }
  }

  Future<void> _process() async {
    final orig = _original;
    if (orig == null || _processing) return;
    setState(() {
      _processing = true;
      _progress = 0;
    });
    try {
      // strength% -> attenuation limit in dB (0 bypass .. ~35 dB max)
      final attenDb = _denoise / 100.0 * 35.0;
      final enhanced = await DfEngine.instance.enhance(orig,
          attenLimDb: attenDb,
          onProgress: (v) {
            if (mounted) setState(() => _progress = v * 0.85);
          });
      if (!mounted) return;
      setState(() => _progress = 0.9);
      final chain = BroadcastChain(sampleRate: MediaService.sampleRate);
      chain.process(enhanced);
      await _writePreviewWavs(orig, enhanced);
      if (!mounted) return;
      setState(() {
        _cleaned = enhanced;
        _processing = false;
        _progress = 1;
        _showCleaned = true;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _processing = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  Future<void> _toggleAB() async {
    if (_cleaned == null) return;
    setState(() => _showCleaned = !_showCleaned);
    final path = _showCleaned ? _cleanWavPath : _origWavPath;
    if (path == null) return;
    final pos = _pos;
    await _player.stop();
    await _player.play(DeviceFileSource(path));
    if (pos > Duration.zero) await _player.seek(pos);
  }

  Future<void> _playPause() async {
    if (_original == null) return;
    if (_playing) {
      await _player.pause();
      return;
    }
    final path = (_showCleaned && _cleanWavPath != null)
        ? _cleanWavPath!
        : _origWavPath!;
    if (_pos >= _dur && _dur > Duration.zero) await _player.seek(Duration.zero);
    await _player.play(DeviceFileSource(path));
  }

  Future<String?> _export({required bool mp3}) async {
    final pcm = _showCleaned ? _cleaned : _original;
    if (pcm == null) return null;
    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory(p.join(dir.path, 'Naqaa'));
    await outDir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final base = p.join(outDir.path, 'Naqaa_$stamp');
    final wav = await MediaService.instance.writeWav(pcm, '$base.wav',
        bits: _wavBits,
        artist: 'Misurata Local Radio (FM 99.9)',
        comment: 'Cleaned with Naqaa - Misurata Local Radio');
    if (!mp3) return wav.path;
    final mp3File = await MediaService.instance.encodeMp3(wav.path, '$base.mp3',
        bitrateKbps: _mp3Kbps,
        artist: 'Misurata Local Radio (FM 99.9)',
        comment: 'Cleaned with Naqaa - Misurata Local Radio');
    return mp3File.path;
  }

  Future<void> _share() async {
    final path = await _export(mp3: false);
    if (path == null) return;
    await SharePlus.instance
        .share(ShareParams(files: [XFile(path)], text: 'Naqaa — Misurata Local Radio'));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('${s.appName} — ${s.station} ${s.frequency}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () => showNaqaaAboutDialog(context),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Header card
            Card(
              color: _navy,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Image.asset('assets/branding/logo.png', height: 72),
                    const SizedBox(height: 8),
                    Text(s.tagline,
                        style: const TextStyle(color: Colors.white70)),
                    Text(s.developer,
                        style: const TextStyle(
                            color: _orange, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text(s.offline,
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 12)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Import
            FilledButton.icon(
              onPressed: _processing ? null : _pickFile,
              icon: const Icon(Icons.audio_file),
              label: Text(s.importFile),
              style: FilledButton.styleFrom(backgroundColor: _orange),
            ),
            if (_fileName != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('$_fileName  •  ${_durationSec.toStringAsFixed(1)}s',
                    textAlign: TextAlign.center),
              ),

            // Denoise slider + presets
            if (_original != null) ...[
              const SizedBox(height: 16),
              Text('${s.denoiseStrength}: ${_denoise.round()}%'),
              Slider(
                value: _denoise,
                min: 0,
                max: 100,
                activeColor: _orange,
                onChanged: (v) => setState(() => _denoise = v),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final pr in S.presetList)
                    ActionChip(
                      label: Text(s.isAr ? pr.ar : pr.en),
                      onPressed: () =>
                          setState(() => _denoise = pr.atten / 35.0 * 100),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: (_processing || !_engineReady) ? null : _process,
                icon: _processing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_fix_high),
                label: Text(_processing
                    ? '${s.processing} ${(_progress * 100).round()}%'
                    : 'Naqaa AI'),
                style: FilledButton.styleFrom(backgroundColor: _navy),
              ),
              if (!_engineReady)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Loading on-device AI models…',
                      style: TextStyle(fontSize: 12)),
                ),
            ],

            // Waveform + A/B + transport
            if (_original != null) ...[
              const SizedBox(height: 16),
              Container(
                height: 110,
                decoration: BoxDecoration(
                  color: _navy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: CustomPaint(
                  painter: WaveformPainter(
                    samples: _original,
                    secondSamples: _cleaned,
                    color: _orange,
                    secondColor: Colors.teal,
                    playhead: _dur.inMilliseconds > 0
                        ? _pos.inMilliseconds / _dur.inMilliseconds
                        : 0,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.filled(
                    iconSize: 32,
                    style: IconButton.styleFrom(backgroundColor: _navy),
                    icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                    onPressed: _playPause,
                  ),
                  const SizedBox(width: 16),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                          value: false,
                          label: Text(s.original),
                          icon: const Icon(Icons.history)),
                      ButtonSegment(
                          value: true,
                          label: Text(s.cleaned),
                          icon: const Icon(Icons.cleaning_services)),
                    ],
                    selected: {_showCleaned},
                    onSelectionChanged: _cleaned == null
                        ? null
                        : (v) {
                            if (v.first != _showCleaned) _toggleAB();
                          },
                  ),
                ],
              ),
            ],

            // Export & share
            if (_cleaned != null || _original != null) ...[
              const SizedBox(height: 20),
              Text(s.exportWav,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 16, label: Text('16-bit')),
                        ButtonSegment(value: 24, label: Text('24-bit')),
                      ],
                      selected: {_wavBits},
                      onSelectionChanged: (v) =>
                          setState(() => _wavBits = v.first),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 192, label: Text('192 kbps')),
                        ButtonSegment(value: 320, label: Text('320 kbps')),
                      ],
                      selected: {_mp3Kbps},
                      onSelectionChanged: (v) =>
                          setState(() => _mp3Kbps = v.first),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      final f = await _export(mp3: false);
                      if (f != null && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Saved: $f')));
                      }
                    },
                    icon: const Icon(Icons.save_alt),
                    label: Text('WAV $_wavBits-bit • 48 kHz'),
                    style: FilledButton.styleFrom(backgroundColor: _orange),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      final f = await _export(mp3: true);
                      if (f != null && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Saved: $f')));
                      }
                    },
                    icon: const Icon(Icons.music_note),
                    label: Text('MP3 $_mp3Kbps'),
                    style: FilledButton.styleFrom(backgroundColor: _navy),
                  ),
                  FilledButton.icon(
                    onPressed: _share,
                    icon: const Icon(Icons.share),
                    label: Text(s.shareStudio),
                    style: FilledButton.styleFrom(backgroundColor: Colors.teal),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
