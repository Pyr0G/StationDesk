"""Build the offline StationDesk gallery from the actual paired WPF renders."""
import argparse
from base64 import b64encode
from html import escape
from pathlib import Path
import struct

ROLES = {"Server": "Management dashboard", "Client": "Station administrator", "User": "Player"}
PAGES = {
    "Overview": "Overview", "Management": "Management", "Games": "Play and sign-in",
    "Updates-Games": "Game updates", "Preset-Games": "CS2 preset", "Rehearsal-Games": "Rehearsal",
    "Monitoring": "Monitoring", "Diagnostics": "Diagnostics", "Servicing": "Windows Update",
    "Inventory-Servicing": "Hardware", "Drivers-Servicing": "Drivers", "History-Servicing": "Job history",
    "Capture-Servicing": "Frame capture", "Deployment": "Deployment", "Create": "Create event",
    "Enroll": "Enroll station", "Activity": "Activity",
}
SIZES = {"1400": "Full page", "980": "Compact window"}
STYLE = """
*{box-sizing:border-box}body{color:#f9f8fd;background:#0b0910;font-family:"Segoe UI",sans-serif;margin:0}
main{width:min(1440px,100%);margin:auto;padding:20px 20px 36px}
header{margin-bottom:13px} .row,nav{display:flex;flex-wrap:wrap;gap:6px;align-items:center}
.row{justify-content:space-between}h1{font-size:23px;margin:0;font-weight:600;letter-spacing:-.3px}
h1 span{font-size:13px;letter-spacing:.5px;font-family:Consolas,monospace;color:#ffaf78;padding-left:9px}
p{font-size:13px;color:#c1b6cd;margin:7px 0 15px}
label{font-size:14px;cursor:pointer;background:#201c27;padding:8px 13px;border:1px solid #393343;border-radius:8px;color:#d7cde3}
section nav{margin-bottom:12px;padding:8px 0;border-block:1px solid #302c38}
section nav label{background:none;border-color:transparent;padding:6px 9px;font-size:13px}
label:hover{border-color:#fba368;color:white}
input{position:fixed;left:-200vw}section,figure,img{display:none}figure{margin:0;overflow:auto}
img{width:100%;height:auto;border-radius:12px;border:1px solid #383040;margin:auto}
.compact{max-width:980px}
@media(max-width:850px){main{padding:9px}label,section nav label{padding:7px;font-size:12px}img{min-width:880px}.row{gap:10px}}
@media print{nav,.row nav,header p{display:none}body{background:white;color:black}img{max-width:100%;min-width:0}figure{overflow:visible}}
"""


def choices(group, values, parent, target):
    inputs, labels, styles = [], [], []
    for index, (key, title) in enumerate(values.items()):
        cid = f"{group}-{key}"
        inputs.append(f'<input type="radio" name="{group}" id="{cid}"{" checked" if not index else ""}>')
        labels.append(f'<label for="{cid}">{escape(title)}</label>')
        styles.append(f'#{cid}:checked~{parent} [for="{cid}"]{{background:#3c251f;border-color:#985332;color:#ffba81}}'
                      f'#{cid}:focus-visible~{parent} [for="{cid}"]{{outline:2px solid #c69dfc}}'
                      f'#{cid}:checked~{target(key)}{{display:block}}')
    return "".join(inputs), f'<nav aria-label="{group}">{"".join(labels)}</nav>', "".join(styles)


def picture(path, title, size):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Missing WPF view {path.name}")
    raw = path.read_bytes()
    if (len(raw) < 1024 or not raw.startswith(b"\x89PNG\r\n\x1a\n") or raw[12:16] != b"IHDR"
            or not raw.endswith(b"IEND\xae\x42\x60\x82")):
        raise ValueError(f"Invalid render {path.name}")
    w, h = struct.unpack(">II", raw[16:24])
    if w != int(size) or (w == 980 and h != 693) or (w == 1400 and not 900 <= h <= 16000):
        raise ValueError(f"Unexpected dimensions for {path.name}")
    encoded = b64encode(raw).decode("ascii")
    css = "compact" if w == 980 else "full"
    return (f'<img class="{css}" alt="{escape(title)} at {w} pixels" width="{w}" height="{h}" '
            f'loading="lazy" decoding="async" src="data:image/png;base64,{encoded}">')


def build(images, output, version):
    if output.exists():
        raise FileExistsError("Choose a new gallery output path")
    roles, role_nav, rs = choices("role", ROLES, "header", lambda k: "section." + k)
    sizes, size_nav, ss = choices("size", SIZES, "header", lambda k: "section figure img." + ("full" if k == "1400" else "compact"))
    style = STYLE + rs + ss
    sections = []
    count = 0
    for role, name in ROLES.items():
        pages = {}
        for page, title in PAGES.items():
            if role == "User" and page.endswith("Servicing"):
                continue
            if (page in ("Rehearsal-Games", "Create") and role != "Server") or (page == "Enroll" and role != "Client"):
                continue
            pages[page] = title
        inputs, nav, css = choices(role, pages, "nav", lambda k: "figure." + k)
        style += css
        content = []
        for page, title in pages.items():
            base = f"{page}-Deployment" if page in ("Create", "Enroll") else f"{role}-{page}"
            content.append(f'<figure class="{page}">')
            for size in SIZES:
                content.append(picture(images / f"{base}-{size}.png", f"{name}, {title}", size))
                count += 1
            content.append("</figure>")
        sections.append(f'<section class="{role}">{inputs}{nav}{"".join(content)}</section>')
    html = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>StationDesk {escape(version)} | App gallery</title><style>{style}</style></head>
<body><main>{roles}{sizes}
<header><h1>StationDesk<span>{escape(version)} &nbsp; / &nbsp; OFFLINE PREVIEW</span></h1>
<p>Choose a role, a page and a window size. These {count} captures use sample data. Controls inside the images are inactive.</p>
<div class="row">{role_nav}{size_nav}</div></header>
{"".join(sections)}</main></body></html>"""
    with output.open("x", encoding="utf-8", newline="\n") as stream:
        stream.write(html)
    print(f"Verified {count} WPF views in {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("images", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--version", default="4.1")
    args = parser.parse_args()
    build(args.images, args.output, args.version)
