# Naqaa (نقاء) — Misurata Local Radio App

Offline on-device speech enhancement for Android (FM 99.9 Misurata Local Radio,
lead engineer Eng. Fadlallah Abushaala).

## Project layout

- `lib/dsp/df_engine.dart` — libDF algorithm port + ONNX orchestration
  (DeepFilterNet3: enc → erb_dec + df_dec → ERB gain → synthesis).
- `lib/dsp/dsp_chain.dart` — broadcast chain: HPF 75 Hz, de-esser 5.5–9 kHz,
  presence 3.5 kHz, -16 LUFS loudness (BS.1770 K-weighting), -1 dBTP limiter.
- `lib/dsp/media.dart` — WAV decode/encode via ffmpeg_kit, MP3 via LAME,
  metadata tagging (title/artist "Misurata Local Radio (FM 99.9)"/comment "Naqaa").
- `lib/ui/` — studio, recorder, waveform, about dialog. AR (RTL) default with
  instant EN toggle persisted in SharedPreferences.
- `assets/models/` — ONNX graphs enc/erb_dec/df_dec (~8.6 MB).
- `assets/branding/` — logo, Cairo fonts, icon sources.
- `tools/` — Python scripts used to export ONNX models from the local
  DeepFilterNet3 checkpoint and generate icon assets.

## Build model

Flutter SDK is NOT installed locally — the APK is built in GitHub Actions
(.github/workflows/build_apk.yml), which runs `flutter create` to scaffold
android/, applies flutter_launcher_icons, patches the manifest
(label "نقاء" + permissions), and uploads `Naqaa.apk` as an artifact.

To build locally in future: install Flutter, `flutter create --platforms=android
--org com.naqaa --project-name naqaa .`, then `flutter pub get`,
`dart run flutter_launcher_icons`, `flutter build apk --release`.

## Audio parameters (match DeepFilterNet3 sr=48000)

fft_size 960, hop_size 480, lookahead 2, nb_df 96, erb bands 32,
DF order 5, LSTFT, unit-norm, real-imag normalized, lsnr range [-15, 35].
