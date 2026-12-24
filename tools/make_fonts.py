# UI 도트 폰트 만들기: Galmuri 원본 ttf에서 쓰는 글자만 남긴 woff를 assets/fonts/에 만든다.
# 준비: pip install fonttools zopfli / npm pack galmuri (OFL-1.1, https://github.com/quiple/galmuri)
# 실행: python tools/make_fonts.py <galmuri/dist 폴더>
# (Godot 4.7은 woff2로 만든 파일을 읽지 못해 woff를 쓴다)
import os, subprocess, sys

src = sys.argv[1]
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'fonts')
ascii_ = ''.join(map(chr, range(32, 127)))
hangul = ''.join(bytes([a, b]).decode('euc-kr') for a in range(0xB0, 0xC9) for b in range(0xA1, 0xFF))  # KS X 1001 2,350자
symbols = '★☆◆◇●○■□▶◀▲▼→←↑↓·…×÷±°①②③④⑤⑥⑦⑧⑨–—‘’“”「」『』~《》〈〉ㄱㄴㄷㄹㅁㅂㅅㅇㅈㅊㅋㅌㅍㅎㅏㅑㅓㅕㅗㅛㅜㅠㅡㅣ'
for name, text in (('7', ascii_ + '×'), ('9', ascii_ + symbols + hangul), ('11', ascii_ + symbols + hangul)):
    dst = os.path.join(out, 'galmuri%s.woff' % name)
    subprocess.check_call(['pyftsubset', os.path.join(src, 'Galmuri%s.ttf' % name), '--text=' + text,
        '--layout-features=', '--flavor=woff', '--with-zopfli', '--output-file=' + dst])
    print(dst, os.path.getsize(dst))
