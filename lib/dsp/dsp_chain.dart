import 'dart:math' as math;
import 'dart:typed_data';

/// Broadcast post-processing chain for Naqaa:
///   75 Hz high-pass -> de-esser (5.5-9 kHz) -> 3.5 kHz presence ->
///   -16 LUFS loudness normalization -> -1.0 dBTP lookahead limiter.
class Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  double x1 = 0, x2 = 0, y1 = 0, y2 = 0;

  void reset() {
    x1 = x2 = y1 = y2 = 0;
  }

  double process(double x) {
    final y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1;
    x1 = x;
    y2 = y1;
    y1 = y;
    return y;
  }

  void processInto(Float32List src, int srcOff, Float32List dst, int dstOff,
      int len) {
    for (var i = 0; i < len; i++) {
      dst[dstOff + i] = process(src[srcOff + i]);
    }
  }
}

class BiquadDesigner {
  static const double pi = math.pi;

  /// RBJ high-pass, Q = 1/sqrt(2) (Butterworth).
  static Biquad highPass(double sr, double fc) {
    final w0 = 2 * pi * fc / sr;
    final cw = math.cos(w0), sw = math.sin(w0);
    final q = 1 / math.sqrt2;
    final alpha = sw / (2 * q);
    final a0 = 1 + alpha;
    final b = Biquad()
      ..b0 = (1 + cw) / 2 / a0
      ..b1 = -(1 + cw) / a0
      ..b2 = (1 + cw) / 2 / a0
      ..a1 = -2 * cw / a0
      ..a2 = (1 - alpha) / a0;
    return b;
  }

  /// RBJ low-pass, Q = 1/sqrt(2).
  static Biquad lowPass(double sr, double fc) {
    final w0 = 2 * pi * fc / sr;
    final cw = math.cos(w0), sw = math.sin(w0);
    final q = 1 / math.sqrt2;
    final alpha = sw / (2 * q);
    final a0 = 1 + alpha;
    return Biquad()
      ..b0 = (1 - cw) / 2 / a0
      ..b1 = (1 - cw) / a0
      ..b2 = (1 - cw) / 2 / a0
      ..a1 = -2 * cw / a0
      ..a2 = (1 - alpha) / a0;
  }

  /// RBJ peaking EQ.
  static Biquad peaking(double sr, double fc, double gainDb, double q) {
    final a = math.pow(10.0, gainDb / 40.0);
    final w0 = 2 * pi * fc / sr;
    final cw = math.cos(w0), sw = math.sin(w0);
    final alpha = sw / (2 * q);
    final a0 = 1 + alpha / a;
    return Biquad()
      ..b0 = (1 + alpha * a) / a0
      ..b1 = -2 * cw / a0
      ..b2 = (1 - alpha * a) / a0
      ..a1 = -2 * cw / a0
      ..a2 = (1 - alpha / a) / a0;
  }

  /// RBJ high-shelf (for K-weighting stage 2: +4 dB above ~1.5 kHz).
  static Biquad highShelf(double sr, double fc, double gainDb) {
    final a = math.pow(10.0, gainDb / 40.0);
    final w0 = 2 * pi * fc / sr;
    final cw = math.cos(w0), sw = math.sin(w0);
    final alpha = sw / 2 * math.sqrt(2); // S=1
    final a0 = (a + 1) + (a - 1) * cw + 2 * math.sqrt(a) * alpha;
    final b0 = a * ((a + 1) - (a - 1) * cw + 2 * math.sqrt(a) * alpha);
    final b1 = 2 * a * ((a - 1) - (a + 1) * cw);
    final b2 = a * ((a + 1) - (a - 1) * cw - 2 * math.sqrt(a) * alpha);
    final a1 = -2 * ((a - 1) + (a + 1) * cw);
    final a2 = (a + 1) + (a - 1) * cw - 2 * math.sqrt(a) * alpha;
    return Biquad()
      ..b0 = b0 / a0
      ..b1 = b1 / a0
      ..b2 = b2 / a0
      ..a1 = a1 / a0
      ..a2 = a2 / a0;
  }
}

class BroadcastChain {
  BroadcastChain({required this.sampleRate});

  final int sampleRate;

  late final Biquad _hpf75 = BiquadDesigner.highPass(sampleRate.toDouble(), 75);
  late final Biquad _deessLp = BiquadDesigner.lowPass(sampleRate.toDouble(), 5500);
  late final Biquad _deessHp = BiquadDesigner.highPass(sampleRate.toDouble(), 5500);
  late final Biquad _presence =
      BiquadDesigner.peaking(sampleRate.toDouble(), 3500, 2.0, 0.9);
  // K-weighting (ITU-R BS.1770 approximation)
  late final Biquad _kHp = BiquadDesigner.highPass(sampleRate.toDouble(), 38);
  late final Biquad _kShelf = BiquadDesigner.highShelf(sampleRate.toDouble(), 1500, 4.0);

