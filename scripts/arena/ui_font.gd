# ui_font.gd
# 한글 도트 폰트 Galmuri (OFL, assets/fonts/OFL.txt). 웹·모바일·PC 모두 같은 글자가 나온다.
#   galmuri9  : 10px (20 = 2배)   본문·설명
#   galmuri11 : 12px (24 = 2배)   제목·버튼
#   galmuri7  : 8px (16 = 2배)    숫자·영문만 (피해 숫자)
# 도트 폰트는 제 크기의 정수배에서만 또렷하므로 글자 크기는 8·10·12·16·20·24만 쓴다.
# 파일은 한글 2,350자(KS X 1001) + 영문·기호만 남긴 것. 없는 글자는 OS 한글 폰트로 대신 그린다 (웹 제외).
class_name UiFont
extends RefCounted

static var F7: FontFile = preload("res://assets/fonts/galmuri7.woff")
static var F9: FontFile = preload("res://assets/fonts/galmuri9.woff")
static var F11: FontFile = preload("res://assets/fonts/galmuri11.woff")
const SYSTEM_NAMES := ["Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans CJK KR", "Noto Sans KR", "NanumGothic", "sans-serif"]

static func apply() -> void:
	if F11.fallbacks.is_empty():
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(SYSTEM_NAMES)
		var fb: Array[Font] = [sf]
		F9.fallbacks = fb
		F11.fallbacks = fb
		var fb7: Array[Font] = [F9]
		F7.fallbacks = fb7
	ThemeDB.fallback_font = F11
	ThemeDB.fallback_font_size = 12

static func at(font_size: int) -> FontFile:
	if font_size == 8 or font_size == 16:
		return F7
	return F9 if font_size == 10 or font_size == 20 else F11
