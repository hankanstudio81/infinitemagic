# 플레이어 주문 이펙트 시트 생성기 → assets/sprites/fx/spell_fx.png (288x544)
# 원소마다 48px 높이 한 줄: 폭발 48x48 4장 | 적중 24x24 4장, 그 아래 발사 16x16 3장 + 소멸 16x16 3장.
# 맨 아래 16px 줄: 색을 곱해 쓰는 흰 그림 (링 16, 빛 16, 베기 24x3, 점 2x2).
# 그 아래: 파동 40x36 원소별 4장 (한 줄에 7칸). 위쪽 절반만 두고 그릴 때 아래로 뒤집는다. 왼쪽 아래 = 시전 위치.
# 맨 아래: 원소 반응 32x32 3장씩, 한 줄에 9칸 (증기 파쇄 화염폭풍 용암 뇌운 플라즈마 잠식).
# 난수 없이 공식만 쓴다. 색은 원소 3색 + 흰색. 실행: python art/fx/spell_fx.py
import math, os, sys
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from spell_shots import PAL, line
from spell_area import save

TAU = math.tau

def disc(px, n, r, bands, amp=0.0, k=5, ph=0.0, hole=0.0, cy=0.0):
    """울퉁불퉁한 원. bands = [(비율, 글자)…] 안쪽부터."""
    c = (n - 1) / 2
    for y in range(n):
        for x in range(n):
            dx, dy = x - c, y - c - cy
            a, d = math.atan2(dy, dx), math.hypot(dx, dy)
            rr = r * (1 + amp * (math.sin(k * a + ph) + .6 * math.sin((k * 2 + 1) * a - ph * 2)))
            if d > rr or d < hole * rr: continue
            q = d / max(rr, .01)
            for lim, ch in bands:
                if q <= lim:
                    px[(x, y)] = ch; break

def dots(px, n, cnt, r, size, ch, ph=0.0, jitter=.18, rise=0.0):
    c = (n - 1) / 2
    for i in range(cnt):
        a = ph + TAU * i / cnt + .35 * math.sin(i * 2.4)
        rr = r * (1 - jitter + jitter * 2 * ((i * 7) % 5) / 4)
        s = max(1, size - (i % 2))
        x0, y0 = round(c + math.cos(a) * rr - s / 2), round(c + math.sin(a) * rr - rise * ((i * 3) % 4) / 3 - s / 2)
        for y in range(s):
            for x in range(s):
                if s >= 4 and x in (0, s - 1) and y in (0, s - 1): continue
                k = ch if len(ch) == 1 else (ch[1] if x + y <= (s - 1) * .6 else ch[0] if x + y < (s - 1) * 1.6 else ch[2])
                if 0 <= x0 + x < n and 0 <= y0 + y < n: px[(x0 + x, y0 + y)] = k

def spike(px, n, a, r0, r1, w, body, edge):
    """바깥으로 뾰족한 결정 조각"""
    c = (n - 1) / 2
    ca, sa = math.cos(a), math.sin(a)
    for y in range(n):
        for x in range(n):
            dx, dy = x - c, y - c
            u, v = dx * ca + dy * sa, -dx * sa + dy * ca
            if u < r0 or u > r1: continue
            t = (u - r0) / max(r1 - r0, .01)
            half = w * (t / .3 if t < .3 else (1 - t) / .7) + .35
            if abs(v) <= half: px[(x, y)] = body if v < half * .35 else edge

def bolt(px, n, a, r0, r1, bend, body, core):
    c = (n - 1) / 2
    pts = []
    for i in range(4):
        r = r0 + (r1 - r0) * i / 3
        o = bend * (1 if i % 2 else -1) * (0 if i == 0 else 1)
        pts.append((round(c + math.cos(a) * r - math.sin(a) * o), round(c + math.sin(a) * r + math.cos(a) * o)))
    if core: line(px, pts, body, 2, n, n)
    line(px, pts, core or body, 1, n, n)

def swirl(px, n, r0, r1, turn, ph, width, arms=3):
    c = (n - 1) / 2
    for arm in range(arms):
        for i in range(90):
            t = i / 89
            r = r0 + (r1 - r0) * t
            a = ph + arm * TAU / arms + turn * t
            w = width * math.sin(math.pi * min(1, t * 1.05))
            for j in range(int(w) + 1):
                x, y = round(c + math.cos(a) * (r - j)), round(c + math.sin(a) * (r - j))
                if 0 <= x < n and 0 <= y < n:
                    px[(x, y)] = "-" if t < .12 else "#" if j or t < .4 else "+" if t < .7 else "W"

