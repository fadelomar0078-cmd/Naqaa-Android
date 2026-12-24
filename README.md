# نقاء (Naqaa)

Offline on-device speech enhancement for **Misurata Local Radio (FM 99.9)** —
lead engineer: المهندس فضل الله أبوشعالة (Eng. Fadlallah Abushaala).

Naqaa cleans heavy street, wind and crowd noise directly on the phone — no
internet required — using a DeepFilterNet3 neural network exported to ONNX,
followed by a broadcast-grade DSP chain.

## Features

- **AI denoising** — DeepFilterNet3 ONNX models run fully offline via ONNX
  Runtime; Dry/Wet strength slider (0–100%) keeps the voice natural.
- **Broadcast DSP** — 75 Hz high-pass, de-esser (5.5–9 kHz), 3.5 kHz presence
  boost, -16 LUFS loudness normalization, -1.0 dBTP true-peak limiter.
- **Field recorder** — mic capture with live dB meter and pause/resume.
- **File import** — WAV, MP3, M4A, OGG, AAC, MP4 via file picker.
- **Presets** — Field Report, Interview, Podcast, Heavy Street Noise.
- **Instant A/B** — synchronized Original / Cleaned toggle with waveform.
- **Export & share** — WAV 16/24-bit @ 48 kHz or MP3 192/320 kbps with
  embedded station metadata; one-tap share to studio.
- **Arabic RTL UI** (default) with instant English (LTR) toggle; Cairo font.

## Build

The APK is built in the cloud by GitHub Actions:
`.github/workflows/build_apk.yml` → artifact `Naqaa.apk`.

## License

Internal station tool — Misurata Local Radio.
