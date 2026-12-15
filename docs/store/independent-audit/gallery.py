"""Build a local, portable UI review from capture_ui.sh output."""
from base64 import b64encode
from html import escape
from pathlib import Path
import re
import sys
import json

root = Path(sys.argv[1]).resolve()
# The complete standalone gallery can exceed the inline viewer's page limit.
name = sys.argv[2] if len(sys.argv) > 2 else "all"
if name not in ("all", "light", "dark"):
    raise SystemExit("Choose all, light or dark")
output = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else root
output.mkdir(parents=True, exist_ok=True)
dest = output / ("gallery.html" if name == "all" else f"gallery-{name}.html")
images = {}
for path in sorted(root.glob("*.png")):
    match = re.fullmatch(r"([0-9]+)x([0-9]+)_(.*?)_@([0-9.]+)x_(.+)\.png", path.name)
    if not match:
        continue
    w, h, device, scale, screen = match.groups()
    title = f"{w}×{h} · {int(float(scale) * 100)}% · " + ("Dark" if "dark_free" in device else "Light")
    if name == "all" or ("dark_free" in device) == (name == "dark"):
        images.setdefault(title, {})[screen] = path

names = {
    "home_with_reel_shortcut": "Home with reel code",
    "tab_home": "Home with progress",
    "tab_profile": "Profile",
    "tab_shorts": "Shorts",
    "search_K482_": "Search by code",
    "search_zzzzzz_": "Search with no results",
    "search_karna_": "Search results",
    "player_episodes_sheet": "Episode picker",
    "login_PHONE_LOGIN_keyboard_open_": "Phone sign-in · test only",
    "from_insta": "From Instagram",
    "terms_and_privacy_confirmation": "First-run agreement",
}
def label(name):
    return names.get(name, name.strip("_").replace("_", " ").capitalize())

if not images:
    raise SystemExit("No layout captures found")
items = sorted({n for group in images.values() for n in group},
               key=lambda n: (n != "home_with_reel_shortcut", label(n)))
devices = sorted(images, key=lambda s: (not (s.startswith("390") or s.startswith("412")), "Dark" in s, s))
count = sum(map(len, images.values()))
page = ['''<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Kahani screen review</title>
<style>
*{box-sizing:border-box}body{margin:0;padding:24px;color:#291e16;background:#faf7f3;font:16px/1.5 system-ui,sans-serif}
main{max-width:990px;margin:auto}header{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}
h1{margin:0;font:700 32px Georgia,serif}header span{color:#755b48;font-size:14px}
nav{display:flex;flex-wrap:wrap;align-items:end;gap:14px;margin:18px 0}
label{display:grid;gap:5px;font-size:13px;font-weight:600;flex:1 1 220px;min-width:0}
select,button{font:inherit;font-size:15px;height:44px;color:inherit;border:1px solid #dfd5cb;background:white;padding:0 13px;border-radius:12px;max-width:100%;cursor:pointer}
select{width:100%;min-width:0}button{font-weight:600;min-width:50px}
:focus-visible{outline:3px solid #c35100;outline-offset:3px}
section{display:flex;justify-content:center;padding:16px;background:#eae4dd;border-radius:20px}
img{display:block;max-width:100%;height:auto;align-self:start;border-radius:10px;box-shadow:0 4px 15px #48342519}
[hidden]{display:none}p{font-size:14px;color:#635449;margin:12px 0}output{font-weight:600}
@media(max-width:560px){body{padding:14px}nav{gap:8px}label{flex-basis:100%}section{padding:8px}h1{font-size:26px}}
</style><main><header><h1>Kahani</h1>''',
f'<span>{count} captures · {len(images)} configurations</span></header>',
'''<nav><label>Screen<select id="screen"></select></label><label>Display<select id="device"></select></label>
<button id="prev" aria-label="Previous screen">←</button><button id="next" aria-label="Next screen">→</button></nav>
<output id="current" aria-live="polite"></output>
<p>Flutter test layouts with the bundled fonts. The 200% setting uses the app’s 160% cap. Video and some artwork are placeholders. Demo prices and test-only options are shown.</p>
<section>''']
for i, d in enumerate(devices):
    for screen in items:
        if screen not in images[d]:
            continue
        path = images[d][screen]
        data = b64encode(path.read_bytes()).decode("ascii")
        page.append(f'<img hidden data-screen="{escape(screen)}" data-device="{i}" alt="{escape(label(screen))}" src="data:image/png;base64,{data}">')
page += ['''</section></main><script>''',
         f'const devices={json.dumps(devices)};',
         '''
const el=id=>document.getElementById(id);
const display=el("device"), screenPicker=el("screen"), shots=[...document.images];
for (const [n,v] of devices.entries()) display.add(new Option(v,n));
function show(){
  const pic=shots.find(p=>p.dataset.device===display.value && p.dataset.screen===screenPicker.value);
  shots.forEach(p=>p.hidden=p!==pic);
  el("current").textContent=(screenPicker.selectedIndex+1)+" / "+screenPicker.length+" · "+pic.alt;
}
function layout(){
  const old=screenPicker.value || "home_with_reel_shortcut";
  screenPicker.replaceChildren();
  shots.filter(p=>p.dataset.device===display.value).forEach(p=>screenPicker.add(new Option(p.alt,p.dataset.screen)));
  if([...screenPicker.options].some(o=>o.value===old)) screenPicker.value=old;
  show();
}
function move(step){screenPicker.selectedIndex=(screenPicker.selectedIndex+step+screenPicker.length)%screenPicker.length;show()}
display.onchange=layout;screenPicker.onchange=show;el("prev").onclick=()=>move(-1);el("next").onclick=()=>move(1);
layout();
</script></html>''']
dest.write_text("\n".join(page))
print(f"{count} captures, {len(items)} views, {len(images)} displays. {dest}")