  /// De-esser state
  double _deessEnv = 0;

  /// Process a mono buffer in place.
  void process(Float32List data) {
    _deessEnv = 0;
    // 1) 75 Hz high-pass (two cascaded biquads for steeper rumble cut)
    final hpf2 = BiquadDesigner.highPass(sampleRate.toDouble(), 75);
    for (var i = 0; i < data.length; i++) {
      data[i] = _hpf75.process(hpf2.process(data[i]).toDouble());
    }

    // 2) De-esser + presence via split band
    _deess(data);

    // 3) Gentle presence boost
    for (var i = 0; i < data.length; i++) {
      data[i] = _presence.process(data[i]);
    }

    // 4) Loudness normalize to -16 LUFS
    final gain = _loudnessGainDb(data);
    final g = math.pow(10.0, gain / 20.0);
    if ((g - 1.0).abs() > 1e-4) {
      // smooth gain ramp over 50 ms to avoid level jumps
      final ramp = (sampleRate * 0.05).round();
      for (var i = 0; i < data.length; i++) {
        final t = ramp > 0 ? math.min(1.0, i / ramp) : 1.0;
        data[i] = data[i] * (1 + (g - 1) * t);
      }
    }

    // 5) True-peak-ish limiter at -1.0 dBTP
    _limit(data, math.pow(10.0, -1.0 / 20.0).toDouble());
  }

  // ------------------------------------------------------------------
  void _deess(Float32List data) {
    // Envelope follower on the >5.5 kHz band; compress when sibilant.
    const threshold = 0.02; // ~-34 dBFS band envelope
    const maxReductionDb = 8.0;
    const attack = 0.5, release = 0.995;
    var env = _deessEnv;
    final n = data.length;
    // Process in one pass: split -> envelope -> gain -> recombine.
    // To keep memory low we do it sample-by-sample.
    for (var i = 0; i < n; i++) {
      final x = data[i];
      final lo = _deessLp.process(x);
      final hi = _deessHp.process(x);
      final a = hi.abs();
      env = a > env ? env + (a - env) * attack : env + (a - env) * (1 - release);
      // gain reduction: 0 dB below threshold, up to maxReductionDb above
      var red = 0.0;
      if (env > threshold) {
        final over = env / threshold;
        red = math.min(maxReductionDb, 20 * math.log(over) / math.ln10);
      }
      final gr = math.pow(10.0, -red / 20.0);
      data[i] = lo + hi * gr;
    }
    _deessEnv = env;
  }

  // ------------------------------------------------------------------
  double _loudnessGainDb(Float32List data) {
    // BS.1770-style: K-weight, then gated mean-square over 400 ms blocks.
    const block = 19200; // 400 ms @48k
    const hopB = 14400; // 75% overlap -> 100 ms hop
    final kbuf = Float32List(block);
    var sum = 0.0;
    var count = 0;
    var pos = 0;
    while (pos + block <= data.length) {
      var ms = 0.0;
      for (var i = 0; i < block; i++) {
        final x = _kShelf.process(_kHp.process(data[pos + i]).toDouble());
        kbuf[i] = x;
        ms += x * x;
      }
      final blockMs = ms / block;
      final lufs = -0.691 + 10 * math.log(math.max(blockMs, 1e-12)) / math.ln10;
      if (lufs > -70) {
        sum += blockMs;
        count++;
      }
      pos += hopB;
    }
    if (count == 0) return 0;
    final integratedMs = sum / count;
    final lufs = -0.691 + 10 * math.log(math.max(integratedMs, 1e-12)) / math.ln10;
    return -16.0 - lufs;
  }

  // ------------------------------------------------------------------
  void _limit(Float32List data, double ceiling) {
    // Lookahead peak limiter: block-wise peak detection (~5 ms lookahead),
    // instant attack, ~80 ms release smoothing.
    const lookahead = 240; // 5 ms @48k
    const release = 0.9995;
    final n = data.length;
    final nBlocks = (n + lookahead - 1) ~/ lookahead;
    final blockGain = Float32List(nBlocks);
    for (var b = 0; b < nBlocks; b++) {
      var peak = 0.0;
      final end = math.min(n, (b + 1) * lookahead);
      for (var i = b * lookahead; i < end; i++) {
        final p = data[i].abs();
        if (p > peak) peak = p;
      }
      blockGain[b] = peak > ceiling ? ceiling / peak : 1.0;
    }
    var gain = 1.0;
    for (var i = 0; i < n; i++) {
      final target = blockGain[i ~/ lookahead];
      if (target < gain) {
        gain = target;
      } else {
        gain += (target - gain) * (1 - release);
      }
      data[i] = data[i] * gain;
    }
  }
}
