import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:flutter/services.dart' show rootBundle;

/// On-device DeepFilterNet3 speech enhancement.
///
/// Dart port of the reference `libdf` Rust transforms (STFT/iSTFT with the
/// Vorbis window, ERB filter bank, exponential mean/unit normalization)
/// plus the exported ONNX sub-models (enc / erb_dec / df_dec) bundled in
/// assets/models.
class DfEngine {
  DfEngine._();

  static const int sr = 48000;
  static const int nFft = 960;
  static const int hop = 480;
  static const int nBins = nFft ~/ 2 + 1; // 481
  static const int nErb = 32;
  static const int nDf = 96;
  static const int dfOrder = 5;
  static const int dfLookahead = 2;
  static const int convLookahead = 2;
  static const int chunkFrames = 1000; // ~10 s per ONNX pass
  static const int overlapFrames = 16; // GRU context carried between chunks

  // exp(-(hop/sr)/tau) rounded below 1.0 (matches get_norm_alpha)
  static const double alpha = 0.99;
  static const double wnorm = 1.0 / (nFft * nFft / (2.0 * hop)); // 1/960

  static final DfEngine instance = DfEngine._();

  final OnnxRuntime _ort = OnnxRuntime();
  OrtSession? _enc;
  OrtSession? _erbDec;
  OrtSession? _dfDec;
  bool _ready = false;

  final FFT _fft = FFT(nFft);
  late final Float32List _window;
  late final List<int> _erbWidths; // sums to nBins
  late final List<int> _binToErb; // nBins -> band index

  // Streaming STFT/ISTFT state (libdf DFState equivalent)
  final Float32List _analysisMem = Float32List(hop);
  final Float32List _synthesisMem = Float32List(hop);

  // Feature normalization states (reset per enhance() call)
  late Float32List _erbNormState; // nErb, init linspace(-60,-90)
  late Float32List _unitNormState; // nDf, init linspace(0.001,0.0001)

  final Float64x2List _fftBuf = Float64x2List(nFft);
  Float64List? _ifftOut;

  Future<void> init() async {
    if (_ready) return;
    _window = Float32List(nFft);
    final h = nFft ~/ 2;
    for (var i = 0; i < nFft; i++) {
      final s = math.sin(0.5 * math.pi * (i + 0.5) / h);
      _window[i] = math.sin(0.5 * math.pi * s * s);
    }
    _erbWidths = _computeErbWidths();
    _binToErb = List<int>.filled(nBins, 0);
    var bcsum = 0;
    for (var b = 0; b < nErb; b++) {
      for (var j = 0; j < _erbWidths[b]; j++) {
        _binToErb[bcsum + j] = b;
      }
      bcsum += _erbWidths[b];
    }
    _enc = await _ort.createSessionFromAsset('assets/models/enc.onnx',
        options: OrtSessionOptions());
    _erbDec = await _ort.createSessionFromAsset('assets/models/erb_dec.onnx',
        options: OrtSessionOptions());
    _dfDec = await _ort.createSessionFromAsset('assets/models/df_dec.onnx',
        options: OrtSessionOptions());
    _ready = true;
  }

  bool get isReady => _ready;

  void resetStates() {
    _analysisMem.fillRange(0, _analysisMem.length, 0);
    _synthesisMem.fillRange(0, _synthesisMem.length, 0);
    _erbNormState = Float32List(nErb);
    for (var i = 0; i < nErb; i++) {
      _erbNormState[i] = -60 + (-30) * i / (nErb - 1);
    }
    _unitNormState = Float32List(nDf);
    for (var i = 0; i < nDf; i++) {
      _unitNormState[i] = 0.001 + (0.0001 - 0.001) * i / (nDf - 1);
    }
  }

  // ------------------------------------------------------------------
  // ERB filter bank (port of libDF::erb_fb)
  // ------------------------------------------------------------------
  static double _freq2erb(double f) => 9.265 * math.log(1 + f / (24.7 * 9.265));
  static double _erb2freq(double e) => 24.7 * 9.265 * (math.exp(e / 9.265) - 1);

  List<int> _computeErbWidths() {
    const nyq = sr ~/ 2;
    const freqWidth = sr / nFft; // 50 Hz/bin
    const minNbFreqs = 2;
    final erbLow = _freq2erb(0);
    final erbHigh = _freq2erb(nyq.toDouble());
    final step = (erbHigh - erbLow) / nErb;
    final erb = List<int>.filled(nErb, 0);
    var prevFreq = 0;
    var freqOver = 0;
    for (var i = 1; i <= nErb; i++) {
      final f = _erb2freq(erbLow + i * step);
      final fb = (f / freqWidth).round();
      var nbFreqs = fb - prevFreq - freqOver;
      if (nbFreqs < minNbFreqs) {
        freqOver = minNbFreqs - nbFreqs;
        nbFreqs = minNbFreqs;
      } else {
        freqOver = 0;
      }
      erb[i - 1] = nbFreqs;
      prevFreq = fb;
    }
    erb[nErb - 1] += 1;
    final tooLarge = erb.fold<int>(0, (a, b) => a + b) - nBins;
    if (tooLarge > 0) erb[nErb - 1] -= tooLarge;
    return erb;
  }

