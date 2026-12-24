# UI 시트 생성기 → assets/sprites/ui/ui.png (128x116, 인덱스 PNG)
# 석판 + 금장식 + 보주 (주인공 팔레트). 칸 좌표는 scripts/arena/ui_theme.gd의 상수와 같아야 한다.
#   y 0  : 패널 24x24 | 얇은 패널 16x16 | 칸 16x16 (기본, 선택) | 막대 틀 12x10 | 채움 띠 4x8 ×5 (체력·위험·경험치·보스·회색)
#   y 24 : 버튼 16x20 ×4 (기본, 강조, 눌림, 꺼짐) | 주 버튼 16x20 ×4
#   y 44 : 카드 16x24 ×8 (형태, 원소, 변형자, 트리거 × 기본, 선택)
#   y 68 : 아이콘 12x12, 한 줄 10개
# 난수 없음. 실행: python art/ui/ui_sheet.py
import os
from PIL import Image

C = {
 'K': '140c22', 'D': '0d0819', 'N': '1c1430', 'P': '2b2140', 'p': '3d2f5c', 'L': '56457f', 'l': '8d7bbd',
 'G': 'd6ae52', 'g': '8c682e', 'Y': 'ffe9a8', 'o': '7b4dd6', 'q': '4c2c96', 'O': 'c79bff', 'W': 'f6f0ff',
 'C': '5ce1e6', 'c': '1b6ca8', 'M': '80ed99', 'm': '2f8a5c', 'R': 'ff2e63', 'r': '9a1c48', 'S': '7a5636',
 'F': 'ff9f43', 'x': '6b6580', 'y': '3a3548', 'T': 'ff6b6b', 't': '7a2f3d', 'e': '1f4f6e', 'v': '4a2a75', 'u': '235240',
}
PAL = {k: tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,) for k, h in C.items()}
img = Image.new('RGBA', (128, 116), (0, 0, 0, 0))

def px(x, y, c):
    img.putpixel((x, y), PAL[c] if c else (0, 0, 0, 0))

def rect(x, y, w, h, c):
    for j in range(h):
        for i in range(w):
            px(x + i, y + j, c)

def frame(x, y, w, h, c):
    rect(x, y, w, 1, c); rect(x, y + h - 1, w, 1, c); rect(x, y, 1, h, c); rect(x + w - 1, y, 1, h, c)

def cut(x, y, w, h, c=None):  # 네 모서리 1px 따기
    for i, j in ((0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)):
        px(x + i, y + j, c)

def stud(x, y):  # 3x3 금 못
    for i, j, c in ((1, 0, 'Y'), (0, 1, 'G'), (1, 1, 'G'), (2, 1, 'g'), (1, 2, 'g'), (0, 0, 'K'), (2, 0, 'K'), (0, 2, 'K'), (2, 2, 'K')):
        px(x + i, y + j, c)

# ---- 패널 (여백 7)
rect(0, 0, 24, 24, 'N'); frame(0, 0, 24, 24, 'K'); frame(1, 1, 22, 22, 'g'); rect(2, 1, 20, 1, 'G')
frame(2, 2, 20, 20, 'K'); frame(3, 3, 18, 18, 'p'); rect(3, 3, 18, 1, 'L'); cut(0, 0, 24, 24)
for sx, sy in ((1, 1), (20, 1), (1, 20), (20, 20)):
    stud(sx, sy)
# ---- 얇은 패널 (여백 4)
rect(24, 0, 16, 16, 'D'); frame(24, 0, 16, 16, 'K'); frame(25, 1, 14, 14, 'p'); rect(26, 1, 12, 1, 'L'); cut(24, 0, 16, 16)
# ---- 칸: 기본 / 선택 (여백 4)
for x, a, b in ((40, 'L', 'P'), (56, 'G', 'p')):
    rect(x, 0, 16, 16, 'N' if x == 40 else 'v'); frame(x, 0, 16, 16, 'K'); frame(x + 1, 1, 14, 14, a)
    rect(x + 1, 14, 14, 1, 'g' if x == 56 else 'p'); frame(x + 2, 2, 12, 12, 'K'); cut(x, 0, 16, 16)
    if x == 56:
        for i, j in ((1, 1), (14, 1)):
            px(x + i, j, 'Y')