def boom(e, n, f):
    """원소별 터지는 효과 4장. n = 칸 크기 (48 폭발, 24 적중)."""
    px, R, big = {}, n / 2 - .5, n >= 40
    if e == 0:      # 불: 화염 덩어리 → 속이 비며 불티가 솟는다
        if f == 0: disc(px, n, R * .48, [(.55, "W"), (1, "+")], .06, 5)
        if f == 1: disc(px, n, R * .78, [(.36, "W"), (.62, "+"), (.88, "#"), (1, "-")], .09, 6, 1)
        if f == 2: disc(px, n, R * .88, [(.62, "+"), (.86, "#"), (1, "-")], .10, 7, 2.2, .48); dots(px, n, 6 if big else 4, R * .35, 2, "#", .4)
        if f == 3: dots(px, n, 13 if big else 7, R * .78, 4 if big else 2, "#", .2, .2, R * .2); dots(px, n, 9 if big else 5, R * .7, 2, "+", .9, .2, R * .35); dots(px, n, 7 if big else 3, R * .9, 2, "-", 1.4, .08)
    elif e == 1:    # 얼음: 결정 가시가 뻗고 조각나 흩어진다
        m = 10 if big else 6
        if f == 0: disc(px, n, R * .4, [(.6, "W"), (1, "+")], .08, 6)
        if f in (1, 2):
            for i in range(m):
                long = 1 if i % 2 == 0 else .72
                r0, r1 = (0, R * .74 * long) if f == 1 else (R * .34, R * long)
                spike(px, n, i * TAU / m + .26, r0, r1, R * (.15 if f == 1 else .12), "+" if i % 2 == 0 else "#", "#" if i % 2 == 0 else "-")
            if f == 1: disc(px, n, R * .3, [(1, "W")])
        if f == 3:
            for i in range(m): spike(px, n, i * TAU / m + .26, R * .72, R * (1 if i % 2 == 0 else .9), R * .07, "+" if i % 2 else "#", "-")
            dots(px, n, m // 2, R * .45, 1, "W", .7)
    elif e == 2:    # 번개: 사방으로 갈라지는 번개 가지
        m = 8 if big else 5
        if f == 0: disc(px, n, R * .42, [(.65, "W"), (1, "#")], .12, 4)
        if f in (1, 2):
            for i in range(m):
                a = i * TAU / m + (.2 if f == 1 else .5)
                L = R * ((.8 if f == 1 else .98) * (1 if i % 2 == 0 else .75))
                bolt(px, n, a, R * (.12 if f == 1 else .4), L, R * .11 * (1 if (i + f) % 2 else -1), "#", "W")
            if f == 1: disc(px, n, R * .28, [(.7, "W"), (1, "#")], .1, 5)
        if f == 3:
            for i in range(m): bolt(px, n, i * TAU / m + .35, R * .68, R * .95, R * .07, "-" if i % 2 else "#", "")
    elif e == 3:    # 대지: 돌덩이가 튀고 흙먼지가 깔린다
        m = 9 if big else 5
        if f == 0: disc(px, n, R * .46, [(.5, "+"), (.8, "#"), (1, "-")], .1, 5)
        if f == 1: disc(px, n, R * .7, [(.8, "#"), (1, "-")], .1, 7, 1, .42); dots(px, n, m, R * .52, 8 if big else 4, "#+-", .1)
        if f == 2: dots(px, n, 11 if big else 6, R * .62, 4 if big else 2, "-", .5); dots(px, n, m, R * .8, 7 if big else 4, "#+-", .1, .08)
        if f == 3: dots(px, n, m, R * .9, 4 if big else 2, "#+-", .1, .06); dots(px, n, 8 if big else 4, R * .6, 2, "-", .8)
    elif e == 4:    # 바람: 소용돌이가 돌며 벌어진다
        s = [(0, .5, 3.2), (.12, .8, 2.8), (.42, 1, 2.2), (.78, 1, 1.0)][f]
        swirl(px, n, R * s[0], R * s[1] - .5, s[2], f * .9, (3 if big else 1.6) * (1, 1, .8, .4)[f])
        if f == 0: disc(px, n, R * .16, [(1, "W")])
    else:           # 그림자: 넓게 물들었다가 안쪽으로 빨려든다
        if f == 0: disc(px, n, R * .94, [(.8, "-"), (.92, "#"), (1, "+")], .04, 7, 0, .5)
        if f == 1:
            disc(px, n, R * .66, [(.72, "-"), (.9, "#"), (1, "+")], .06, 6, 1, .0)
            for i in range(9 if big else 5): spike(px, n, i * TAU / (9 if big else 5) + .2, R * .7, R * .99, R * .05, "#", "#")
        if f == 2:
            disc(px, n, R * .4, [(.55, "-"), (.85, "#"), (1, "+")], .06, 5, 2)
            for i in range(9 if big else 5): spike(px, n, i * TAU / (9 if big else 5) + .5, R * .5, R * .78, R * .05, "#", "-")
        if f == 3:
            r = max(2, round(R * .3)); c = n // 2
            for i in range(-r, r + 1): px[(c + i, c)] = px[(c, c + i)] = "+" if abs(i) > r // 2 else "W"
            dots(px, n, 6 if big else 4, R * .42, 2, "#", .5)
    return px

def cast(e, f):     # 발사: 보주에서 번쩍. 원소의 터짐을 작게 줄여 쓰고 가운데 별빛을 얹는다
    px = {} if f == 0 else {k: v for k, v in boom(e, 16, 1 if f == 1 else 3).items()}
    r = (4, 7, 0)[f]
    for i in range(-r, r + 1):
        ch = "W" if abs(i) < r * .6 else "+"
        for p in ((8 + i, 8), (8, 8 + i)):
            if r and 0 <= p[0] < 16 and 0 <= p[1] < 16: px[p] = ch
    if f == 0: disc(px, 17, 2.6, [(1, "W")])
    return {k: v for k, v in px.items() if k[0] < 16 and k[1] < 16}

def fizzle(e, f):   # 소멸: 작은 조각으로 흩어진다
    px = {}
    if f == 0: disc(px, 16, 3.6, [(.5, "+"), (1, "#")], .15, 4, e)
    if f == 1: dots(px, 16, 6, 4.2, 3 if e == 3 else 2, "#", e * .5); dots(px, 16, 3, 2, 1, "+", e)
    if f == 2: dots(px, 16, 5, 6.2, 1, "#", e * .5 + .3); dots(px, 16, 3, 5, 1, "-", e)
    return px

WR = 40             # 파동 그림의 반경
def wave(e, f):
    """오른쪽으로 밀려나는 120도 부채꼴 띠의 위쪽 절반. (0, 35)가 시전 위치 바로 위 줄."""
    px = {}
    out = WR * (.46, .74, .93, 1.0)[f]
    th = (11, 13, 10, 5)[f]
    lim = math.radians(60)
    for y in range(36):
        for x in range(WR):
            dy, dx = 35.5 - y, x + .5
            d, a = math.hypot(dx, dy), math.atan2(dy, dx)
            if a > lim: continue
            t = math.sqrt(max(0, 1 - (a / lim) ** 2.4)) * th
            q = (out - d) / max(t, .01)     # 0 = 앞쪽 끝, 1 = 뒤쪽 끝
            arc = a * out                   # 호를 따라 잰 거리
            k = None
            if e == 0:
                q2 = q + .22 * math.sin(arc * .9 + f) + .12 * math.sin(arc * 2.1)
                if 0 <= q2 <= 1: k = "-" if q2 < .14 else "#" if q2 < .42 else "+" if q2 < .72 else "W" if f < 2 else "#"
                if f == 3 and (int(arc / 3) + int(d / 3)) % 2: k = None
            elif e == 1:
                tooth = abs((arc / 7 + .5) % 1 - .5) * 2     # 0 = 가시 끝
                if tooth * .62 <= q <= 1: k = "W" if q - tooth * .62 < .16 else "+" if (arc / 7 + .5) % 1 < .5 else "#"
                if k and q > .85: k = "-"
                if f == 3 and tooth > .55: k = None
            elif e == 2:
                z = .5 + .42 * (abs((arc / 8) % 1 - .5) * 4 - 1)
                if 0 <= q <= 1 and abs(q - z) < .17: k = "W"
                elif 0 <= q <= 1 and abs(q - z) < .34: k = "#"
                if not k and f in (1, 2) and int(arc) % 11 == 4 and 0 < q < 1.7: k = "-"
                if f == 3 and int(arc / 5) % 2: k = None
            elif e == 3:
                cell = arc / 8; u = (cell % 1 - .5) * 8; v = (q - .4 - .16 * (int(cell) % 2)) * th
                r = 4.4 - (int(cell) * 3 % 4) * .5 - (1.6 if f == 3 else 0)
                rr = math.hypot(u, v)
                if rr < r and q > -.1: k = "+" if v < -r * .3 else "#" if rr < r - 1 else "-"
                elif .55 < q < 1.05 and f < 3 and (x * 3 + y * 5) % 4 < 2: k = "-"
            elif e == 4:
                if 0 <= q <= .34: k = "W" if q < .2 else "+"
                elif .5 <= q <= .68 and a < lim * .8: k = "#"
                elif .86 <= q <= 1 and a < lim * .55: k = "#" if f < 2 else "-"
                if f == 3 and q > .4: k = None
            else:
                q2 = q + .1 * math.sin(arc * .8)
                if 0 <= q2 <= 1: k = "+" if q2 < .14 else "#" if q2 < .34 else "-"
                if q2 > .55 and abs((arc / 6) % 1 - .5) < (q2 - .55): k = None
                if .9 < q2 < 1 and k: k = "#"
                if f == 3 and q2 > .5: k = None
            if k: px[(x, y)] = k
    return px

# 반응 색: 두 원소의 색만 쓴다 (불 f/F/r, 얼음 i/I/b, 번개 y/v, 대지 e/E/d, 바람 g/G/t, 그림자 s/S/k)
RC = dict(zip("fFriIbyWveEdgGtsSk", [c for p in PAL for c in p]))
def ell(px, x0, y0, rx, ry, top, mid, low):
    for y in range(32):
        for x in range(32):
            u, v = (x - x0) / rx, (y - y0) / ry
            if u * u + v * v < .97: px[(x, y)] = top if v < -.25 and u < .45 else low if v > .5 else mid

def remap(px, m): return {k: m.get(v, v) for k, v in px.items()}

def react(n, f):
    px = {}
    if n == 0:      # 증기: 김 덩어리가 피어오르며 갈라진다
        if f == 0: dots(px, 32, 6, 8, 3, "f", .3); ell(px, 16, 18, 8, 6, "W", "I", "i")
        if f == 1: ell(px, 9, 18, 6, 5, "W", "I", "i"); ell(px, 23, 17, 6, 5, "W", "I", "i"); ell(px, 16, 12, 8, 7, "W", "I", "i")
        if f == 2: ell(px, 6, 13, 4, 3.4, "I", "i", "b"); ell(px, 25, 11, 4.4, 3.6, "I", "i", "b"); ell(px, 15, 5, 5, 4, "W", "I", "i"); ell(px, 17, 19, 2.6, 2, "I", "i", "i")
    elif n == 1:    # 파쇄: 얼음이 번개 금을 따라 깨진다
        if f == 0:
            disc(px, 32, 11, [(.8, "i"), (1, "b")], .05, 6)
            for i in range(5): bolt(px, 32, i * TAU / 5 + .3, 0, 12, 1.6, "y", "W")
        if f == 1:
            for i in range(8): spike(px, 32, i * TAU / 8 + .2, 5, 15.5 if i % 2 else 12, 2.4, "I", "i")
            for i in range(4): bolt(px, 32, i * TAU / 4 + .6, 2, 11, 1.4, "y", "")
        if f == 2:
            for i in range(8): spike(px, 32, i * TAU / 8 + .2, 11, 15.5, 1.5, "I" if i % 2 else "i", "b")
            dots(px, 32, 5, 7, 1, "y", .4)
    elif n == 2:    # 화염 폭풍: 불길이 소용돌이친다
        s = [(1, 9, 3.4), (2, 13, 3.0), (7, 15, 2.2)][f]
        swirl(px, 32, *s, f * 1.0, (3, 3.4, 2)[f], 4)
        px = remap(px, {"-": "r", "#": "f", "+": "F"})
        if f: dots(px, 32, 5, 13, 1, "G", f * .7)
    elif n == 3:    # 용암: 굳은 껍질 사이로 쇳물이 솟는다
        if f < 2:
            ell(px, 16, 20, (10, 14)[f], (5, 7)[f], "f", "f", "r")
            for i in range(6):
                a = i * TAU / 6 + .3; ell(px, 16 + math.cos(a) * (7, 10)[f], 20 + math.sin(a) * (3, 4.6)[f], 2.6, 1.7, "e", "d", "d")
            ell(px, 16, (17, 19)[f], (3, 5)[f], (3, 2)[f], "W", "F", "f")
        if f == 1:
            for x, y in ((8, 9), (16, 4), (23, 8)): ell(px, x, y, 2.4, 2.8, "F", "f", "r")
        if f == 2:
            for x, y in ((5, 15), (13, 23), (21, 24), (27, 16), (16, 14)): ell(px, x, y, 2.6, 1.8, "f", "r", "d")
            dots(px, 32, 5, 11, 1, "F", .8)
    elif n == 4:    # 뇌운: 구름에서 벼락이 떨어진다
        up = (0, 0, 1)[f]
        for x, y, a, b in ((9, 9, 6, 4.4), (22, 9, 6.4, 4.6), (16, 6, 7, 5)): ell(px, x, y - up, a - f * .5, b - f * .5, "G", "t", "v")
        if f == 0: dots(px, 32, 3, 5, 1, "y", .5)
        if f == 1:
            line(px, [(17, 12), (12, 19), (18, 20), (13, 30)], "y", 3, 32, 32); line(px, [(17, 12), (12, 19), (18, 20), (13, 30)], "W", 1, 32, 32)
            for q in ([(13, 30), (6, 27)], [(13, 30), (21, 28)]): line(px, q, "y", 1, 32, 32)
        if f == 2:
            for q in ([(16, 14), (13, 18)], [(17, 21), (14, 26)], [(13, 30), (7, 29)], [(15, 30), (22, 29)]): line(px, q, "v", 1, 32, 32)
    elif n == 5:    # 플라즈마: 흰 핵을 불과 번개가 감싼다
        if f == 0: disc(px, 32, 8, [(.55, "W"), (.8, "y"), (1, "f")], .08, 5)
        if f == 1:
            disc(px, 32, 12.5, [(.36, "W"), (.56, "y"), (.86, "f"), (1, "r")], .07, 6, 1)
            for i in range(6): bolt(px, 32, i * TAU / 6 + .2, 7, 15.5, 1.8, "y", "W")
        if f == 2:
            disc(px, 32, 13.5, [(.82, "f"), (1, "r")], .1, 7, 2, .7)
            for i in range(6): bolt(px, 32, i * TAU / 6 + .7, 9, 15.5, 1.4, "v" if i % 2 else "y", "")
    else:           # 잠식: 그림자가 안으로 말려들어 생명을 빨아들인다
        s = [(9, 15.5, -2.2), (4, 13, -2.8), (1, 8, -3.2)][f]
        swirl(px, 32, *s, 1 - f * .8, (2, 3, 2.6)[f], 3)
        px = remap(px, {"-": "k", "#": "s", "+": "S", "W": "S"})
        if f: disc(px, 32, (0, 3.4, 5)[f], [(.5, "W" if f == 2 else "k"), (1, "S" if f == 2 else "s")])
    return px

def build():
    im = Image.new("RGBA", (288, 544))
    def blit(px, m, ox, oy):
        for (x, y), k in px.items(): im.putpixel((ox + x, oy + y), tuple(bytes.fromhex(m[k])) + (255,))
    for e in range(6):
        m = dict(zip("#+-", PAL[e])); m["W"] = "ffffff"; y = e * 48
        for f in range(4):
            blit(boom(e, 48, f), m, f * 48, y); blit(boom(e, 24, f), m, 192 + f * 24, y)
        for f in range(3):
            blit(cast(e, f), m, 192 + f * 16, y + 24); blit(fizzle(e, f), m, 240 + f * 16, y + 24)
    for y in range(16):     # 링, 3단계로 양자화한 빛
        for x in range(16):
            d = math.hypot(x - 7.5, y - 7.5) / 8
            if .7 <= d <= .95: im.putpixel((x, 288 + y), (255,) * 4)
            if d <= 1: im.putpixel((17 + x, 288 + y), (255, 255, 255, 255 if d < .4 else 153 if d < .7 else 64))
    for x in range(24):     # 베는 선: 양끝이 가늘고 흐리다
        q = abs(x - 11.5) / 12
        im.putpixel((34 + x, 289), (255, 255, 255, 255 if q < .4 else 153))
        if q < .55:
            for yy in (288, 290): im.putpixel((34 + x, yy), (255, 255, 255, 64))
    for y in range(4):      # 점(2x2)은 번개 선에도 늘려 쓰므로 바깥 1px까지 채운다
        for x in range(4): im.putpixel((60 + x, 288 + y), (255,) * 4)
    for i in range(24):
        m = dict(zip("#+-", PAL[i // 4])); m["W"] = "ffffff"
        blit(wave(i // 4, i % 4), m, i % 7 * WR, 304 + i // 7 * 36)
    for i in range(21):
        blit(react(i // 3, i % 3), RC, i % 9 * 32, 448 + i // 9 * 32)
    return im

if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../assets/sprites/fx/spell_fx.png")
    save(build(), out)
