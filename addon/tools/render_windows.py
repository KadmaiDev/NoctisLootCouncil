"""Draws the frames tools/render_windows.lua wrote: python tools/render_windows.py frames.json out.png

An approximation of the game's layout (anchors, sizes, flat colours, text in a system font), for
checking a window's layout without the game. Skins and the game's own art aren't drawn."""
import json
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

SCREEN = (1366, 768)
POINTS = {"TOPLEFT": (0, 0), "TOP": (.5, 0), "TOPRIGHT": (1, 0), "LEFT": (0, .5), "CENTER": (.5, .5), "RIGHT": (1, .5),
          "BOTTOMLEFT": (0, 1), "BOTTOM": (.5, 1), "BOTTOMRIGHT": (1, 1)}
SIZES = {"Small": 10, "Large": 16, "Huge": 20, "Med1": 12, "Med2": 14, "Med3": 14}
LAYERS = {"BACKGROUND": 0, "BORDER": 1, "ARTWORK": 2, "OVERLAY": 3, "HIGHLIGHT": 4}
QUALITY = {0: "9d9d9d", 1: "ffffff", 2: "1eff00", 3: "0070dd", 4: "a335ee", 5: "ff8000"}
_fonts = {}


def font(size, bold=False):
    key = (size, bold)
    if key not in _fonts:
        for name in (("segoeuib.ttf", "arialbd.ttf") if bold else ("segoeui.ttf", "arial.ttf")):
            try:
                _fonts[key] = ImageFont.truetype(name, int(round(size * 1.18)))
                break
            except OSError:
                continue
        else:
            _fonts[key] = ImageFont.load_default()
    return _fonts[key]


def font_of(o):
    t = o.get("template") or "GameFontHighlight"
    size = o.get("size")
    if not size:
        size = 12
        for word, s in SIZES.items():
            if t.endswith(word):
                size = s
    return font(size, "Normal" in t and "Chat" not in t or bool(o.get("bold")))


def base_colour(o):
    if o.get("textColour"):
        return tuple(int(255 * c) for c in o["textColour"][:3])
    t = o.get("template") or "GameFontHighlight"
    if "Disable" in t:
        return (128, 128, 128)
    if "Normal" in t and "Chat" not in t:
        return (255, 209, 0)
    return (255, 255, 255)


def runs(text, colour):
    """[(text, colour)] from the game's colour and link codes."""
    text = re.sub(r"\|H[^|]*\|h", "", str(text)).replace("|h", "")
    out, cur, pos = [], colour, 0
    for m in re.finditer(r"\|c(ff[0-9a-fA-F]{6}|nIQ\d:)|\|r", text):
        if m.start() > pos:
            out.append((text[pos:m.start()], cur))
        code = m.group(1)
        if code is None:
            cur = colour
        elif code.startswith("nIQ"):
            cur = tuple(bytes.fromhex(QUALITY.get(int(code[3]), "ffffff")))
        else:
            cur = tuple(bytes.fromhex(code[2:]))
        pos = m.end()
    if pos < len(text):
        out.append((text[pos:], cur))
    return out


def plain(text):
    return "".join(t for t, _ in runs(text, (0, 0, 0)))


def wrap(text, f, width):
    lines = []
    for para in plain(text).split("\n"):
        line = ""
        for word in para.split(" "):
            trial = (line + " " + word).strip() if line else word
            if line and f.getlength(trial) > width:
                lines.append(line)
                line = word
            else:
                line = trial
        lines.append(line)
    return lines