# ---- 막대 틀 (여백 3)
rect(72, 0, 12, 10, 'D'); frame(72, 0, 12, 10, 'K'); frame(73, 1, 10, 8, 'g'); rect(74, 1, 8, 1, 'G'); frame(74, 2, 8, 6, 'K'); cut(72, 0, 12, 10)
# ---- 채움 띠 4x8: 밝음 1, 기본 3, 어두움 2 (위에서 6줄 사용)
for i, (a, b, c) in enumerate((('W', 'M', 'm'), ('W', 'T', 'r'), ('W', 'C', 'c'), ('Y', 'R', 'r'), ('l', 'x', 'y'))):
    for j, k in enumerate((a, b, b, b, c, c, c, c)):
        rect(84 + i * 4, j, 4, 1, k)

# ---- 버튼 16x20 (여백 좌우 5, 위 5, 아래 7): 아래 3px은 두께
def button(x, y, edge, top, body, lip, pressed=False, corner=None):
    d = 2 if pressed else 0
    if d:
        rect(x, y, 16, d, None)
    h = 20 - d
    rect(x, y + d, 16, h, 'K')
    lip_h = 1 if pressed else 3
    rect(x + 1, y + d + 1, 14, h - 2, lip)
    rect(x + 1, y + d + 1, 14, h - 2 - lip_h, edge)
    rect(x + 2, y + d + 2, 12, h - 4 - lip_h, body)
    rect(x + 2, y + d + 2, 12, 1, top)
    cut(x, y + d, 16, h)
    if corner:
        for i, j in ((1, 1), (14, 1), (1, h - 2 - lip_h), (14, h - 2 - lip_h)):
            px(x + i, y + d + j, corner)
button(0, 24, 'L', 'l', 'p', 'P')
button(16, 24, 'G', 'l', 'L', 'g', corner='Y')      # 강조 = 켜짐·선택
button(32, 24, 'L', 'P', 'P', 'P', pressed=True)
button(48, 24, 'y', 'y', 'N', 'N')
button(64, 24, 'G', 'O', 'o', 'g', corner='Y')
button(80, 24, 'Y', 'W', 'o', 'g', corner='W')
button(96, 24, 'G', 'q', 'q', 'g', pressed=True)
button(112, 24, 'g', 'y', 'P', 'P')

# ---- 카드 16x24 (여백 좌우 5, 위 17, 아래 5): 위 띠에 종류 이름
for i, (line, band) in enumerate((('O', 'v'), ('C', 'e'), ('M', 'u'), ('T', 't'))):
    for s in range(2):
        x = i * 32 + s * 16
        rect(x, 44, 16, 24, 'K')
        e = 'G' if s else line
        frame(x + 1, 45, 14, 22, e)
        rect(x + 2, 46, 12, 14, band)
        rect(x + 2, 60, 12, 1, 'G' if s else line)
        rect(x + 2, 61, 12, 5, 'P' if s else 'D')
        if s:
            frame(x + 2, 46, 12, 20, 'Y')
            rect(x + 1, 66, 14, 1, 'g')
        cut(x, 44, 16, 24)

