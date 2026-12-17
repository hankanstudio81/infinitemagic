# ui_font.gd
# 한글 표시용 폰트 선택.
#  1) res://assets/fonts/ 에 한글 폰트 파일(.ttf/.otf/.woff2)이 있으면 그것을 기본 폰트로 쓴다 → 웹(itch.io)에서도 보인다.
#     (재배포 가능한 OFL 폰트만 넣는다. 예: Galmuri, Noto Sans KR)
#  2) 없으면 OS 한글 폰트를 SystemFont로 찾는다 → Windows/macOS/Android/Linux 실행·에디터에서 보인다.
#     웹에서는 시스템 폰트를 쓸 수 없으므로 1)이 필요하다.
class_name UiFont
extends RefCounted

const FONT_DIR := "res://assets/fonts/"
const SYSTEM_NAMES := ["Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans CJK KR", "Noto Sans KR", "NanumGothic", "sans-serif"]

static var source := "" # 어떤 폰트를 골랐는지 (디버그/테스트용)

static func apply() -> void:
	var f := _bundled()
	if f:
		source = "bundled"
	else:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(SYSTEM_NAMES)
		sf.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
		sf.hinting = TextServer.HINTING_LIGHT
		f = sf
		source = "system"
	ThemeDB.fallback_font = f

static func _bundled() -> Font:
	var dir := DirAccess.open(FONT_DIR)
	if dir == null:
		return null
	for file in dir.get_files():
		var ext := file.get_extension().to_lower()
		if ext in ["ttf", "otf", "woff", "woff2"]:
			var res := load(FONT_DIR + file)
			if res is Font:
				return res
	return null
