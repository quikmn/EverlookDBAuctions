"""Auctions banner: a lantern-lit market stall at dusk, crates and a coin scale, a trader behind the counter. Original art for the addon.
    python market_art.py <out.tga> [preview.png]   (writes Media/AuctionsBanner.tga: 1024x256 RGBA, uncompressed)
"""
# --- shared banner kit (the same night palette as the Camping banner) ---------------------------------------------
import math, random, sys
from PIL import Image, ImageDraw, ImageFilter, ImageChops

W, H = 1024, 256
S = 2  # supersample
w, h = W * S, H * S
BG = (17, 18, 22)          # the window background the bottom edge fades into
SIL = (10, 10, 14)         # silhouettes
NIGHT = [(0.0, (12, 16, 30)), (1.0, (26, 32, 48))]


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(len(a)))


def mask():
    m = Image.new("L", (w, h), 0)
    return m, ImageDraw.Draw(m)


class Scene:
    def __init__(self, stops=NIGHT, seed=7):
        random.seed(seed)
        col = Image.new("RGB", (1, h))
        for y in range(h):
            t = y / (h - 1)
            for i in range(len(stops) - 1):
                (t0, c0), (t1, c1) = stops[i], stops[i + 1]
                if t0 <= t <= t1:
                    col.putpixel((0, y), lerp(c0, c1, (t - t0) / max(1e-6, t1 - t0)))
                    break
        self.img = col.resize((w, h)).convert("RGBA")

    # -- painting -----------------------------------------------------------------------------------------------
    def fill(self, m, color):
        self.img.paste(tuple(color[:3]) + (255,), (0, 0), m)

    def draw(self):
        return ImageDraw.Draw(self.img, "RGBA")  # blends: a colour's alpha is how much of it shows

    def stars(self, n=220, maxy=0.55, seed=3, keep=None):
        random.seed(seed)
        d = self.draw()
        for _ in range(n):
            x, y = random.randrange(w), random.randrange(int(h * maxy))
            if keep and not keep(x / w, y / h):
                continue
            a = random.randint(60, 200); s = random.choice([1, 1, 1, 2, 2, 3])
            d.ellipse([x, y, x + s, y + s], fill=(220, 228, 255, a))

    def light(self, cx, cy, color, r, k=1.0, squash=1.0, core=None):
        """Additive light: a soft blurred pool, strongest in the middle, only where it is (no wash over the scene)."""
        L = Image.new("L", (w, h), 0)
        d = ImageDraw.Draw(L)
        for i in range(24, 0, -1):
            rr = r * i / 24
            v = int(255 * (1 - i / 24) ** 1.6 * k)
            d.ellipse([cx - rr, cy - rr * squash, cx + rr, cy + rr * squash], fill=min(255, v))
        L = L.filter(ImageFilter.GaussianBlur(r * 0.18))
        self.add(L, color)
        if core:
            self.light(cx, cy, core, r * 0.25, k, squash)

    def add(self, L, color):
        layer = Image.merge("RGB", [L.point(lambda v, c=c: v * c // 255) for c in color[:3]])
        rgb = ImageChops.add(self.img.convert("RGB"), layer)
        self.img = rgb.convert("RGBA")

    def sil(self, m, color=SIL, lights=(), rim=1.1):
        """A silhouette from mask m, edge-lit from each light (x, y, colour, strength, reach); color None: the rim only."""
        if color is not None:
            self.fill(m, color)
        bb = m.getbbox()
        if not bb:
            return
        cx, cy = (bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2
        for (lx, ly, col, k, reach) in lights:
            dx, dy = lx - cx, ly - cy
            n = math.hypot(dx, dy) or 1
            ox, oy = int(round(dx / n * rim * S)), int(round(dy / n * rim * S))
            shifted = ImageChops.offset(m, -ox, -oy)
            edge = ImageChops.subtract(m, shifted).filter(ImageFilter.GaussianBlur(0.45 * S))
            fall = falloff(lx, ly, reach)
            edge = ImageChops.multiply(edge, fall).point(lambda v: min(255, int(v * k)))
            self.img.paste(tuple(col[:3]) + (255,), (0, 0), edge)

    def sparks(self, cx, cy, n, spread, rise, color=(255, 190, 90), seed=11, size=(1, 1.5, 2)):
        random.seed(seed)
        d = self.draw()
        for _ in range(n):
            x = cx + random.uniform(-spread, spread) * S; y = cy - random.uniform(rise[0], rise[1]) * S
            r = random.choice(size) * S
            d.ellipse([x - r, y - r, x + r, y + r], fill=tuple(color) + (random.randint(90, 220),))

    def moon(self, cx, cy, r, cut=0.32, color=(232, 228, 210), halo=(60, 64, 80), halo_r=3.0, full=False, angle=-0.45):
        """A crescent cut with a mask (no disc left behind), with a faint halo."""
        self.light(cx, cy, halo, r * halo_r, 0.55)
        m, d = mask()
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
        if not full:
            ox, oy = math.cos(angle) * r * cut * 2, math.sin(angle) * r * cut * 2
            d.ellipse([cx - r + ox, cy - r + oy, cx + r + ox, cy + r + oy], fill=0)
        m = m.filter(ImageFilter.GaussianBlur(0.5 * S))
        self.fill(m, color)
        return m

    def hills(self, base, amp, col, seed, step, freq=3.1, x0=0, x1=None):
        random.seed(seed)
        x1 = w if x1 is None else x1
        m, d = mask()
        pts = [(x0, h)]
        for x in range(int(x0), int(x1) + step, step):
            y = base + amp * math.sin(x / (w / freq) + seed) + random.uniform(-amp * 0.25, amp * 0.25)
            pts.append((x, y))
        pts.append((x1, h))
        d.polygon(pts, fill=255)
        self.fill(m, col)

    def pine(self, d, x, base, ht):
        for i in range(5):
            f = i / 5
            half = ht * 0.18 * (0.5 + f)
            d.polygon([(x, base - ht), (x - half, base - ht * (0.62 - f * 0.12) + f * ht * 0.5),
                       (x + half, base - ht * (0.62 - f * 0.12) + f * ht * 0.5)], fill=255)
        d.rectangle([x - 3 * S, base - ht * 0.12, x + 3 * S, base], fill=255)

    def pines(self, xs, base, hrange, col, seed=3):
        random.seed(seed)
        m, d = mask()
        for x in xs:
            self.pine(d, x + random.randint(-8, 8) * S, base, random.randint(*hrange) * S)
        self.fill(m, col)

    def facets(self, m, col, var=4, cell=26, seed=5):
        """Fills mask m with col as low-poly rock: jittered triangles a few shades apart."""
        random.seed(seed)
        layer = Image.new("RGBA", (w, h), tuple(col) + (255,))
        d = ImageDraw.Draw(layer)
        c = cell * S
        nx, ny = w // c + 2, h // c + 2
        g = [[(i * c + random.uniform(-0.4, 0.4) * c, j * c + random.uniform(-0.4, 0.4) * c) for j in range(ny)] for i in range(nx)]
        for i in range(nx - 1):
            for j in range(ny - 1):
                a, b, cc, dd = g[i][j], g[i + 1][j], g[i + 1][j + 1], g[i][j + 1]
                for tri in ((a, b, cc), (a, cc, dd)):
                    k = random.randint(-var, var)
                    d.polygon(tri, fill=tuple(max(0, min(255, v + k)) for v in col) + (255,))
        self.img.paste(layer, (0, 0), m)

    def finish(self, out_tga, out_png=None):
        img = self.img.resize((W, H), Image.BOX)  # a box filter: no light halos round dark shapes
        img.putalpha(255)
        px = img.load()
        for y in range(H - 40, H):
            t = (y - (H - 40)) / 40
            for x in range(W):
                r, g, b, a = px[x, y]
                px[x, y] = (int(r + (BG[0] - r) * t), int(g + (BG[1] - g) * t), int(b + (BG[2] - b) * t), 255)
        img.save(out_tga)  # Pillow writes uncompressed TGA unless asked to compress
        if out_png:
            img.convert("RGB").save(out_png)


_fall = {}
def falloff(lx, ly, reach):
    """L mask: 255 at (lx, ly), fading to 0 at `reach` px (supersampled units)."""
    g = Image.radial_gradient("L").point(lambda v: max(0, 255 - int(v * 255 / 128)))  # 256x256, 255 centre
    size = int(reach * 2)
    g = g.resize((size, size))
    out = Image.new("L", (w, h), 0)
    out.paste(g, (int(lx - reach), int(ly - reach)))
    return out


def flame(d, x, base, fw, fh, col, lean=0.0):
    pts = []
    for i in range(0, 41):
        t = i / 40
        ang = math.pi * t
        rx = math.cos(ang) * fw
        ry = math.sin(ang) * fh * (0.25 + 0.75 * (1 - abs(0.5 - t) * 2) ** 1.5)
        pts.append((x - rx + lean * ry, base - ry))
    d.polygon(pts, fill=col)


def fire(scene, x, base, size=1.0, glow=(255, 140, 50), reach=180, k=0.9):
    """A torch or brazier flame with its light."""
    scene.light(x, base - 14 * size * S, glow, reach * S * size, k)
    d = scene.draw()
    flame(d, x, base, 9 * S * size, 30 * S * size, (230, 90, 30, 255))
    flame(d, x - 1 * S * size, base, 6 * S * size, 22 * S * size, (255, 150, 40, 255))
    flame(d, x + 1 * S * size, base, 3.5 * S * size, 13 * S * size, (255, 220, 120, 255))


# -- figures ---------------------------------------------------------------------------------------------------------
class Fig:
    """Draws into an L mask in local units: origin at the feet, y up, about 64 units tall standing; s = px per unit."""
    def __init__(self, d, x, base, s, flip=1):
        self.d, self.x, self.base, self.s, self.f = d, x, base, s * S, flip

    def P(self, u, v):
        return (self.x + u * self.s * self.f, self.base - v * self.s)

    def poly(self, pts):
        self.d.polygon([self.P(u, v) for u, v in pts], fill=255)

    def disc(self, u, v, r, ry=None):
        cx, cy = self.P(u, v)
        ry = r if ry is None else ry
        self.d.ellipse([cx - r * self.s, cy - ry * self.s, cx + r * self.s, cy + ry * self.s], fill=255)

    def limb(self, pts, widths):
        for i in range(len(pts) - 1):
            a, b = self.P(*pts[i]), self.P(*pts[i + 1])
            wd = widths[i] * self.s
            self.d.line([a, b], fill=255, width=max(1, int(wd)))
        for i, p in enumerate(pts):
            r = widths[min(i, len(widths) - 1)] * 0.5
            self.disc(p[0], p[1], r)

    def line(self, a, b, wd):
        self.d.line([self.P(*a), self.P(*b)], fill=255, width=max(1, int(wd * self.s)))

    def human(self, pose=None, head=(0, 58), hood=False, helm=False, cloak=None, robe=False, pack=False, pauldrons=False,
              hair=False, lean=0.0):
        p = {"hip": (0, 33), "neck": (0, 52),
             "la": [(-6, 50), (-8, 38), (-8, 27)], "ra": [(6, 50), (8, 38), (8, 27)],
             "ll": [(-3, 33), (-3.5, 17), (-4, 1)], "rl": [(3, 33), (3.5, 17), (4, 1)]}
        if pose:
            p.update(pose)
        hx, hy = p["hip"]; nx, ny = p["neck"]
        # legs and feet
        for k in ("ll", "rl"):
            self.limb(p[k], [6.2, 4.6, 3.6])
            fx, fy = p[k][-1]
            self.poly([(fx - 2, fy - 1), (fx + 5, fy - 1), (fx + 4.5, fy + 2.5), (fx - 2, fy + 3)])
        # torso
        self.poly([(nx - 7.2, ny - 0.5), (nx + 7.2, ny - 0.5), (hx + 5.4, hy - 1), (hx - 5.4, hy - 1)])
        self.disc(hx, hy, 5.4, 3.5)
        self.limb([(nx, ny - 1), (head[0], head[1] - 3)], [4])
        if robe:
            self.poly([(nx - 7, ny - 1), (nx + 7, ny - 1), (hx + 13, 0), (hx - 12, 0)])
        if cloak:
            c = cloak  # how far it swings back (+u is in front)
            self.poly([(nx - 7, ny - 1), (nx + 2, ny), (hx - 2, 10), (-c - 6, 2), (-c - 9, 8), (nx - 9, ny - 8)])
        if pack:
            self.poly([(nx - 6, ny - 1), (nx - 13, ny - 4), (nx - 13, ny - 17), (nx - 6, ny - 19)])
        # arms
        for k in ("la", "ra"):
            self.limb(p[k], [4.6, 3.8, 3.2])
            hx2, hy2 = p[k][-1]
            self.disc(hx2, hy2, 2.4)
        if pauldrons:
            self.disc(nx - 6.5, ny - 1.5, 4.2, 3.2); self.disc(nx + 6.5, ny - 1.5, 4.2, 3.2)
        hx3, hy3 = head
        self.disc(hx3, hy3, 4.4, 5.0)
        if hood:
            self.disc(hx3 - 0.6, hy3 + 0.6, 5.6, 6.2)
            self.poly([(hx3 - 5.8, hy3 + 2), (hx3 - 2, hy3 + 7.2), (hx3 - 8.5, hy3 + 3), (hx3 - 9, hy3 - 6), (hx3 - 4, hy3 - 6)])
        if helm:
            self.poly([(hx3 - 5, hy3 - 1), (hx3 - 4.5, hy3 + 5), (hx3, hy3 + 7), (hx3 + 4.5, hy3 + 5), (hx3 + 5.2, hy3 - 1)])
            self.poly([(hx3 - 1, hy3 + 6), (hx3 + 1, hy3 + 6), (hx3 + 0.5, hy3 + 10), (hx3 - 0.5, hy3 + 10)])
        if hair:
            self.poly([(hx3 - 4.5, hy3 + 2), (hx3 - 7, hy3 - 6), (hx3 - 4, hy3 - 9), (hx3 + 1, hy3 + 4)])
        return p

    def sword(self, hand, ang, length=22, wd=1.6):
        a = math.radians(ang)
        hx, hy = hand
        tip = (hx + math.cos(a) * length, hy + math.sin(a) * length)
        self.line(hand, tip, wd)
        guard = (math.cos(a + math.pi / 2) * 3.5, math.sin(a + math.pi / 2) * 3.5)
        g0 = (hx + math.cos(a) * 2, hy + math.sin(a) * 2)
        self.line((g0[0] - guard[0], g0[1] - guard[1]), (g0[0] + guard[0], g0[1] + guard[1]), 1.6)
        pom = (hx - math.cos(a) * 3, hy - math.sin(a) * 3)
        self.line(hand, pom, 1.6)
        return tip

    def shield(self, hand, r=8.5):
        u, v = hand
        self.poly([(u - r * 0.8, v + r), (u + r * 0.8, v + r), (u + r * 0.85, v - r * 0.1), (u, v - r * 1.2), (u - r * 0.85, v - r * 0.1)])

    def staff(self, hand, top, wd=1.4, knob=2.2):
        u, v = hand
        tu, tv = top
        bu, bv = u + (u - tu) * 0.9, v + (v - tv) * 0.9
        self.line((bu, max(0, bv)), top, wd)
        self.disc(tu, tv, knob)

    def bow(self, hand, ht=26):
        u, v = hand
        pts = [(u + 3.5 * math.sin(math.pi * t), v - ht / 2 + ht * t) for t in [i / 16 for i in range(17)]]
        for i in range(len(pts) - 1):
            self.line(pts[i], pts[i + 1], 1.6)
        self.line(pts[0], pts[-1], 0.5)


def wolf(d, x, base, s, flip=1, sit=False, howl=False):
    """A wolf in profile, facing +x (flip=-1 faces left). About 40 units long, 26 tall at the ears."""
    f = Fig(d, x, base, s, flip)
    if sit:
        f.poly([(-10, 0), (-12, 6), (-9, 14), (-4, 22), (0, 30), (5, 33), (8, 31), (6, 22), (5, 12), (7, 4), (10, 0)])
        f.poly([(3, 30), (6, 36), (8, 40), (10, 38), (12, 37), (17, 34), (18, 32), (13, 31), (10, 28), (6, 25)])
        f.poly([(6, 38), (7, 45), (9, 39)]); f.poly([(9, 39), (11, 45), (12, 38)])
        f.poly([(-11, 2), (-19, 3), (-24, 6), (-20, 1), (-12, -0.5)])
        f.limb([(4, 22), (5, 10), (5.5, 0.5)], [3.2, 2.6, 2.4])
        f.limb([(8, 22), (9, 10), (10, 0.5)], [3.2, 2.6, 2.4])
        return f
    # body: a deep chest, a tucked belly, a ruff at the neck
    f.poly([(-17, 19), (-13, 24), (-3, 24.5), (7, 26), (12, 28), (16, 24), (15, 14), (11, 10.5), (5, 11), (-3, 13.5), (-12, 13.5), (-17, 15)])
    if howl:
        f.poly([(8, 24), (12, 32), (16, 38), (19, 42), (21.5, 41), (20, 34), (18, 27), (16, 18)])
        f.poly([(15, 38), (16, 43), (18, 40)])
    else:
        f.poly([(7, 25), (11, 31), (15, 33), (19, 32.5), (24, 29.5), (27, 27.4), (26.6, 26), (21.5, 25), (18.5, 23), (17, 17), (13, 15)])
        f.poly([(12.8, 31), (13.8, 36), (16.4, 32)]); f.poly([(15.4, 32.4), (17.0, 36.4), (18.6, 31.8)])
    # a bushy tail, hanging
    f.poly([(-15, 22.5), (-20, 21), (-25, 16), (-28, 10), (-27, 7), (-24, 9), (-20, 13.5), (-16, 15.5)])
    # legs
    f.limb([(-12, 16), (-15, 8), (-13.5, 0.8)], [6.0, 3.4, 3.0])
    f.limb([(-9, 16), (-8, 8), (-9.5, 0.8)], [4.8, 3.0, 2.8])
    f.limb([(11, 14), (12, 7), (12.5, 0.8)], [5.2, 3.2, 2.9])
    f.limb([(7, 14), (6.5, 7), (5.5, 0.8)], [4.4, 2.9, 2.7])
    return f


# --- the scene ------------------------------------------------------------------------------------------

sc = Scene([(0.0, (13, 15, 32)), (0.45, (26, 27, 50)), (0.72, (50, 40, 60)), (1.0, (40, 34, 48))], seed=7)
sc.stars(120, 0.38)
sc.moon(w * 0.86, h * 0.24, 16 * S, halo=(50, 50, 70))
# a distant town: rooftops and a few lit windows
random.seed(21)
m, d = mask()
x = 0
roofs = []
while x < w * 0.48:
    bw = random.randint(34, 70) * S; bh = random.randint(36, 74) * S
    base = h * 0.80
    d.rectangle([x, base - bh, x + bw, h], fill=255)
    d.polygon([(x - 4 * S, base - bh), (x + bw / 2, base - bh - random.randint(16, 30) * S), (x + bw + 4 * S, base - bh)], fill=255)
    if random.random() < 0.4:
        d.rectangle([x + bw * 0.7, base - bh - 26 * S, x + bw * 0.7 + 6 * S, base - bh], fill=255)
    roofs.append((x, bw, bh))
    x += bw + random.randint(-6, 10) * S
d.ellipse([w * 0.18, h * 0.80 - 150 * S, w * 0.18 + 44 * S, h * 0.80 - 106 * S], fill=255)  # a tower's dome
d.rectangle([w * 0.18 + 8 * S, h * 0.80 - 130 * S, w * 0.18 + 36 * S, h], fill=255)
sc.fill(m, (22, 22, 36))
d = sc.draw()
random.seed(8)
for (x, bw, bh) in roofs:
    for _ in range(random.randint(0, 2)):
        wx = x + random.uniform(0.15, 0.75) * bw; wy = h * 0.80 - random.uniform(0.25, 0.8) * bh
        d.rectangle([wx, wy, wx + 4 * S, wy + 6 * S], fill=(255, 196, 110, 200))
sc.hills(h * 0.86, 4 * S, (16, 16, 24), 5, 60 * S)

CX = w * 0.64
G = h * 0.88  # the ground line under the stall
# the stall's back wall and posts
d = sc.draw()
d.rectangle([CX - 120 * S, G - 120 * S, CX + 120 * S, G], fill=(20, 17, 22, 255))
for px_ in (CX - 118 * S, CX + 112 * S):
    d.rectangle([px_, G - 128 * S, px_ + 6 * S, G], fill=(30, 22, 20, 255))
# shelves with jars and goods on the back wall
for sy in (G - 96 * S, G - 70 * S):
    d.rectangle([CX - 110 * S, sy, CX + 106 * S, sy + 3 * S], fill=(46, 32, 24, 255))
    random.seed(int(sy))
    xx = CX - 104 * S
    while xx < CX + 96 * S:
        jw = random.randint(6, 12) * S; jh = random.randint(8, 16) * S
        d.rounded_rectangle([xx, sy - jh, xx + jw, sy], radius=2 * S, fill=(38, 30, 34, 255))
        xx += jw + random.randint(3, 8) * S

LAMP = (CX - 30 * S, G - 128 * S)
lights = [(LAMP[0], LAMP[1], (255, 200, 110), 1.8, 260 * S)]
# the lantern's light (before the counter so the counter front stays dark)
sc.light(LAMP[0], LAMP[1] + 40 * S, (150, 105, 40), 160 * S, 0.85)
sc.light(LAMP[0], LAMP[1] + 6 * S, (255, 210, 120), 46 * S, 1.0)

# the trader behind the counter (only the upper body shows)
LAMP = (CX - 30 * S, G - 128 * S)
lights = [(LAMP[0], LAMP[1], (255, 200, 110), 1.8, 260 * S)]
m, d = mask(); f = Fig(d, CX + 34 * S, G - 22 * S, 1.45, flip=-1)
f.human({"la": [(-6, 50), (-9, 40), (-4, 34)], "ra": [(6, 50), (13, 44), (20, 46)]}, head=(1, 58), hood=False, hair=False)
f.poly([(-5.5, 60), (5.5, 60), (8, 62), (4, 66), (-4, 66), (-8, 62)])  # a cap
sc.sil(m, lights=lights)

# the counter and its goods
d = sc.draw()
d.rectangle([CX - 112 * S, G - 46 * S, CX + 106 * S, G - 40 * S], fill=(60, 42, 30, 255))
d.rectangle([CX - 108 * S, G - 40 * S, CX + 102 * S, G], fill=(20, 16, 18, 255))
for i in range(5):
    xx = CX - 108 * S + i * 42 * S
    d.line([(xx, G - 40 * S), (xx, G)], fill=(30, 24, 24, 255), width=S)
# the coin scale on the counter
m, d = mask(); f = Fig(d, CX - 50 * S, G - 46 * S, 1.0)
f.poly([(-9, 0), (9, 0), (2, 3), (-2, 3)]); f.line((0, 2), (0, 32), 2.0); f.disc(0, 33, 2)
f.line((-22, 30), (22, 34), 1.4)
for sx, sy in ((-22, 30), (22, 34)):
    f.line((sx, sy), (sx - 6, sy - 14), 0.6); f.line((sx, sy), (sx + 6, sy - 14), 0.6)
    f.poly([(sx - 8, sy - 14), (sx + 8, sy - 14), (sx + 5, sy - 17), (sx - 5, sy - 17)])
sc.sil(m, color=(26, 20, 16), lights=[(LAMP[0], LAMP[1], (255, 210, 120), 2.2, 200 * S)])
# coin stacks and a few gleaming coins
d = sc.draw()
for i, (cx_, n) in enumerate(((CX - 8 * S, 5), (CX + 4 * S, 3), (CX - 80 * S, 4))):
    for j in range(n):
        y = G - 46 * S - j * 2.6 * S
        d.ellipse([cx_ - 5 * S, y - 2 * S, cx_ + 5 * S, y + 1 * S], fill=(200, 150, 50, 255))
        d.line([(cx_ - 5 * S, y), (cx_ + 5 * S, y)], fill=(120, 80, 30, 255), width=S)
for cx_, cy_ in ((CX - 69 * S, G - 82 * S), (CX - 30 * S, G - 82 * S)):
    d.ellipse([cx_ - 3 * S, cy_ - 1.5 * S, cx_ + 3 * S, cy_ + 1.5 * S], fill=(255, 210, 110, 255))

# the awning: dark stripes, lit from below at its edge
m, d = mask()
top_, edge = G - 160 * S, G - 128 * S
d.polygon([(CX - 132 * S, edge), (CX - 108 * S, top_), (CX + 108 * S, top_), (CX + 132 * S, edge)], fill=255)
for i in range(11):
    x0 = CX - 132 * S + i * 24 * S
    d.ellipse([x0, edge - 6 * S, x0 + 24 * S, edge + 8 * S], fill=255)
stripes = Image.new("RGBA", (w, h))
sd = ImageDraw.Draw(stripes)
for i in range(-2, 14):
    x0 = CX - 132 * S + i * 24 * S
    sd.polygon([(x0, edge + 10 * S), (x0 + 24 * S, edge + 10 * S), (x0 + 24 * S + (i - 5.5) * 3 * S, top_), (x0 + (i - 6.5) * 3 * S, top_)],
               fill=(70, 30, 34, 255) if i % 2 else (40, 30, 42, 255))
sc.img.paste(stripes, (0, 0), m)
sc.light(LAMP[0], edge, (110, 70, 30), 90 * S, 0.7, squash=0.4)

# the lantern hanging from the awning
d = sc.draw()
lx, ly = LAMP
d.line([(lx, edge), (lx, ly - 10 * S)], fill=(20, 16, 14, 255), width=S)
d.polygon([(lx - 7 * S, ly - 9 * S), (lx + 7 * S, ly - 9 * S), (lx + 4 * S, ly - 14 * S), (lx - 4 * S, ly - 14 * S)], fill=(28, 20, 14, 255))
d.rounded_rectangle([lx - 6 * S, ly - 9 * S, lx + 6 * S, ly + 9 * S], radius=3 * S, fill=(255, 214, 120, 255))
d.rectangle([lx - 1 * S, ly - 9 * S, lx + 1 * S, ly + 9 * S], fill=(60, 40, 20, 255))
d.rectangle([lx - 7 * S, ly + 9 * S, lx + 7 * S, ly + 12 * S], fill=(28, 20, 14, 255))
sc.light(lx, ly, (255, 220, 140), 22 * S, 1.0)

# crates and sacks on the ground in front, and a customer
m, d = mask()
for (bx, bw, bh) in ((CX + 116 * S, 38, 30), (CX + 140 * S, 30, 24), (CX + 124 * S, 26, 20)):
    yb = G if bx != CX + 124 * S else G - 30 * S
    d.rectangle([bx, yb - bh * S, bx + bw * S, yb], fill=255)
d.ellipse([CX - 150 * S, G - 30 * S, CX - 118 * S, G + 2 * S], fill=255)
d.polygon([(CX - 144 * S, G - 26 * S), (CX - 134 * S, G - 38 * S), (CX - 126 * S, G - 26 * S)], fill=255)
sc.sil(m, color=(16, 13, 14), lights=[(LAMP[0], LAMP[1], (255, 190, 100), 1.6, 260 * S)])
d = sc.draw()
for (bx, bw, bh) in ((CX + 116 * S, 38, 30), (CX + 140 * S, 30, 24)):
    d.line([(bx, G - bh * S), (bx + bw * S, G)], fill=(30, 24, 22, 255), width=S)
m, d = mask(); f = Fig(d, CX - 168 * S, G + 6 * S, 1.35)
f.human({"ra": [(6, 50), (12, 40), (19, 44)], "la": [(-6, 50), (-7, 38), (-5, 28)]}, hood=True, cloak=8, pack=True)
f.disc(19, 46, 2.2)
sc.sil(m, lights=lights)

m, d = mask()
d.rectangle([0, G, w, h], fill=255)
sc.fill(m, (16, 15, 20))

if __name__ == "__main__":
    sc.finish(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
