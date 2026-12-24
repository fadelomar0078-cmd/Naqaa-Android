import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../dsp/df_engine.dart';
import '../dsp/dsp_chain.dart';
import '../dsp/media.dart';
import '../l10n.dart';

class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key});

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> {
  static const _orange = Color(0xFFF39C12);
  static const _navy = Color(0xFF26323F);

  final NaqaaRecorder _recorder = NaqaaRecorder();
  final List<Float32List> _chunks = [];
  int _totalSamples = 0;
  bool _recording = false;
  bool _paused = false;
  double _levelDb = -120;
  bool _processing = false;
  double _progress = 0;
  Float32List? _result;
  StreamSubscription<Uint8List>? _sub;

  @override
  void dispose() {
    _sub?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _toggleRecord() async {
    final s = S.of(context);
    if (_recording) {
      await _stop();
      return;
    }
    final perm = await Permission.microphone.request();
    if (!perm.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(s.isAr ? 'إذن الميكروفون مطلوب' : 'Microphone permission required')));
      }
      return;
    }
    _chunks.clear();
    _totalSamples = 0;
    _result = null;
    _sub = (await _recorder.start()).listen((bytes) {
      if (_paused) return;
      final pcm = NaqaaRecorder.pcm16ToFloat(bytes);
      _chunks.add(pcm);
      _totalSamples += pcm.length;
      final db = NaqaaRecorder.levelDb(pcm);
      if (mounted) setState(() => _levelDb = db);
    });
    setState(() {
      _recording = true;
      _paused = false;
      _levelDb = -120;
    });
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    await _recorder.stop();
    if (!mounted) return;
    setState(() => _recording = false);
    if (_totalSamples == 0) return;
    // concat
    final pcm = Float32List(_totalSamples);
    var off = 0;
    for (final c in _chunks) {
      pcm.setRange(off, off + c.length, c);
      off += c.length;
    }
    _chunks.clear();
    setState(() => _result = pcm);
  }

  Future<void> _enhanceAndSave() async {
    final pcm = _result;
    if (pcm == null || _processing) return;
    setState(() {
      _processing = true;
      _progress = 0;
    });
    try {
      final enhanced = await DfEngine.instance.enhance(pcm,
          attenLimDb: 20,
          onProgress: (v) {
            if (mounted) setState(() => _progress = v * 0.85);
          });
      if (!mounted) return;
      setState(() => _progress = 0.9);
      final chain = BroadcastChain(sampleRate: MediaService.sampleRate);
      chain.process(enhanced);
      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory(p.join(dir.path, 'Naqaa'));
      await outDir.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final wav = await MediaService.instance.writeWav(enhanced,
          p.join(outDir.path, 'Naqaa_field_$stamp.wav'),
          artist: 'Misurata Local Radio (FM 99.9)',
          comment: 'Cleaned with Naqaa - Misurata Local Radio');
      if (!mounted) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved: ${wav.path}')));
      await SharePlus.instance.share(ShareParams(
          files: [XFile(wav.path)],
          text: 'Naqaa — Misurata Local Radio'));
    } catch (e) {
      if (mounted) {
        setState(() => _processing = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final secs = _totalSamples / MediaService.sampleRate;
    final level = ((_levelDb + 60) / 60).clamp(0.0, 1.0);
    return Scaffold(
      appBar: AppBar(title: Text(s.recorder)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              // Level meter
              Column(
                children: [
                  Text('${s.level}: ${_levelDb.toStringAsFixed(1)} dB'),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: level,
                      minHeight: 22,
                      backgroundColor: _navy.withValues(alpha: 0.15),
                      valueColor: AlwaysStoppedAnimation(
                        level > 0.9 ? Colors.red : _orange,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                _recording
                    ? '${_paused ? s.recordPause : s.recordResume} • ${secs.toStringAsFixed(1)}s'
                    : (_result != null
                        ? '${(_result!.length / MediaService.sampleRate).toStringAsFixed(1)}s'
                        : ''),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              // Controls
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_recording)
                    IconButton.filled(
                      iconSize: 36,
                      style: IconButton.styleFrom(backgroundColor: _navy),
                      icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
                      onPressed: () => setState(() => _paused = !_paused),
                    ),
                  const SizedBox(width: 20),
                  FloatingActionButton.large(
                    backgroundColor: _recording ? Colors.red : _orange,
                    onPressed: _toggleRecord,
                    child: Icon(_recording ? Icons.stop : Icons.mic),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_result != null && !_recording)
                FilledButton.icon(
                  onPressed: _processing ? null : _enhanceAndSave,
                  icon: _processing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.auto_fix_high),
                  label: Text(_processing
                      ? '${s.processing} ${(_progress * 100).round()}%'
                      : 'Naqaa AI — ${s.shareStudio}'),
                  style: FilledButton.styleFrom(backgroundColor: _navy),
                ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}
