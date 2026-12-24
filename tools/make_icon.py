"""Makes the app icon and the in-app logo from design/logo.png."""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
root = Path(__file__).resolve().parent.parent
assets = root / "HeronaCleaner/Assets.xcassets"
im = Image.open(root / "design/logo.png").convert("RGB")
# outside white -> transparent; the white mountains inside the picture stay white
seed = im.convert("L").point(lambda v: 255 if v > 236 else 0)
for p in [(1, 1), (1022, 1), (1, 1022), (1022, 1022)]:
    ImageDraw.floodfill(seed, p, 128)
near = Image.fromarray(((np.array(seed) == 128) * 255).astype("uint8")).filter(ImageFilter.MaxFilter(7))
a = np.array(im)
lum = np.array(im.convert("L")).astype(int)
n = np.array(near) > 0
alpha = np.where(n, 255 - np.clip(lum - 6, 0, 249) * 255 // 249, 255).clip(0, 255)
rgb = np.where(n[..., None], 10, a)
logo = Image.fromarray(np.dstack([rgb, alpha]).astype("uint8"), "RGBA")
logo = logo.crop(logo.getbbox())
side = max(logo.size)
mark = Image.new("RGBA", (side, side), (0, 0, 0, 0))
mark.paste(logo, ((side - logo.width) // 2, (side - logo.height) // 2))
mark.resize((600, 600), Image.LANCZOS).save(assets / "Logo.imageset/logo.png")

icon = Image.new("RGB", (1024, 1024), "white")
k = 860 / logo.height
l = logo.resize((round(logo.width * k), 860), Image.LANCZOS)
icon.paste(l, ((1024 - l.width) // 2 + 6, 82), l)
icon.save(assets / "AppIcon.appiconset/icon.png")