  // ------------------------------------------------------------------
  // STFT / ISTFT (ports of libDF frame_analysis / frame_synthesis)
  // ------------------------------------------------------------------

  /// Analyze one hop-sized input chunk. [slot] is the destination frame
  /// index inside the spec buffers.
  void _analysisFrame(Float32List input, int inOff, Float32List specRe,
      Float32List specIm, int slot) {
    final half = nFft - hop; // 480: prev frame * window[0:480)
    for (var i = 0; i < half; i++) {
      _fftBuf[i] = Float64x2((_analysisMem[i] * _window[i]).toDouble(), 0);
    }
    for (var i = 0; i < hop; i++) {
      _fftBuf[half + i] =
          Float64x2((input[inOff + i] * _window[half + i]).toDouble(), 0);
    }
    for (var i = 0; i < hop; i++) {
      _analysisMem[i] = input[inOff + i];
    }
    _fft.inPlaceFft(_fftBuf);
    final base = slot * nBins;
    for (var k = 0; k < nBins; k++) {
      specRe[base + k] = (_fftBuf[k].x * wnorm).toFloat();
      specIm[base + k] = (_fftBuf[k].y * wnorm).toFloat();
    }
  }

  /// Synthesize one frame of hop samples from 481 complex bins.
  void _synthesisFrame(Float32List specRe, Float32List specIm, int slot,
      Float32List out, int outOff) {
    final fb = slot * nBins;
    _fftBuf[0] = Float64x2(specRe[fb].toDouble(), 0);
    for (var k = 1; k < nBins - 1; k++) {
      final re = specRe[fb + k].toDouble();
      final im = specIm[fb + k].toDouble();
      _fftBuf[k] = Float64x2(re, im);
      _fftBuf[nFft - k] = Float64x2(re, -im);
    }
    _fftBuf[nBins - 1] = Float64x2(specRe[fb + nBins - 1].toDouble(), 0);

    _ifftOut = _fft.realInverseFft(_fftBuf.sublist(0));
    for (var i = 0; i < hop; i++) {
      out[outOff + i] =
          (_ifftOut[i] * _window[i] + _synthesisMem[i]).toFloat();
    }
    for (var i = 0; i < hop; i++) {
      _synthesisMem[i] = (_ifftOut[hop + i] * _window[hop + i]).toFloat();
    }
  }

  // ------------------------------------------------------------------
  // Feature extraction (port of df_features). Buffer indices are
  // base-relative slots; states advance sequentially across calls.
  // ------------------------------------------------------------------
  void _computeFeatures(Float32List specRe, Float32List specIm,
      Float32List featErb, Float32List featSpec, int slotStart, int slotEnd) {
    for (var slot = slotStart; slot < slotEnd; slot++) {
      final sbase = slot * nBins;
      var bcsum = 0;
      for (var b = 0; b < nErb; b++) {
        final w = _erbWidths[b];
        var acc = 0.0;
        for (var j = 0; j < w; j++) {
          final idx = sbase + bcsum + j;
          final re = specRe[idx];
          final im = specIm[idx];
          acc += re * re + im * im;
        }
        bcsum += w;
        var v = acc / w;
        v = (v + 1e-10);
        v = math.log(v) / math.ln10 * 10.0; // 10*log10(v + 1e-10)
        final s = _erbNormState[b];
        final ns = v * (1 - alpha) + s * alpha;
        _erbNormState[b] = ns;
        featErb[slot * nErb + b] = ((v - ns) / 40.0).toFloat();
      }
      for (var f = 0; f < nDf; f++) {
        final idx = sbase + f;
        final mag =
            math.sqrt(specRe[idx] * specRe[idx] + specIm[idx] * specIm[idx]);
        final s = _unitNormState[f];
        final ns = mag * (1 - alpha) + s * alpha;
        _unitNormState[f] = ns;
        final g = 1.0 / math.sqrt(ns);
        featSpec[slot * nDf * 2 + f] = (specRe[idx] * g).toFloat();
        featSpec[slot * nDf * 2 + nDf + f] = (specIm[idx] * g).toFloat();
      }
    }
  }