# ---- 아이콘 12x12
ICONS = {
 'heart': """............
.KKK...KKK..
KMMMK.KMMMK.
KMWMMKMMMMK.
KMWMMMMMMMK.
KMMMMMMMMmK.
.KMMMMMMmK..
..KMMMMmK...
...KMMmK....
....KmK.....
.....K......
............""",
 'skull': """............
...KKKKKK...
..KWWWWWWK..
.KWWWWWWWlK.
.KWKKWKKWlK.
.KWKRWRKWlK.
.KWWWKWWWlK.
..KWWWWWlK..
...KWKWKK...
...KWKWlK...
....KKKK....
............""",
 'clock': """............
...KKKKK....
..KGGGGGK...
.KGWWWWWGK..
KGWWWKWWWGK.
KGWWWKWWWGK.
KGWWWKKKWgK.
KGWWWWWWWgK.
.KGWWWWWgK..
..KGggggK...
...KKKKK....
............""",
 'shard': """......K.....
.....KWK....
....KWCCK...
...KWCCCcK..
...KWCCCcK..
..KWCCCCcK..
..KWCCCccK..
...KCCccK...
...KCCccK...
....KccK....
.....KK.....
............""",
 'star': """.....KK.....
....KYYK....
....KYGK....
.KKKYYGGKKK.
KYYYYYGGGGgK
.KYYYYGGGgK.
..KYYYGGgK..
..KYYGGGgK..
.KYYGKKGggK.
.KYGK..KggK.
..KK....KK..
............""",
 'eye': """............
............
...KKKKKK...
.KKCCCCCCKK.
KCWWKooKWWCK
CWWKoOWoKWWC
CWWKooOoKWWC
KcWWKooKWWcK
.KKccccccKK.
...KKKKKK...
............
............""",
 'crown': """............
............
.K...KK...K.
KGK.KYYK.KGK
KYGKKYGKKYgK
KYGGYYGGYGgK
KYGGYYGGGGgK
.KYGRYGRGgK.
.KYYYYGGGgK.
.KggggggggK.
..KKKKKKKK..
............""",
 'book': """............
.KKKKK.KKKK.
KooooqKoooqK
KoWWWoqWWWoK
KoWllWqWllWK
KoWWWWqWWWWK
KoWllWqWllWK
KoWWWWqWWWWK
KqooooKooooK
.KgggKGKgggK
..KKK.K.KKK.
............""",
 'restart': """............
....KKKK.KK.
..KKYYYYKYK.
.KYYKKKYYYK.
.KYK..KYYYK.
KGK..KYYYYK.
KGK...KKKKK.
KGK.....KGK.
.KGK...KGGK.
.KggKKKGgK..
..KKggggK...
....KKKK....""",
 'gear': """....KKKK....
.KKKKllKKKK.
.KllKllKllK.
.KlllllllxK.
KKKllKKllKKK
KlllKDDKllxK
KlllKDDKlxxK
KKKllKKlxKKK
.KlllllxxxK.
.KlxKxxKxxK.
.KKKKxxKKKK.
....KKKK....""",
 'flask': """...KKKKKK...
...KSSSSK...
....KWlK....
....KWlK....
....KWlK....
...KW..lK...
..KWCCCClK..
.KWCCWCCClK.
.KCCCCCCCcK.
.KCCCCCcccK.
..KcccccccK.
...KKKKKKK..""",
 'phone': """..KKKKKKKK..
..KllllllK..
..KlKKKKxK..
..KlKooKxK..
..KlKoOKxK..
..KlKooKxK..
..KlKooKxK..
..KlKKKKxK..
..KllWWxxK..
..KlxxxxxK..
..KKKKKKKK..
............""",
 'monitor': """............
KKKKKKKKKKKK
KllllllllllK
KlKKKKKKKKxK
KlKoooOWoKxK
KlKooooOoKxK
KlKooooooKxK
KlKKKKKKKKxK
KxxxxxxxxxxK
KKKKKxxKKKKK
...KxxxxK...
...KKKKKK...""",
 'expand': """KKKKK..KKKKK
KYYYK..KYYYK
KYKKK..KKKYK
KYK......KYK
KKK......KKK
............
............
KKK......KKK
KGK......KGK
KGKKK..KKKGK
KGGGK..KGGGK
KKKKK..KKKKK""",
 'plus': """............
....KKKK....
....KYGK....
....KYGK....
.KKKKYGKKKK.
.KYYYYGGGGK.
.KGGGGGGggK.
.KKKKGgKKKK.
....KGgK....
....KGgK....
....KKKK....
............""",
 'pause': """............
.KKKK..KKKK.
.KYYK..KYYK.
.KYGK..KYGK.
.KYGK..KYGK.
.KYGK..KYGK.
.KYGK..KYGK.
.KYGK..KYGK.
.KYGK..KYGK.
.KggK..KggK.
.KKKK..KKKK.
............""",
 # ---- 변형자
 'split': """............
........KKK.
.......KMMMK
.....KKMMKMK
....KMMKKMMK
KKKKMMK..KK.
KMMMMK......
KKKKMMK..KK.
....KMMKKMMK
.....KKMMKMK
.......KMMMK
........KKK.""",
 'echo': """............
..KK..KK..KK
.KMK.KMK.KMK
.KMMKKMMKKMM
..KMMKKMMKKM
...KMMKKMMKK
...KMMKKMMKK
..KMMKKMMKKM
.KMMKKMMKKMM
.KmK.KmK.KmK
..KK..KK..KK
............""",
 'power': """.....KK.....
....KMMK....
...KMMMMK...
..KMMMMMMK..
.KMMMMMMMMK.
.KKKKMMKKKK.
....KMMK....
.KKKKMMKKKK.
.KmmmmmmmmK.
.KKKKKKKKKK.
............
............""",
 'enlarge': """KKKKK.......
KMMMK..KKKKK
KMMKK..KMMMK
KMKMK..KKMMK
KKKKMKKMKMMK
....KMMK.KKK
....KMMK....
KKKKMKKMKKK.
KMKMK..KMKMK
KMMKK..KKMMK
KMMMK..KMMMK
KKKKK..KKKKK""",
 'haste': """............
.KK...KK....
KMMK.KMMK...
.KMMKKMMMK..
..KMMKKMMMK.
...KMMKKMMMK
...KMMKKMMMK
..KMMKKMMMK.
.KMMKKMMMK..
KmmK.KmmK...
.KK...KK....
............""",
 'extend': """.KKKKKKKKKK.
.KMMMMMMMMK.
..KWWWWWWK..
..KMMMMMMK..
...KMMMMK...
....KMMK....
....KWMK....
...KWMWWK...
..KWWMWWWK..
..KMMMMMMK..
.KmmmmmmmmK.
.KKKKKKKKKK.""",
 'pierce': """....KK......
....KlK.....
....KlK.KK..
KKKKKlKKMMK.
KMMMMlMMMMMK
KMMMMlMMMMMK
KKKKKlKKMMK.
....KlK.KK..
....KlK.....
....KKK.....
............
............""",
 'bounce': """............
KK......KKK.
KMK....KMMMK
.KMK..KMMMMK
.KMK..KMKMMK
..KMKKMK.KK.
..KMKKMK....
...KMMK.....
...KMMK.....
KKKKKKKKKKKK
KllllllllxxK
KKKKKKKKKKKK""",
 'homing': """....KKKK....
..KKMMMMKK..
.KMMKMMKMMK.
.KMKKKKKKMK.
KMKKKMMKKKMK
KMMMKMMKMMMK
KMMMKMMKMMMK
KMKKKMMKKKMK
.KMKKKKKKMK.
.KMMKMMKMMK.
..KKMMMMKK..
....KKKK....""",
 'blood_pact': """.....KK.....
....KTTK....
....KTTK....
...KTTTTK...
..KTTTTTTK..
.KTTTTTTTTK.
.KTWTTTTTtK.
.KTWTTTTTtK.
.KTTTTTTttK.
..KTTTtttK..
...KKKKKK...
............""",
 # ---- 트리거
 'on_hit': """.....KK.....
.K..KYYK..K.
KTK.KYYK.KTK
.KTKKTTKKTK.
..KTTYYTTK..
KKKTYWWYTKKK
YYTYWWWWYTYY
KKKTYWWYTKKK
..KTTYYTTK..
.KTKKTTKKTK.
KTK.KYYK.KTK
.K..KYYK..K.""",
 'on_kill': """............
...KKKKKK...
..KTTTTTTK..
.KTTTTTTTtK.
.KTKKTKKTtK.
.KTKKTKKTtK.
.KTTTKTTTtK.
..KTTTTTtK..
...KTKTKK...
...KTKTtK...
....KKKK....
............""",
 'on_expire': """....KKK.....
...KxxxK....
....KKxK.KK.
...KxxK.KxK.
...KKK..KK..
.....KKK....
....KTTTK...
...KTYYTTK..
..KTYWWYTK..
..KTYWWYTK..
...KTYYTK...
....KKKK....""",
 'periodic': """...KKKKK....
..KTTTTTK...
.KTWWWWWTK..
KTWWWKWWWTK.
KTWWWKWWWTK.
KTWWWKKKWtK.
KTWWWWWWWtK.
.KTWWWWWtK..
..KTttttK.K.
...KKKKK.KTK
........KTTK
........KKKK""",
 # ---- 성장
 'magnet': """............
.KKKK..KKKK.
.KWWK..KWWK.
.KWWK..KWWK.
.KKKK..KKKK.
.KRTK..KRTK.
.KRTK..KRTK.
.KRTKKKKRTK.
.KRRTTTTRTK.
..KrRRRRrK..
...KKKKKK...
............""",
 'lock': """............
....KKKK....
...KllllK...
..KlKKKKlK..
..KlK..KlK..
.KKKKKKKKKK.
.KYGGGGGGgK.
.KGGGKKGGgK.
.KGGGKKGGgK.
.KGGGGGGggK.
.KKKKKKKKKK.
............""",
}
for n, (name, art) in enumerate(ICONS.items()):
    rows = art.split('\n')
    assert len(rows) == 12 and all(len(r) == 12 for r in rows), (name, [len(r) for r in rows])
    for j, r in enumerate(rows):
        for i, ch in enumerate(r):
            if ch != '.':
                px(n % 10 * 12 + i, 68 + n // 10 * 12 + j, ch)

here = os.path.dirname(os.path.abspath(__file__))
out = os.path.join(here, '..', '..', 'assets', 'sprites', 'ui', 'ui.png')
used = sorted({p[1] for p in img.getcolors(65536)})
q = Image.new('P', img.size)
q.putpalette([v for c in used for v in c[:3]])
q.putdata([used.index(img.getpixel((x, y))) for y in range(img.height) for x in range(img.width)])
q.save(out, optimize=True, transparency=bytes(c[3] for c in used))
print(os.path.getsize(out), 'bytes', len(used), 'colors')
print('ICONS :=', list(ICONS))
