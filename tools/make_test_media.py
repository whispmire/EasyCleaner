"""Creates synthetic test media for the CI simulator self-test (tests/media).

Photos (imported in name order, so creation dates follow that order):
  01_unrelated_a      - unrelated scene
  02_scene            - base scene
  03_scene_similar1   - same scene, shifted + brighter      -> similar to 02
  04_scene_similar2   - same scene, slight crop/rotation    -> similar to 02
  05_scene_duplicate  - 02 re-encoded at other quality      -> duplicate of 02
  06_unrelated_b, 07_unrelated_c - unrelated scenes
  10_burst_a, 11_burst_b, 12_burst_blur - one scene; b: a small object moved, blur: out of focus
                                -> one similar group, never duplicates, blur is never the best
  13_scene_small      - 02 at half size, far from it in the library -> duplicate of 02
Video: 08_video.mov - 1080p H.264, 8 s, display-rotated 90 degrees, with audio.
       09_hdr.mov   - 1080p HEVC Main10 HLG (HDR), 3 s.
"""
import random
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("tests/media")
out.mkdir(parents=True, exist_ok=True)
W, H = 1600, 1200


def scene(seed: int) -> Image.Image:
    rnd = random.Random(seed)
    top = tuple(rnd.randint(40, 220) for _ in range(3))
    bottom = tuple(rnd.randint(20, 200) for _ in range(3))
    img = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(img)
    for y in range(H):
        t = y / H
        d.line([(0, y), (W, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    for _ in range(rnd.randint(14, 24)):
        x0, y0 = rnd.randint(-100, W), rnd.randint(-100, H)
        w, h = rnd.randint(80, 600), rnd.randint(80, 600)
        color = tuple(rnd.randint(0, 255) for _ in range(3))
        kind = rnd.choice(["ellipse", "rect", "poly"])
        if kind == "ellipse":
            d.ellipse((x0, y0, x0 + w, y0 + h), fill=color)
        elif kind == "rect":
            d.rectangle((x0, y0, x0 + w, y0 + h), fill=color)
        else:
            d.polygon([(x0, y0), (x0 + w, y0 + rnd.randint(0, h)), (x0 + rnd.randint(0, w), y0 + h)], fill=color)
    return img.filter(ImageFilter.GaussianBlur(1.2))


base = scene(7)
scene(101).save(out / "01_unrelated_a.jpg", quality=92)
base.save(out / "02_scene.jpg", quality=92)

s1 = base.transform(base.size, Image.AFFINE, (1, 0, 25, 0, 1, 18), resample=Image.BICUBIC)
ImageEnhance.Brightness(s1).enhance(1.08).save(out / "03_scene_similar1.jpg", quality=90)

s2 = base.rotate(2.5, resample=Image.BICUBIC).crop((50, 40, W - 50, H - 40)).resize((W, H))
s2.save(out / "04_scene_similar2.jpg", quality=90)

base.save(out / "05_scene_duplicate.jpg", quality=80)
scene(202).save(out / "06_unrelated_b.jpg", quality=92)
scene(303).save(out / "07_unrelated_c.jpg", quality=92)

burst = scene(404)
burst.save(out / "10_burst_a.jpg", quality=92)
b = burst.copy()
ImageDraw.Draw(b).ellipse((760, 560, 830, 630), fill=(250, 250, 250))
b.save(out / "11_burst_b.jpg", quality=92)
burst.filter(ImageFilter.GaussianBlur(9)).save(out / "12_burst_blur.jpg", quality=92)
base.resize((W // 2, H // 2), Image.LANCZOS).save(out / "13_scene_small.jpg", quality=85)

ffmpeg = shutil.which("ffmpeg")
if not ffmpeg:
    sys.exit("ffmpeg not found")
tmp = out / "_tmp.mp4"
subprocess.run([ffmpeg, "-y", "-loglevel", "error",
                "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=30",
                "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
                "-t", "8", "-c:v", "libx264", "-b:v", "9M", "-pix_fmt", "yuv420p",
                "-c:a", "aac", "-b:a", "128k", str(tmp)], check=True)
subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-display_rotation", "90", "-i", str(tmp),
                "-c", "copy", str(out / "08_video.mov")], check=True)
subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=30",
                "-t", "3", "-vf", "format=yuv420p10le", "-c:v", "libx265", "-b:v", "8M", "-tag:v", "hvc1",
                "-x265-params", "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc",
                "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc",
                str(out / "09_hdr.mov")], check=True)
tmp.unlink()


def clip(name, *args):
    subprocess.run([ffmpeg, "-y", "-loglevel", "error", *args, str(out / name)], check=True)


def pattern(size, rate=30):
    return ["-f", "lavfi", "-i", f"testsrc2=size={size}:rate={rate}"]


# 20-27: shapes, frame rates and sound that differ from an ordinary clip.
H264 = ["-c:v", "libx264", "-pix_fmt", "yuv420p"]
clip("20_60fps_silent.mov", *pattern("1280x720", 60), "-t", "2", *H264, "-b:v", "5M")
clip("21_square.mov", *pattern("722x722"), "-t", "2", *H264, "-b:v", "3M")
clip("22_4k_hevc.mov", *pattern("3840x2160"), "-t", "2", "-c:v", "libx265", "-b:v", "12M", "-tag:v", "hvc1",
     "-pix_fmt", "yuv420p", "-x265-params", "log-level=error")
clip("23_short.mov", *pattern("1280x720"), "-t", "0.5", *H264, "-b:v", "5M")
clip("24_small_mono.mp4", *pattern("640x360"), "-f", "lavfi", "-i", "sine=frequency=300:sample_rate=22050", "-t", "4",
     *H264, "-b:v", "250k", "-c:a", "aac", "-ac", "1")
clip("25_film24.mp4", *pattern("1920x800", 24), "-t", "2", *H264, "-b:v", "5M")
clip("_flat.mp4", *pattern("1280x720"), "-t", "2", *H264, "-b:v", "4M")
for angle, name in ((-90, "26_rotated_right.mov"), (180, "27_upside_down.mov")):
    clip(name, "-display_rotation", str(angle), "-i", str(out / "_flat.mp4"), "-c", "copy")
(out / "_flat.mp4").unlink()
for p in sorted(out.iterdir()):
    print(p.name, p.stat().st_size)