  // ------------------------------------------------------------------
  // ONNX plumbing
  // ------------------------------------------------------------------
  static Float32List _flat(dynamic data) {
    if (data is Float32List) return data;
    if (data is Float64List) return Float32List.fromList(data);
    if (data is List) {
      final out = Float32List(data.length);
      for (var i = 0; i < data.length; i++) {
        out[i] = (data[i] as num).toDouble();
      }
      return out;
    }
    throw StateError('Unsupported OrtValue payload: ${data.runtimeType}');
  }

  /// Run enc/erb_dec/df_dec for one chunk and write enhanced spectra.
  ///
  /// Buffers are base-relative: absolute frame t lives at slot t-base.
  /// [frameStart, frameStart+chunk) are the absolute frames to keep.
  Future<void> _runChunk(
    Float32List specRe,
    Float32List specIm,
    Float32List featErb,
    Float32List featSpec,
    int base,
    int computed, // absolute frame count computed so far
    int totalFrames,
    int frameStart,
    int chunk,
    double attenLimDb,
    Float32List enhRe,
    Float32List enhIm,
  ) async {
    final seqStart = math.max(0, frameStart - overlapFrames);
    final seqEnd = math.min(totalFrames, frameStart + chunk + convLookahead);
    final T = seqEnd - seqStart;
    final keepFrom = frameStart - seqStart;

    // feat'[i] = feat[seqStart + i + convLookahead]; zeros beyond range.
    final erbIn = Float32List(T * nErb);
    final specIn = Float32List(T * nDf * 2); // [2,T,96]: re plane, im plane
    for (var i = 0; i < T; i++) {
      final src = seqStart + i + convLookahead;
      if (src >= 0 && src < computed) {
        final sb = (src - base) * nErb;
        erbIn.setRange(i * nErb, (i + 1) * nErb,
            featErb.sublist(sb, sb + nErb));
        final fb = (src - base) * nDf * 2;
        for (var f = 0; f < nDf; f++) {
          specIn[i * nDf + f] = featSpec[fb + f];
          specIn[T * nDf + i * nDf + f] = featSpec[fb + nDf + f];
        }
      }
    }

    final vErb = await OrtValue.fromList(erbIn, [1, 1, T, nErb]);
    final vSpec = await OrtValue.fromList(specIn, [1, 2, T, nDf]);
    final encOut =
        await _enc!.run({'feat_erb': vErb, 'feat_spec': vSpec});
    await vErb.dispose();
    await vSpec.dispose();

    Future<Float32List> flat(String name) async =>
        _flat(await encOut[name]!.asFlattenedList());

    final e0 = await flat('e0'); // [1,64,T,32]
    final e1 = await flat('e1'); // [1,64,T,16]
    final e2 = await flat('e2'); // [1,64,T,8]
    final e3 = await flat('e3'); // [1,64,T,8]
    final emb = await flat('emb'); // [1,T,512]
    final c0 = await flat('c0'); // [1,64,T,96]
    for (final o in encOut.values) {
      await o.dispose();
    }

    final vEmb = await OrtValue.fromList(emb, [1, T, 512]);
    final vE3 = await OrtValue.fromList(e3, [1, 64, T, 8]);
    final vE2 = await OrtValue.fromList(e2, [1, 64, T, 8]);
    final vE1 = await OrtValue.fromList(e1, [1, 64, T, 16]);
    final vE0 = await OrtValue.fromList(e0, [1, 64, T, 32]);
    final erbOut = await _erbDec!.run(
        {'emb': vEmb, 'e3': vE3, 'e2': vE2, 'e1': vE1, 'e0': vE0});
    for (final v in [vE3, vE2, vE1, vE0]) {
      await v.dispose();
    }
    final m = _flat(await erbOut['m']!.asFlattenedList()); // [1,1,T,32]
    await erbOut['m']!.dispose();

    final vC0 = await OrtValue.fromList(c0, [1, 64, T, nDf]);
    final dfOut = await _dfDec!.run({'emb': vEmb, 'c0': vC0});
    await vEmb.dispose();
    await vC0.dispose();
    final coefs = _flat(await dfOut['coefs']!.asFlattenedList()); // [1,T,96,10]
    await dfOut['coefs']!.dispose();

    final lim = attenLimDb > 0 ? math.pow(10.0, -attenLimDb / 20.0).toDouble() : 0.0;
    final wet = 1.0 - lim;

    double specAt(int t, int f, bool im) {
      final idx = (t - base) * nBins + f;
      return im ? specIm[idx] : specRe[idx];
    }

    for (var j = 0; j < chunk; j++) {
      final p = keepFrom + j;
      final t = frameStart + j;
      final obase = j * nBins;
      final mBase = p * nErb;
      final cBase = p * nDf * (dfOrder * 2);

      // Deep filtering on bins [0, nDf)
      for (var f = 0; f < nDf; f++) {
        var re = 0.0, im = 0.0;
        for (var n = 0; n < dfOrder; n++) {
          final ti = t - dfLookahead + n;
          double xr = 0, xi = 0;
          if (ti >= base && ti < computed) {
            final sb = (ti - base) * nBins + f;
            xr = specRe[sb];
            xi = specIm[sb];
          }
          final ci = cBase + f * (dfOrder * 2) + n * 2;
          final cr = coefs[ci];
          final cim = coefs[ci + 1];
          re += xr * cr - xi * cim;
          im += xr * cim + xi * cr;
        }
        enhRe[obase + f] = (re * wet + specAt(t, f, false) * lim).toFloat();
        enhIm[obase + f] = (im * wet + specAt(t, f, true) * lim).toFloat();
      }
      // ERB mask on bins [nDf, nBins)
      for (var f = nDf; f < nBins; f++) {
        final g = m[mBase + _binToErb[f]];
        final gg = g * wet + lim;
        enhRe[obase + f] = (specAt(t, f, false) * gg).toFloat();
        enhIm[obase + f] = (specAt(t, f, true) * gg).toFloat();
      }
    }
  }

