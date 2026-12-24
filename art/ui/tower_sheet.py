# 탑(시작) 화면 그림 생성기 → assets/sprites/ui/tower.png (128x144, 인덱스 PNG)
#   (0,0) 탑 꼭대기 88x112 | (0,112) 탑 몸통 한 토막 88x32 (아래로 이어 붙인다)
#   (88,0) 달 40x40 | (88,40) 먼 산 40x40 (옆으로 이어 붙인다)
# 난수 없음. 실행: python art/ui/tower_sheet.py
import os
from PIL import Image

C = {'K': '140c22', 'N': '1c1430', 'P': '2b2140', 'p': '3d2f5c', 'L': '56457f', 'l': '8d7bbd', 'G': 'd6ae52', 'g': '8c682e',
 'Y': 'ffe9a8', 'o': '7b4dd6', 'q': '4c2c96', 'O': 'c79bff', 'W': 'f6f0ff', 'F': 'ff9f43', 'v': '241a3a', 'M': 'd9cdf2', 'm': 'b3a6d6'}
PAL = {k: tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,) for k, h in C.items()}
img = Image.new('RGBA', (128, 144), (0, 0, 0, 0))
CX = 43.5

def px(x, y, c):
    img.putpixel((int(x), int(y)), PAL[c])

def stone(x, y, x0, x1):  # 벽돌: 왼쪽이 밝고 오른쪽이 어둡다
    t = (x - x0) / (x1 - x0)
    base = 'L' if t < 0.16 else 'p' if t < 0.62 else 'P'
    row = y // 6
    if y % 6 == 5 or (x + (row % 2) * 6) % 12 == 0:
        return {'L': 'p', 'p': 'P', 'P': 'N'}[base]
    if (x * 7 + row * 13) % 41 < 3 and y % 6 == 0:
        return {'L': 'l', 'p': 'L', 'P': 'p'}[base]
    return base

def wall(x0, x1, y0, y1):
    for y in range(y0, y1):
        for x in range(x0, x1 + 1):
            px(x, y, 'K' if x in (x0, x1) else stone(x, y, x0, x1))

def window(cx, y0, w=8, h=13):
    for j in range(-2, h + 2):
        for i in range(-2, w + 2):
            r = min(i, w - 1 - i)
            top = 2 - r if r < 2 else 0
            inside = 0 <= i < w and top <= j < h
            edge = -1 <= i <= w and top - 1 <= j <= h
            if inside:
                c = 'g' if i in (w // 2 - 1, w // 2) and False else ('Y' if j < 5 and 2 <= i < w - 2 else 'F' if j > h - 4 else 'G')
                if i == w // 2 or j == h // 2 + 1:
                    c = 'K'
                px(cx - w // 2 + i, y0 + j, c)
            elif edge:
                px(cx - w // 2 + i, y0 + j, 'K')
            elif j == h + 1:
                px(cx - w // 2 + i, y0 + j, 'l')

# 지붕: 끝이 살짝 휜 고깔
for y in range(12, 62):
    t = (y - 12) / 49
    half = 1.5 + 30 * t ** 1.35
    x0, x1 = round(CX - half), round(CX + half)
    for x in range(x0, x1 + 1):
        u = (x - x0) / max(1, x1 - x0)
        c = 'o' if u < 0.3 else 'q' if u < 0.75 else 'P'
        if y % 8 == 7 or (x + (y // 8 % 2) * 4) % 8 == 0 and y % 8 > 4:
            c = {'o': 'q', 'q': 'P', 'P': 'N'}[c]
        elif u < 0.12:
            c = 'O'
        px(x, y, 'K' if x in (x0, x1) else c)
# 처마 금띠
for y, c in ((62, 'K'), (63, 'Y'), (64, 'G'), (65, 'g'), (66, 'K')):
    for x in range(9, 79):
        px(x, y, 'K' if x in (9, 78) else c)
# 꼭대기 보주
for y in range(13):
    for x in range(37, 51):
        d = ((x - CX) ** 2 + (y - 6) ** 2) ** 0.5
        if d < 6.3:
            h = ((x - 41) ** 2 + (y - 4) ** 2) ** 0.5
            px(x, y, 'K' if d > 5.3 else 'W' if h < 1.6 else 'O' if h < 4 else 'o')
for x in range(40, 48):
    px(x, 12, 'G'); px(x, 13, 'g')
# 방: 큰 창 세 개
wall(16, 71, 67, 92)
for cx in (28, 44, 60):
    window(cx, 72)
# 난간 (톱니) 과 받침
for y in range(90, 104):
    for x in range(6, 82):
        if y < 95 and (x - 6) % 12 >= 8:
            continue
        edge = x in (6, 81) or y in (90, 103) or (y < 95 and (x - 6) % 12 in (0, 7))
        px(x, y, 'K' if edge else 'G' if y == 96 else 'g' if y == 97 else stone(x, y, 6, 81))
for y in range(104, 112):
    k = (y - 104)
    x0, x1 = 10 + k, 77 - k
    for x in range(x0, x1 + 1):
        px(x, y, 'K' if x in (x0, x1) else 'P' if y < 106 else stone(x, y, x0, x1))
# 몸통 한 토막 (32px 주기: 벽돌 6px과 맞지 않으므로 8px 벽돌로 따로)
def body(x, y):
    t = (x - 18) / 51
    base = 'L' if t < 0.16 else 'p' if t < 0.62 else 'P'
    row = y // 8
    if y % 8 == 7 or (x + (row % 2) * 8) % 16 == 0:
        return {'L': 'p', 'p': 'P', 'P': 'N'}[base]
    if y % 8 == 0 and (x + row * 5) % 23 < 4:
        return {'L': 'l', 'p': 'L', 'P': 'p'}[base]
    return base
for y in range(32):
    for x in range(18, 70):
        px(x, 112 + y, 'K' if x in (18, 69) else body(x, y))
# 달
for y in range(40):
    for x in range(40):
        d = ((x - 19.5) ** 2 + (y - 19.5) ** 2) ** 0.5
        if d < 17:
            crater = any((x - a) ** 2 + (y - b) ** 2 < r * r for a, b, r in ((13, 13, 3.5), (25, 21, 4.5), (15, 27, 2.5), (26, 10, 2)))
            px(88 + x, y, 'm' if crater or ((x - 14) ** 2 + (y - 14) ** 2) ** 0.5 > 17 else 'M')
# 먼 산 (40px 주기)
H = [0, 1, 2, 4, 6, 7, 9, 12, 14, 15, 17, 18, 16, 14, 13, 11, 9, 8, 6, 5, 6, 8, 9, 11, 10, 12, 13, 11, 9, 8, 6, 5, 4, 5, 6, 5, 3, 2, 1, 0]
for x in range(40):
    for y in range(18 - H[x], 40):
        top = y - (18 - H[x])
        px(88 + x, 40 + y, 'P' if top < 1 else 'v')

here = os.path.dirname(os.path.abspath(__file__))
out = os.path.join(here, '..', '..', 'assets', 'sprites', 'ui', 'tower.png')
used = sorted({p[1] for p in img.getcolors(65536)})
q = Image.new('P', img.size)
q.putpalette([v for c in used for v in c[:3]])
q.putdata([used.index(img.getpixel((x, y))) for y in range(img.height) for x in range(img.width)])
q.save(out, optimize=True, transparency=bytes(c[3] for c in used))
print(os.path.getsize(out), 'bytes', len(used), 'colors')
