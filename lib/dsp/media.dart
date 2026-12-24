import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Media helpers: decode any audio/video to mono 48 kHz Float32 PCM via
/// ffmpeg, encode WAV (16/24-bit) and MP3, and live mic recording.
class MediaService {
  MediaService._();
  static final MediaService instance = MediaService._();

  static const int sampleRate = 48000;

  Future<Directory> _tmp() async => getTemporaryDirectory();

  /// Decode [inputPath] (filesystem path or content:// uri) to mono f32 PCM.
  Future<Float32List> decodeToPcm48(String inputPath,
      {void Function(double)? onProgress}) async {
    final dir = await _tmp();
    final raw = File(p.join(dir.path, 'naqaa_decode_${DateTime.now().millisecondsSinceEpoch}.raw'));
    final cmd = '-hide_banner -loglevel error -y -i "$inputPath" '
        '-vn -sn -dn -ac 1 -ar $sampleRate -f f32le -acodec pcm_f32le '
        '"${raw.path}"';
    final session = await FFmpegKit.executeAsync(cmd);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess()) {
      raw.deleteSync();
      throw StateError('ffmpeg decode failed (rc=$rc)');
    }
    final bytes = await raw.readAsBytes();
    raw.deleteSync();
    final data = ByteData.sublistView(bytes);
    final out = Float32List(bytes.length ~/ 4);
    for (var i = 0; i < out.length; i++) {
      out[i] = data.getFloat32(i * 4, Endian.little);
    }
    return out;
  }

  /// Write a 16- or 24-bit PCM WAV with LIST INFO metadata.
  Future<File> writeWav(Float32List pcm, String outPath,
      {int bits = 16, String? artist, String? comment, String? title}) async {
    final n = pcm.length;
    final bytesPerSample = bits ~/ 8;
    final dataSize = n * bytesPerSample;
    final info = _riffInfo(artist: artist, comment: comment, title: title);
    final riffSize = 4 + (8 + 16) + (8 + info.length) + (8 + dataSize);

    final buf = BytesBuilder(copy: false);
    void str(String s) =>
        buf.add(s.codeUnits.map((c) => c & 0xFF).toList());
    void u32(int v) => buf.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
    void u16(int v) => buf.add([v & 0xFF, (v >> 8) & 0xFF]);

    str('RIFF');
    u32(riffSize);
    str('WAVE');
    str('fmt ');
    u32(16);
    u16(1); // PCM
    u16(1); // mono
    u32(sampleRate);
    u32(sampleRate * bytesPerSample);
    u16(bytesPerSample);
    u16(bits);
    str('LIST');
    u32(4 + info.length);
    str('INFO');
    buf.add(info);
    str('data');
    u32(dataSize);
    if (bits == 16) {
      final b = ByteData(dataSize);
      for (var i = 0; i < n; i++) {
        final v = (pcm[i].clamp(-1.0, 1.0) * 32767).round();
        b.setInt16(i * 2, v, Endian.little);
      }
      buf.add(b.buffer.asUint8List());
    } else {
      // 24-bit little-endian manual packing
      final out = Uint8List(dataSize);
      for (var i = 0; i < n; i++) {
        var v = (pcm[i].clamp(-1.0, 1.0) * 8388607).round();
        if (v < 0) v += 0x1000000;
        final o = i * 3;
        out[o] = v & 0xFF;
        out[o + 1] = (v >> 8) & 0xFF;
        out[o + 2] = (v >> 16) & 0xFF;
      }
      buf.add(out);
    }
    final file = File(outPath);
    await file.writeAsBytes(buf.toBytes(), flush: true);
    return file;
  }

  List<int> _riffInfo({String? artist, String? comment, String? title}) {
    final chunks = <int>[];
    void tag(String id, String val) {
      if (val.isEmpty) return;
      final bytes = val.codeUnits.map((c) => c & 0xFF).toList();
      chunks.addAll(id.codeUnits);
      final size = bytes.length + (bytes.length.isEven ? 0 : 1);
      chunks.addAll([size & 0xFF, (size >> 8) & 0xFF, (size >> 16) & 0xFF, (size >> 24) & 0xFF]);
      chunks.addAll(bytes);
      if (bytes.length.isOdd) chunks.add(0);
    }
    tag('INAM', title ?? '');
    tag('IART', artist ?? '');
    tag('ICMT', comment ?? '');
    tag('ISFT', 'Naqaa - Misurata Local Radio');
    return chunks;
  }

  /// Encode WAV -> MP3 (lame) with broadcast metadata.
  Future<File> encodeMp3(String wavPath, String outPath,
      {int bitrateKbps = 320, String? artist, String? comment}) async {
    final meta = <String>[];
    if (artist != null) meta.add('-metadata artist="$artist"');
    if (comment != null) meta.add('-metadata comment="$comment"');
    meta.add('-metadata title="Naqaa"');
    final cmd = '-hide_banner -loglevel error -y -i "$wavPath" '
        '-codec:a libmp3lame -b:a ${bitrateKbps}k '
        '${meta.join(' ')} -id3v2_version 3 "$outPath"';
    final session = await FFmpegKit.executeAsync(cmd);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess()) {
      throw StateError('ffmpeg mp3 encode failed (rc=$rc)');
    }
    return File(outPath);
  }

  /// Probe duration (seconds) of an input file via ffprobe.
  Future<double> probeDuration(String inputPath) async {
    final session = await FFprobeKit.executeAsync(
        '-v error -show_entries format=duration -of csv=p=0 "$inputPath"');
    final out = await session.getOutput();
    final rc = await session.getReturnCode();
    final text = out?.trim() ?? '';
    final v = double.tryParse(text) ?? 0;
    return v;
  }
}

/// Live microphone recorder producing 48 kHz mono PCM16 chunks.
class NaqaaRecorder {
  final AudioRecorder _recorder = AudioRecorder();
  Stream<Uint8List>? _stream;
  bool _recording = false;

  bool get isRecording => _recording;

  Stream<Uint8List> start() {
    _stream = _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 48000,
      numChannels: 1,
      echoCancel: true,
      noiseSuppress: false, // we do our own DSP denoise
      autoGain: false,
    ));
    _recording = true;
    return _stream!;
  }

  Future<String?> stop() async {
    _recording = false;
    return _recorder.stop();
  }

  Future<void> dispose() => _recorder.dispose();

  /// Convert little-endian PCM16 bytes to Float32 [-1,1].
  static Float32List pcm16ToFloat(Uint8List bytes) {
    final n = bytes.length ~/ 2;
    final out = Float32List(n);
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < n; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  /// RMS level in dBFS for a PCM chunk.
  static double levelDb(Float32List pcm) {
    if (pcm.isEmpty) return -120;
    var sum = 0.0;
    for (var i = 0; i < pcm.length; i++) {
      sum += pcm[i] * pcm[i];
    }
    final rms = math.sqrt(sum / pcm.length);
    return rms <= 0 ? -120 : 20 * math.log(rms) / math.ln10;
  }
}