  /// Enhance a whole mono 48 kHz Float32 buffer; returns same-length audio.
  /// [attenLimDb]: maximum noise attenuation in dB derived from the
  /// denoise-strength slider (0 = bypass, ~35 = strongest).
  Future<Float32List> enhance(
    Float32List pcm, {
    required double attenLimDb,
    void Function(double progress)? onProgress,
  }) async {
    await init();
    resetStates();

    final origLen = pcm.length;
    final paddedLen = origLen + nFft;
    final nFrames = paddedLen ~/ hop;
    if (nFrames <= 0) return Float32List.fromList(pcm);

    final padded = Float32List(paddedLen);
    padded.setRange(0, origLen, pcm);

    // Rolling buffers; capacity must cover [frameStart-overlap, need).
    const cap = chunkFrames + overlapFrames + convLookahead + 8;
    final specRe = Float32List(cap * nBins);
    final specIm = Float32List(cap * nBins);
    final featErb = Float32List(cap * nErb);
    final featSpec = Float32List(cap * nDf * 2);
    final enhRe = Float32List(chunkFrames * nBins);
    final enhIm = Float32List(chunkFrames * nBins);
    final synth = Float32List(nFrames * hop);

    var base = 0; // absolute frame index of buffer slot 0
    var computed = 0; // absolute index of next uncomputed frame
    var synthFrame = 0;

    while (synthFrame < nFrames) {
      final chunk = math.min(chunkFrames, nFrames - synthFrame);
      final need = math.min(nFrames, synthFrame + chunk + convLookahead);
      final wantBase = math.max(0, synthFrame - overlapFrames);

      if (wantBase > base) {
        // Slide window: move frames [wantBase, computed) to the front.
        final keepCnt = computed - wantBase;
        if (keepCnt > 0) {
          for (var i = 0; i < keepCnt; i++) {
            final dst = i * nBins;
            final src = (wantBase - base + i) * nBins;
            specRe.setRange(dst, dst + nBins, specRe.sublist(src, src + nBins));
            specIm.setRange(dst, dst + nBins, specIm.sublist(src, src + nBins));
            final df = i * nErb;
            final sf = (wantBase - base + i) * nErb;
            featErb.setRange(df, df + nErb, featErb.sublist(sf, sf + nErb));
            final dg = i * nDf * 2;
            final sg = (wantBase - base + i) * nDf * 2;
            featSpec.setRange(dg, dg + nDf * 2,
                featSpec.sublist(sg, sg + nDf * 2));
          }
        }
        base = wantBase;
      }

      // Compute spec+features up to `need`.
      while (computed < need) {
        final end = math.min(need, computed + cap - (computed - base));
        for (var f = computed; f < end; f++) {
          _analysisFrame(padded, f * hop, specRe, specIm, f - base);
        }
        _computeFeatures(specRe, specIm, featErb, featSpec,
            computed - base, end - base);
        computed = end;
      }

      await _runChunk(specRe, specIm, featErb, featSpec, base, computed,
          nFrames, synthFrame, chunk, attenLimDb, enhRe, enhIm);

      for (var j = 0; j < chunk; j++) {
        _synthesisFrame(enhRe, enhIm, j, synth, (synthFrame + j) * hop);
      }
      synthFrame += chunk;
      onProgress?.call(synthFrame / nFrames);
    }

    final out = Float32List(origLen);
    out.setRange(0, origLen, synth.sublist(hop, hop + origLen));
    return out;
  }
}
