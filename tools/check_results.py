"""CI: reads what the app wrote about itself in the simulator and fails on anything unexpected."""
import json
import sys

part = sys.argv[1]
problems = []


def expect(name, got, want):
    if got != want:
        problems.append(f"{name}: got {got}, expected {want}")


def core(r):
    expect("finished", r.get("finished"), True)
    expect("scanState", r.get("scanState"), "done")
    groups = lambda key: sorted(sorted(n[:2] for n in g) for g in r.get(key, []))
    expect("duplicates", groups("duplicateGroups"), [["02", "05", "13"]])
    expect("similar", groups("similarGroups"), [["02", "03", "04", "05"], ["10", "11", "12"]])
    if any(b.startswith("12") for b in r.get("similarBest", [])):
        problems.append("blurred shot chosen as best")
    if r.get("duplicateBest", ["?"])[0][:2] not in ("02", "05"):
        problems.append("small copy chosen as best")
    for key, want in {"protectionDefault": True, "lockedDelete": False, "lockedSave": False, "lockedUnchanged": True,
                      "hdrKept": True, "videoOutDisplaySize": "720x1280", "videoOutAudioTracks": 1, "videoSaved": True,
                      "videoError": None}.items():
        expect(key, r.get(key), want)
    if not 1.5 < r.get("trialSeconds", 0) < 2.5:
        problems.append(f"trial length {r.get('trialSeconds')}")
    if not 0 < r.get("videoOutBytes", 0) < r.get("videoSourceBytes", 0):
        problems.append("compressed video is not smaller")
    clips = r.get("clips", {})
    expect("clips checked", len(clips), 9)
    problems.extend(f"{k}: {v}" for k, v in clips.items() if v != "ok")


def features(s):
    for key, want in {"finished": True, "live": 3, "screenshots": 3, "copyIsStill": True, "copyDate": True, "copyPlace": True,
                      "copyFavorite": True, "copyAlbum": True, "copySize": True, "copyName": "IMG_700.jpg"}.items():
        got = s.get(key)
        expect(key, got.lower() if isinstance(got, str) else got, want.lower() if isinstance(want, str) else want)


def large(t):
    expect("finished", t.get("finished"), True)
    expect("error", t.get("error"), None)
    if t.get("duplicateGroups", 0) < 20:
        problems.append(f"only {t.get('duplicateGroups')} duplicate groups")
    if t.get("biggestSimilar", 99) > 4:
        problems.append(f"different scenes merged: {t.get('biggestSimilar')}")
    if t.get("peakMB", 9999) > 900:
        problems.append(f"memory {t.get('peakMB')} MB")
    if t.get("secondScanFreeze", 99) > 1:
        problems.append(f"interface froze for {t.get('secondScanFreeze'):.1f} s")


name = {"core": "selftest.json", "features": "seed.json", "large": "stress.json"}[part]
report = json.load(open(name, encoding="utf-8"))
print(json.dumps(report, indent=2, ensure_ascii=False))
{"core": core, "features": features, "large": large}[part](report)
if problems:
    sys.exit("SELFTEST FAILED: " + "; ".join(problems))
print("SELFTEST PASSED")
