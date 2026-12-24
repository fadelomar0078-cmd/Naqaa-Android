"""Export DeepFilterNet3 to ONNX (enc / erb_dec / df_dec) for ONNX Runtime Mobile.

Run with the D:\\Naqaa venv python which has torch + deepfilternet installed.
"""
import os
import sys
import types
import typing

# --- torchaudio >= 2.9 removed torchaudio.backend.common -------------------
try:
    import torchaudio.backend.common  # noqa: F401
except Exception:
    backend = types.ModuleType("torchaudio.backend")
    common = types.ModuleType("torchaudio.backend.common")

    class AudioMetaData(typing.NamedTuple):
        sample_rate: int
        num_frames: int
        num_channels: int
        bits_per_sample: int
        encoding: str

    common.AudioMetaData = AudioMetaData
    backend.common = common
    sys.modules["torchaudio.backend"] = backend
    sys.modules["torchaudio.backend.common"] = common

MODEL_DIR = r"C:\Users\pc\AppData\Local\Naqaa\models\DeepFilterNet3"
OUT_DIR = r"D:\Naqaa_Android\assets\models"

sys.argv = [
    "export.py",
    MODEL_DIR,
    OUT_DIR,
    "--no-check",
    "--opset",
    "17",
]

from df.scripts import export as df_export  # noqa: E402

# torch 2.16 dropped torch.jit.script; force the eager ONNX export path.
_orig_export_impl = df_export.export_impl


def _no_jit_export_impl(*args, **kwargs):
    kwargs["jit"] = False
    return _orig_export_impl(*args, **kwargs)


df_export.export_impl = _no_jit_export_impl

# git binary isn't on PATH inside this venv shell; the hash is cosmetic.
import df.logger as _df_logger  # noqa: E402

_df_logger.get_commit_hash = lambda: None  # type: ignore[attr-defined]

# main() reads a parsed argparse namespace; replicate its body instead.
from df.enhance import init_df  # noqa: E402
from pathlib import Path  # noqa: E402
import torch  # noqa: E402

model, df_state, _ = init_df(
    MODEL_DIR,
    post_filter=False,
    log_level="WARNING",
    log_file=None,
    config_allow_defaults=True,
    epoch="best",
)
with torch.no_grad():
    df_export.export(model, OUT_DIR, df_state=df_state, opset=17, check=False, simplify=False)
print("DONE")
