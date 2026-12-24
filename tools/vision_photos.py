"""Real photos bundled with scikit-image, each with variants like a second shot of the same scene."""
import sys
from pathlib import Path

from PIL import Image, ImageEnhance
from skimage import data

out = Path(sys.argv[1])
out.mkdir(exist_ok=True)
for name in ["astronaut", "chelsea", "coffee", "rocket", "camera", "coins", "page", "clock"]:
    try:
        im = Image.fromarray(getattr(data, name)()).convert("RGB")
    except Exception as e:
        print("skip", name, e)
        continue
    w, h = im.size
    im.save(out / f"{name}__a.jpg", quality=92)
    im.crop((int(w * .06), int(h * .05), w, h)).save(out / f"{name}__shift.jpg", quality=90)
    im.rotate(4, resample=Image.BICUBIC).crop((int(w * .08), int(h * .08), int(w * .92), int(h * .92))).save(out / f"{name}__tilt.jpg", quality=90)
    ImageEnhance.Brightness(im.crop((int(w * .1), int(h * .1), int(w * .9), int(h * .9)))).enhance(1.2).save(out / f"{name}__zoom.jpg", quality=90)


def dhash(path):
    """Same idea as ImageMath.dHash in the app."""
    p = list(Image.open(path).convert("L").resize((9, 8), Image.BOX).tobytes())
    return [p[y * 9 + x] > p[y * 9 + x + 1] for y in range(8) for x in range(8)]


files = sorted(out.glob("*.jpg"))
hashes = {f.stem: dhash(f) for f in files}
for f in files:
    scene, variant = f.stem.split("__")
    if variant != "a":
        print("bits", sum(x != y for x, y in zip(hashes[f.stem], hashes[scene + "__a"])), f.stem)
