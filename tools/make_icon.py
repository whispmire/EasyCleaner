"""App icon from design/logo.png: cleans the ragged edge of the cut-out and puts it on a light card."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

root = Path(__file__).resolve().parent.parent
S = 1024
a = np.array(Image.open(root / "design/logo.png").convert("RGBA"))
core = Image.fromarray(((a[..., 3] > 200) * 255).astype("uint8")).filter(ImageFilter.MedianFilter(9)).filter(ImageFilter.MinFilter(5))
inside = np.array(core) > 0
# spread the clean colours outwards, so the smooth edge has no stray pixels
pre = np.dstack([a[..., :3] * inside[..., None], inside * 255]).astype("uint8")
blur = np.dstack([np.array(Image.fromarray(pre[..., i]).filter(ImageFilter.BoxBlur(5))) for i in range(4)]).astype(float)
spread = blur[..., :3] * 255 / np.maximum(blur[..., 3:], 1)
rgb = np.where(inside[..., None], a[..., :3], spread.clip(0, 255))
alpha = np.array(core.filter(ImageFilter.GaussianBlur(1.6)))
logo = Image.fromarray(np.dstack([rgb, alpha]).astype("uint8"), "RGBA")
logo = logo.crop(logo.getbbox())
side = max(logo.size)
mark = Image.new("RGBA", (side, side), (0, 0, 0, 0))
mark.paste(logo, ((side - logo.width) // 2, (side - logo.height) // 2))
folder = root / "EasyCleaner/Assets.xcassets/Logo.imageset"
folder.mkdir(exist_ok=True)
mark.resize((600, 600), Image.LANCZOS).save(folder / "logo.png")

y, x = np.mgrid[0:S, 0:S] / S
t = ((x + y) / 2)[..., None]
bg = Image.fromarray(((1 - t) * np.array([255, 255, 255]) + t * np.array([222, 226, 255])).astype("uint8")).convert("RGBA")
h = 800
logo = logo.resize((round(logo.width * h / logo.height), h), Image.LANCZOS)
pos = ((S - logo.width) // 2, (S - h) // 2 - 6)
shadow = Image.new("RGBA", (S, S), (40, 30, 140, 0))
soft = Image.new("RGBA", logo.size, (40, 30, 140, 0))
soft.putalpha(logo.getchannel("A").point(lambda v: int(v * .3)))
shadow.paste(soft, (pos[0], pos[1] + 22))
icon = Image.alpha_composite(bg, shadow.filter(ImageFilter.GaussianBlur(26)))
icon.alpha_composite(logo, pos)
icon.convert("RGB").save(root / "EasyCleaner/Assets.xcassets/AppIcon.appiconset/icon.png")
