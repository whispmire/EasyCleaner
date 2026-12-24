"""Icon concepts for Pick & Zip. Writes one SVG per concept and an overview page."""
from pathlib import Path

here = Path(__file__).parent
DEFS = """<defs>
<linearGradient id="vi" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#9A72FF"/><stop offset="1" stop-color="#4B22D9"/></linearGradient>
<linearGradient id="bl" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#3FA2FF"/><stop offset="1" stop-color="#0A4CF0"/></linearGradient>
<linearGradient id="vb" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#7B45FF"/><stop offset=".5" stop-color="#4A3DF5"/><stop offset="1" stop-color="#0A7BFF"/></linearGradient>
<linearGradient id="night" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1B1D3A"/><stop offset="1" stop-color="#090A16"/></linearGradient>
<linearGradient id="paper" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E3E7FB"/></linearGradient>
<linearGradient id="fade" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".34"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>
</defs>"""


def svg(bg, body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">{DEFS}<rect width="1024" height="1024" fill="{bg}"/>{body}</svg>'


def hills(w, h, near="#fff", far="#fff", far_op=.38):
    """Two hills of the logo inside a w x h card centred on 0,0."""
    X = lambda u: round((u - .5) * w, 1)
    Y = lambda v: round((v - .5) * h, 1)
    return (f'<path fill="{far}" fill-opacity="{far_op}" d="M{X(-.1)} {Y(.9)}L{X(.2)} {Y(.62)}Q{X(.28)} {Y(.545)} {X(.36)} {Y(.62)}L{X(.8)} {Y(1.1)}L{X(-.1)} {Y(1.1)}Z"/>'
            f'<path fill="{near}" d="M{X(.06)} {Y(1.1)}L{X(.56)} {Y(.5)}Q{X(.65)} {Y(.395)} {X(.74)} {Y(.5)}L{X(1.1)} {Y(.93)}L{X(1.1)} {Y(1.1)}Z"/>')


def card(id, x, y, w, h, r, rot, fill, inner="", gap=0, gapfill="none"):
    ring = f'<rect x="{-w/2-gap}" y="{-h/2-gap}" width="{w+2*gap}" height="{h+2*gap}" rx="{r+gap}" fill="{gapfill}"/>' if gap else ""
    return (f'<g transform="translate({x} {y}) rotate({rot})">{ring}<clipPath id="{id}"><rect x="{-w/2}" y="{-h/2}" width="{w}" height="{h}" rx="{r}"/></clipPath>'
            f'<g clip-path="url(#{id})"><rect x="{-w/2}" y="{-h/2}" width="{w}" height="{h}" fill="{fill}"/>{inner}</g></g>')


icons = {}
# A. What two copies have in common is the one photo worth keeping
sq = lambda x, y: f'<rect x="{x}" y="{y}" width="520" height="520" rx="138"/>'
icons["A-overlap"] = ("Общий кадр", svg("url(#night)",
    f'<g fill="url(#vi)">{sq(166, 166)}</g><g fill="url(#bl)">{sq(338, 338)}</g>'
    f'<clipPath id="k1">{sq(166, 166)}</clipPath><clipPath id="k2">{sq(338, 338)}</clipPath>'
    '<g clip-path="url(#k1)"><g clip-path="url(#k2)"><rect width="1024" height="1024" fill="#fff"/>'
    '<path fill="#B9A6FF" d="M320 650L396 572Q420 548 444 572L590 720H320Z"/>'
    '<path fill="url(#vb)" d="M376 720L540 508Q566 474 592 508L730 680V720Z"/><circle cx="440" cy="446" r="33" fill="#2A5BFF"/></g></g>'))
# B. The user's logo without faces: two photos, the best one in front
icons["B-two-photos"] = ("Два снимка", svg("url(#paper)",
    card("a1", 640, 462, 480, 610, 132, 14, "url(#bl)", hills(480, 610, "#8BE6FF", "#fff", .25))
    + card("a2", 436, 572, 580, 580, 146, -6, "url(#vi)", hills(580, 580) + '<circle cx="-138" cy="-128" r="47" fill="#fff"/>', 32, "#F6F7FE")))
# C. A check mark whose long stroke is the slope of a mountain
icons["C-summit"] = ("Вершина", svg("url(#vb)",
    '<circle cx="330" cy="318" r="64" fill="#fff"/>'
    '<path fill="#fff" fill-opacity=".30" d="M264 1024L664 420Q696 372 728 420L1024 850V1024Z"/>'
    '<path fill="none" stroke="#fff" stroke-width="112" stroke-linecap="round" stroke-linejoin="round" d="M232 598L428 776L696 372"/>'))
# D. Two parts locked like a zipper, the seam is the letter Z
icons["D-seam"] = ("Застёжка Z", svg("url(#night)",
    '<clipPath id="c3"><rect x="172" y="172" width="680" height="680" rx="172"/></clipPath><g clip-path="url(#c3)">'
    '<rect x="172" y="172" width="680" height="680" fill="url(#vi)"/><path fill="url(#bl)" d="M150 150H874V624H372L652 400H150Z"/>'
    '<path fill="none" stroke="#10122A" stroke-width="66" stroke-linejoin="round" d="M100 400H652L372 624H924"/></g>'))

for name, (_, s) in icons.items():
    (here / f"{name}.svg").write_text(s, encoding="utf-8")

big = "".join(f'<figure><div class=i style="width:270px">{s.replace("id=\"", f"id=\"{n[0]}_").replace("url(#", f"url(#{n[0]}_")}</div><figcaption><b>{n[0]}</b> {t}</figcaption></figure>' for n, (t, s) in icons.items())
home = lambda cls: f'<div class="home {cls}">' + "".join(f'<span><div class=i style="width:60px">{s.replace("id=\"", f"id=\"{n[0]}_").replace("url(#", f"url(#{n[0]}_")}</div>Pick & Zip</span>' for n, (_, s) in icons.items()) + "</div>"
(here / "overview.html").write_text(f"""<!doctype html><meta charset=utf-8><title>Pick & Zip: варианты иконки</title>
<style>body{{margin:0;background:#14161d;color:#eef0f6;font:16px -apple-system,"Segoe UI",system-ui;padding:28px;display:grid;gap:26px;justify-content:center}}
.g{{display:grid;grid-template-columns:repeat(2,300px);gap:26px 34px}}figure{{margin:0;text-align:center}}figcaption{{margin-top:12px;color:#b9bdca}}figcaption b{{color:#fff;margin-right:4px}}
.i{{border-radius:22.5%;overflow:hidden;line-height:0;margin:auto}}.home{{display:flex;justify-content:space-around;border-radius:26px;padding:20px 26px;font-size:11px;text-align:center}}.home .i{{margin-bottom:6px}}
.d{{background:linear-gradient(135deg,#0c1322,#3a2246 60%,#101a33);color:#fff}}.l{{background:linear-gradient(135deg,#dfe9f5,#f6e4dc);color:#111}}</style>
<div class=g>{big}</div>{home("d")}{home("l")}""", encoding="utf-8")
