# 플레이어 주문 투사체 시트 생성기 → assets/sprites/fx/spell_shots.png
# 줄 = 원소(FIRE ICE LIGHTNING EARTH WIND SHADOW), 칸 = 화살 24x11 두 장 + 구체 17x17 두 장.
# 색은 PixelEffectGenerator.ELEMENT_COLORS의 3색 + 흰색만 쓴다. 실행: python art/fx/spell_shots.py
import math, os, sys
from PIL import Image

PAL = [("ff6b1a", "ffd166", "9e1919"), ("5ce1e6", "e0fbff", "1b6ca8"), ("ffe600", "ffffff", "7f5af0"),
       ("a47148", "d4a373", "583101"), ("80ed99", "e9fff0", "22577a"), ("9d4edd", "e0aaff", "240046")]
AW, AH, OS = 24, 11, 17
# 글자: # 기본  + 코어  - 어두움  W 흰색
ARROWS = [
 # 불: 꼬리가 갈라지는 불꽃
 ["""
.
....--
..-.-###--
......-#####--
-.--####++++###-
...-##+++WWWWW++##-
.-.--###+++WW+++##-
....-.-###++++##-
...-###-.-###--
.....--
.
""", """
.
.......--
...--###-.---
.-..-.-#####--
....-###++++###-
-.-###+++WWWWW++##-
...-.-###+++WW++##-
..-####-###+++##-
....--..-.###--
......-
.
"""],
 # 얼음: 각진 고드름 창
 ["""
.
.
...........-#
......-.-##++##
..-..-##+WWWWW+##+
.-##-#++++WWWWWWWW+++W
..-..-####+++++###-
......-.-#####--
...........--
.
.
""", """
.
...............+
...........-#..W
......-.-##++#+W+
.-.-.-##+WWWW+WWWW+
..-#-#++++WWWW+W+++++W
.-.-.-####+++++W##-
......-.-#####-+
...........--
.
.
"""],
 None,
 # 대지: 묵직한 돌 창촉
 ["""
.
.........-----
...--..-+++++++--
...--.-+++++#+####-
......-++####-#####+-
.-#...-###-########++#-
......-####-######---
..--..-#####-###---
..--...--------
.........--
.
""", """
.
.........-----
..--...-+++++++--
..--..-+++++#+####-
......-++####-#####+-
...-#.-###-########++#-
......-####-######---
...--.-#####-###---
...--..--------
.........--
.
"""],
 # 바람: 초승달 칼날 + 바람 줄
 ["""
..........-##
............-#+#
...-####......##+#
...............#+W+
..-.............#+W+
-#####+++++.....#+WW#
..-.............#+W+
...............#+W+
.....-####....##+#
............-#+#
..........-##
""", """
..........-##
............-#+#
......-####...##+#
...............#+W+
....-...........#+W+
...-####+++++...#+WW#
....-...........#+W+
...............#+W+
..-####.......##+#
............-#+#
..........-##
"""],
 # 그림자: 갈라진 꼬리의 어둠 화살
 ["""
.
.##...##
...###..####
.....######-##
.......##-----###
-.#.##+#--+WW+--+++#
.......##-----###
.....######-##
.##.##..####
....##
.
""", """
.
....##
.##.##..####
.....######-##
.......##-----###
.-#.##+#--+WW+--+++#
.......##-----###
.....######-##
...###..####
.##...##
.
"""],
]

def put(px, x, y, c, w, h):
    if 0 <= x < w and 0 <= y < h:
        px[(x, y)] = c