def main(src, dst):
    objs = {o["id"]: o for o in json.load(open(src, encoding="utf-8"))}
    kids = {}
    for o in objs.values():
        kids.setdefault(o.get("parent"), []).append(o)
    rects, busy = {}, set()

    def text_size(o, width=None):
        f = font_of(o)
        text = o.get("text") or ""
        height = f.size * 1.2
        if width and not o.get("nowrap"):
            return width, height * max(1, len(wrap(text, f, width)))
        return max(f.getlength(line) for line in plain(text).split("\n")) if text else 0, height * max(1, plain(text).count("\n") + 1)

    def rect(o):
        i = o["id"]
        if i in rects:
            return rects[i]
        if o.get("name") == "UIParent" or i in busy:
            return (0, 0, *SCREEN)
        busy.add(i)
        parent = objs.get(o.get("parent"))
        xs, ys = [], []
        for point, rel, rel_point, x, y in o.get("points") or []:
            target = objs.get(rel) if rel else parent
            l, t, w, h = rect(target) if target else (0, 0, *SCREEN)
            fx, fy = POINTS[rel_point]
            px, py = POINTS[point]
            xs.append((px, l + fx * w + x))
            ys.append((py, t + fy * h - y))
        w, h = o.get("w"), o.get("h")

        def solve(cons, size):
            fr = sorted(set(cons))
            if len(fr) >= 2 and fr[0][0] != fr[-1][0]:
                (f1, v1), (f2, v2) = fr[0], fr[-1]
                size = (v2 - v1) / (f2 - f1)
                return v1 - f1 * size, size
            if fr:
                return fr[0][1] - fr[0][0] * (size or 0), size or 0
            return None, size or 0

        if o["kind"] == "FontString":
            left, width = solve(xs, None)
            fixed = width if len(set(xs)) >= 2 and width else w
            tw, th = text_size(o, fixed)
            left, width = solve(xs, fixed or tw)
            top, height = solve(ys, h or th)
        else:
            left, width = solve(xs, w)
            top, height = solve(ys, h)
        if left is None or top is None:
            pl, pt, pw, ph = rect(parent) if parent else (0, 0, *SCREEN)
            left = pl if left is None else left
            top = pt if top is None else top
            if not o.get("points") and o["kind"] in ("Texture",):
                width, height = pw, ph
        busy.discard(i)
        rects[i] = (left, top, width, height)
        return rects[i]

    img = Image.new("RGBA", SCREEN, (38, 42, 48, 255))

    # The addon's own pictures (Interface\\AddOns\\<folder>\\media\\x.tga) from addon/media; other
    # textures are drawn as a box.
    def own_picture(path, box):
        m = re.search(r"[\\/]media[\\/]([\w.-]+)$", str(path))
        file = m and os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "media", m.group(1))
        if not file or not os.path.exists(file):
            return None
        w, h = max(1, int(round(box[2]))), max(1, int(round(box[3])))
        return Image.open(file).convert("RGBA").resize((w, h), Image.LANCZOS)

    def fill(box, colour):
        l, t, w, h = box
        if w <= 0 or h <= 0:
            return
        r, g, b, a = [int(255 * c) for c in colour]
        layer = Image.new("RGBA", (max(1, int(round(w))), max(1, int(round(h)))), (r, g, b, a))
        img.alpha_composite(layer, (max(0, int(round(l))), max(0, int(round(t)))))

    def draw_text(o):
        text = o.get("text")
        if not text:
            return
        l, t, w, h = rect(o)
        f = font_of(o)
        d = ImageDraw.Draw(img)
        colour = base_colour(o)
        lines = wrap(text, f, w) if (w and not o.get("nowrap")) else plain(text).split("\n")
        if len(lines) == 1:
            x = l
            total = f.getlength(plain(text))
            if o.get("justify") == "RIGHT":
                x = l + w - total
            elif o.get("justify") == "CENTER":
                x = l + (w - total) / 2
            for part, c in runs(text, colour):
                if o.get("nowrap") and w and x - l + f.getlength(part) > w + 1:
                    while part and x - l + f.getlength(part + "…") > w:
                        part = part[:-1]
                    d.text((x, t), part + "…", font=f, fill=c)
                    break
                d.text((x, t), part, font=f, fill=c)
                x += f.getlength(part)
        else:
            cs = runs(text, colour)
            c = cs[0][1] if cs else colour
            for n, line in enumerate(lines):
                d.text((l, t + n * f.size * 1.2), line, font=f, fill=c)

    def draw(o):
        if not o.get("shown") or o.get("alpha") == 0:
            return
        regions = [k for k in kids.get(o["id"], []) if k["kind"] in ("Texture", "FontString")]
        for k in sorted((k for k in regions if k["kind"] == "Texture"), key=lambda k: (LAYERS.get(k.get("layer") or "ARTWORK", 2), k.get("sub") or 0, k["id"])):
            if not k.get("shown") or k.get("alpha") == 0:
                continue
            if k.get("colour"):
                c = list(k["colour"])
                c[3] *= k.get("alpha", 1)
                fill(rect(k), c)
            elif k.get("texture") is not None:
                box = rect(k)
                pic = own_picture(k["texture"], box)
                if pic:
                    img.alpha_composite(pic, (int(round(box[0])), int(round(box[1]))))
                else:
                    fill(box, [0.2, 0.18, 0.26, 1])
        for k in regions:
            if k["kind"] == "FontString" and k.get("shown"):
                draw_text(k)
        if o["kind"] in ("Button", "CheckButton", "EditBox") and o.get("text") and not any(k["kind"] == "FontString" and k.get("text") for k in regions):
            l, t, w, h = rect(o)
            f = font(10)
            own = next((k for k in regions if k["kind"] == "FontString"), None)
            colour = base_colour(own) if own else (230, 230, 230)
            x = l + 8 if o["kind"] == "EditBox" else l + (w - f.getlength(plain(o["text"]))) / 2
            ImageDraw.Draw(img).text((x, t + (h - f.size * 1.25) / 2), plain(o["text"]), font=f, fill=colour)
        for k in kids.get(o["id"], []):
            if k["kind"] not in ("Texture", "FontString"):
                draw(k)
        if 0 < o.get("alpha", 1) < 1 and o["kind"] != "Texture":
            l, t, w, h = rect(o)
            fill((l, t, w, h), [0.066, 0.074, 0.094, 1 - o["alpha"]])

    for o in objs.values():
        if o.get("name") == "UIParent":
            draw(o)
    img.convert("RGB").save(dst)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
