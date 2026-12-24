"""Generate Android mipmap launcher icons from assets/branding/logo.png."""
import os
from PIL import Image

SRC = r"D:\Naqaa_Android\assets\branding\logo.png"
OUT = r"D:\Naqaa_Android\android\app\src\main\res"
NAVY = (0x26, 0x32, 0x3F, 255)

# density -> (legacy icon size, adaptive foreground size)
SIZES = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}
ADAPTIVE = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}

logo = Image.open(SRC).convert("RGBA")

for dpi, size in SIZES.items():
    d = os.path.join(OUT, f"mipmap-{dpi}")
    os.makedirs(d, exist_ok=True)
    # legacy icon: navy background + centered logo at ~78%
    canvas = Image.new("RGBA", (size, size), NAVY)
    inner = int(size * 0.78)
    lg = logo.resize((inner, inner), Image.LANCZOS)
    off = (size - inner) // 2
    canvas.paste(lg, (off, off), lg)
    canvas.save(os.path.join(d, "ic_launcher.png"))
    # round icon variant
    mask = Image.new("L", (size, size), 0)
    from PIL import ImageDraw
    ImageDraw.Draw(mask).ellipse((0, 0, size, size), fill=255)
    round_icon = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    round_icon.paste(canvas, (0, 0), mask)
    round_icon.save(os.path.join(d, "ic_launcher_round.png"))

# adaptive icon foreground (logo only, transparent bg)
for dpi, size in ADAPTIVE.items():
    d = os.path.join(OUT, f"mipmap-{dpi}")
    os.makedirs(d, exist_ok=True)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    inner = int(size * 0.62)
    lg = logo.resize((inner, inner), Image.LANCZOS)
    off = (size - inner) // 2
    canvas.paste(lg, (off, off), lg)
    canvas.save(os.path.join(d, "ic_launcher_foreground.png"))

# adaptive icon xml + values
for dpi in SIZES:
    xml_dir = os.path.join(OUT, f"mipmap-{dpi}")
    with open(os.path.join(xml_dir, "ic_launcher.xml"), "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@color/ic_launcher_background"/>\n'
            '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
            '</adaptive-icon>\n'
        )

values = os.path.join(OUT, "values")
os.makedirs(values, exist_ok=True)
with open(os.path.join(values, "ic_launcher_background.xml"), "w") as f:
    f.write(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<resources>\n'
        '    <color name="ic_launcher_background">#26323F</color>\n'
        '</resources>\n'
    )

print("icons generated")