def line(px, pts, c, th, w, h):
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        n = max(abs(x1 - x0), abs(y1 - y0), 1)
        for i in range(n + 1):
            x, y = round(x0 + (x1 - x0) * i / n), round(y0 + (y1 - y0) * i / n)
            for t in range(th):
                put(px, x, y + t - th // 2, c, w, h)

def arrow(e, f):
    px = {}
    if ARROWS[e] is None:   # 번개: 지그재그, 두 번째 장은 위아래가 뒤집힌다
        pts = [(0, 6), (5, 2), (8, 7), (13, 2), (15, 7), (22, 5)]
        if f: pts = [(x, 10 - y) for x, y in pts]
        line(px, pts, "#", 3, AW, AH)
        line(px, pts[1:], "W", 1, AW, AH)
        for x, y in ([(3, 9), (11, 9), (18, 2)] if f == 0 else [(4, 1), (12, 1), (18, 8)]):
            put(px, x, y, "-", AW, AH); put(px, x + 1, y, "-", AW, AH)
        return px
    rows = ARROWS[e][f].strip("\n").split("\n")
    assert len(rows) == AH, (e, f, len(rows))
    for y, r in enumerate(rows):
        assert len(r) <= AW, (e, f, y)
        for x, c in enumerate(r):
            if c != ".": px[(x, y)] = c
    return px

TONGUE = [{-5: 2, -4: 3, -3: 1, -1: 2, 0: 4, 1: 3, 2: 1, 4: 2, 5: 1}, {-5: 1, -4: 1, -2: 2, -1: 4, 0: 3, 1: 1, 3: 2, 4: 3, 5: 2}]

def orb(e, f):
    px, c = {}, 8
    for y in range(OS):
        for x in range(OS):
            dx, dy = x - c, y - c
            d, a = math.hypot(dx, dy), math.atan2(dy, dx)
            k = None
            if e == 0:   # 화염구: 위쪽 혀가 일렁인다
                r = 6.1
                d2 = math.hypot(dx, dy - 1.5)
                top = 1.5 - math.sqrt(max(0.0, r * r - dx * dx)) - TONGUE[f].get(dx, 0)
                if d2 <= r: k = "W" if d2 < 1.9 else "+" if d2 < 3.7 else "#" if d2 < 5.2 or dy < 0 else "-"
                elif abs(dx) <= 5 and top <= dy < 1.5: k = "-" if dy < top + 1 and abs(dx) > 1 else "#"
                if k == "#" and abs(dx) <= 1 and -5 < dy < 0: k = "+"
            elif e == 1: # 육각 결정
                h = max(abs(dy) * 1.0, abs(dx) * .87 + abs(dy) * .5)
                if h <= 7 and abs(dx) <= 7:
                    k = "-" if h > 6 else "#"
                    if h <= 6 and dy < 0 and dx < 1: k = "+"
                    if h <= 6 and (dx == 0 or abs(abs(dy) - abs(dx) * .58) < .5): k = "W" if h < 4 else "+"
            elif e == 2: # 전기 구슬
                if d <= 5.4: k = "W" if d < 2.6 else "#"
                if 4.2 < d <= 5.4 and int((a + math.pi) * 3 + f) % 3 == 0: k = "-"
            elif e == 3: # 금 간 바위
                r = 7.2 - .7 * math.cos(a * 5 + .6)
                if d <= r: k = "-" if d > r - 1.1 else "+" if dx + dy < -4 else "#" if dx + dy < 5 else "-"
            elif e == 4: # 소용돌이 (두 팔)
                s = (a + d * .62 - f * math.pi / 2) % math.pi
                if d <= 7.4 and s < 1.25: k = "W" if d < 2.5 else "+" if s < .55 else "#"
                if d <= 1.5: k = "W"
                elif d > 6.3 and k: k = "-" if s > .8 else k
            else:        # 가운데가 빈 어둠 구슬 + 떠도는 조각
                if d <= 6.4: k = "-" if d < 3.6 else "+" if d < 4.6 and dx - dy < 2 else "#"
                if d < 1.2: k = "W"
            if k: px[(x, y)] = k
    if e == 2:
        for i in range(4):
            a = i * math.pi / 2 + (.35 if f == 0 else 1.1)
            p = [(round(c + math.cos(a + o) * r), round(c + math.sin(a + o) * r)) for r, o in ((5, 0), (6.6, .3), (8, -.05))]
            line(px, p, "#", 1, OS, OS); put(px, *p[1], "W", OS, OS)
    if e == 3:           # 금: 두 장에서 안쪽 빛만 바뀐다
        line(px, [(10, 2), (8, 6), (10, 9), (7, 14)], "-", 1, OS, OS); line(px, [(8, 6), (4, 8)], "-", 1, OS, OS)
        for x, y in ([(8, 6), (10, 9)] if f else [(9, 8), (8, 12)]): px[(x, y)] = "+"
    if e == 1:
        for x, y in ([(12, 3), (11, 3), (13, 3), (12, 2), (12, 4)] if f else [(4, 11), (4, 12), (4, 10), (3, 11), (5, 11)]): px[(x, y)] = "W"
    if e == 5:
        for i in range(5):
            a = i * math.tau / 5 + f * .63
            x, y = round(c + math.cos(a) * 7.6), round(c + math.sin(a) * 7.6)
            put(px, x, y, "#", OS, OS); put(px, round(c + math.cos(a + .22) * 7), round(c + math.sin(a + .22) * 7), "#", OS, OS)
    return px

def build():
    im = Image.new("RGBA", (AW * 2 + OS * 2, OS * 6))
    for e in range(6):
        m = dict(zip("#+-", PAL[e])); m["W"] = "ffffff"
        for f in range(2):
            for px, ox in ((arrow(e, f), f * AW), (orb(e, f), AW * 2 + f * OS)):
                for (x, y), k in px.items():
                    im.putpixel((ox + x, e * OS + y), tuple(bytes.fromhex(m[k])) + (255,))
    return im

if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../assets/sprites/fx/spell_shots.png")
    im = build()
    cols = sorted({p for p in im.get_flattened_data() if p[3]})
    p = Image.new("P", im.size, 0)   # 인덱스 팔레트, 0번 = 투명
    p.putpalette([0, 0, 0] + [v for c in cols for v in c[:3]])
    idx = {c: i + 1 for i, c in enumerate(cols)}
    p.putdata([idx.get(q, 0) for q in im.get_flattened_data()])
    p.save(out, transparency=0, optimize=True)
    print(out, im.size, len(cols), "colors", os.path.getsize(out), "bytes")
