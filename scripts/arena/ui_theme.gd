# ui_theme.gd
# 게임 UI 모양을 한곳에서 정한다: 석판 + 금장식 + 보주 (주인공 팔레트, 스타일 가이드 3장).
#   get_theme()  : UI 루트에 한 번 걸면 아래 버튼·패널·글자에 모두 적용된다
#   panel()/card() 등 : 칸별 StyleBox. 처음 한 번만 만들어 재사용한다
#   icon()       : 12x12 아이콘 (AtlasTexture)
# 그림은 시트 한 장(assets/sprites/ui/ui.png)이라 그리기가 묶인다. 칸 좌표는 art/ui/ui_sheet.py와 같아야 한다.
class_name UiTheme
extends RefCounted

const SHEET: Texture2D = preload("res://assets/sprites/ui/ui.png")

const GOLD := Color("ffd98a")
const TEXT := Color("f6f0ff")
const MUTED := Color("b3a6d6")
const CYAN := Color("5ce1e6")
const DANGER := Color("ff6b6b")
const INK := Color("140c22")
const DIM_BG := Color(0.035, 0.02, 0.08, 0.9)

# 막대 채움 띠 (시트 x 84부터 4px 간격)
enum Fill { HP, HP_LOW, XP, BOSS, GRAY }

const ICONS: Array[String] = ["heart", "skull", "clock", "shard", "star", "eye", "crown", "book", "restart", "gear",
	"flask", "phone", "monitor", "expand", "plus", "pause", "split", "echo", "power", "enlarge",
	"haste", "extend", "pierce", "bounce", "homing", "blood_pact", "on_hit", "on_kill", "on_expire", "periodic",
	"magnet", "lock"]
const ICON_SIZE := 12
const ICON_Y := 68
const CARD_ORDER := {"form": 0, "element": 1, "modifier": 2, "trigger": 3}

static var _theme: Theme
static var _styles: Dictionary = {}
static var _icons: Dictionary = {}

static func get_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = UiFont.at(12)
	t.default_font_size = 12
	t.set_stylebox("panel", "PanelContainer", panel())
	t.set_font("normal_font", "RichTextLabel", UiFont.at(10))
	t.set_font_size("normal_font_size", "RichTextLabel", 10)
	t.set_stylebox("panel", "TooltipPanel", thin())
	_button_type(t, "Button", 0, 6, 4)
	_button_type(t, "PrimaryButton", 64, 6, 4)
	_button_type(t, "IconButton", 0, 8, 7) # 40x40 버튼에 아이콘이 정확히 2배(24x24)로 들어간다
	for v: String in ["PrimaryButton", "IconButton"]:
		t.set_type_variation(v, "Button")
	_theme = t
	return t

static func _button_type(t: Theme, type: String, x: int, mx: int, my: int) -> void:
	var on := x + 16
	t.set_stylebox("normal", type, _btn(x, mx, my))
	t.set_stylebox("hover", type, _btn(x if x == 0 else on, mx, my))
	t.set_stylebox("pressed", type, _btn(x + 32, mx, my))
	t.set_stylebox("hover_pressed", type, _btn(x + 32, mx, my))
	t.set_stylebox("disabled", type, _btn(x + 48, mx, my))
	t.set_stylebox("focus", type, StyleBoxEmpty.new())
	t.set_color("font_color", type, TEXT)
	t.set_color("font_hover_color", type, GOLD)
	t.set_color("font_pressed_color", type, GOLD)
	t.set_color("font_hover_pressed_color", type, GOLD)
	t.set_color("font_disabled_color", type, Color("6b6580"))
	t.set_color("icon_disabled_color", type, Color(1, 1, 1, 0.35))

# 버튼 아래 3px은 두께라서 글자를 1.5px 위로 올린다 (아래 안쪽 여백 +3)
static func _btn(x: int, mx: int, my: int) -> StyleBoxTexture:
	return _style(Rect2(x, 24, 16, 20), Vector4(5, 5, 5, 7), Vector4(mx, my, mx, my + 3))

# region: 시트 칸, edge: 늘리지 않는 테두리(왼,위,오른,아래), pad: 안쪽 여백
static func _style(region: Rect2, edge: Vector4, pad: Vector4) -> StyleBoxTexture:
	var key := [region, pad]
	if _styles.has(key):
		return _styles[key]
	var s := StyleBoxTexture.new()
	s.texture = SHEET
	s.region_rect = region
	s.texture_margin_left = edge.x
	s.texture_margin_top = edge.y
	s.texture_margin_right = edge.z
	s.texture_margin_bottom = edge.w
	s.content_margin_left = pad.x
	s.content_margin_top = pad.y
	s.content_margin_right = pad.z
	s.content_margin_bottom = pad.w
	_styles[key] = s
	return s

static func panel() -> StyleBoxTexture:
	return _style(Rect2(0, 0, 24, 24), Vector4(7, 7, 7, 7), Vector4(9, 7, 9, 8))

static func thin() -> StyleBoxTexture:
	return _style(Rect2(24, 0, 16, 16), Vector4(4, 4, 4, 4), Vector4(6, 4, 6, 5))

static func slot(selected := false) -> StyleBoxTexture:
	return _style(Rect2(56 if selected else 40, 0, 16, 16), Vector4(4, 4, 4, 4), Vector4(4, 4, 4, 4))

static func bar_frame() -> StyleBoxTexture:
	return _style(Rect2(72, 0, 12, 10), Vector4(3, 3, 3, 3), Vector4(3, 3, 3, 3))

# 켜짐/꺼짐이 있는 버튼 (실험실 원소·형태)
static func toggle(on: bool) -> StyleBoxTexture:
	return _btn(16 if on else 0, 3, 4)

static func card(type: String, picked: bool) -> StyleBoxTexture:
	var i: int = CARD_ORDER.get(type, 0)
	return _style(Rect2(i * 32 + (16 if picked else 0), 44, 16, 24), Vector4(4, 17, 4, 5), Vector4(5, 3, 5, 5))

static func icon(name: String) -> AtlasTexture:
	if _icons.has(name):
		return _icons[name]
	var a := AtlasTexture.new()
	a.atlas = SHEET
	a.region = icon_region(name)
	_icons[name] = a
	return a

static func icon_region(name: String) -> Rect2:
	var i := ICONS.find(name)
	@warning_ignore("integer_division")
	return Rect2(i % 10 * ICON_SIZE, ICON_Y + i / 10 * ICON_SIZE, ICON_SIZE, ICON_SIZE)

# 글자 크기는 도트 폰트가 깨지지 않는 10 / 12 / 20 / 24만 쓴다
static func text(c: Control, font_size: int, color: Color, outline := false) -> void:
	c.add_theme_font_override("font", UiFont.at(font_size))
	c.add_theme_font_size_override("font_size", font_size)
	c.add_theme_color_override("font_color", color)
	if outline:
		c.add_theme_color_override("font_outline_color", INK)
		c.add_theme_constant_override("outline_size", 2)

static func icon_button(name: String, tip: String) -> Button:
	var b := Button.new()
	b.theme_type_variation = "IconButton"
	b.icon = icon(name)
	b.expand_icon = true
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(40, 40) # 모바일 최소 터치 크기
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	return b

# 막대 하나 (틀 + 채움). _draw 안에서 부른다
static func draw_bar(c: CanvasItem, r: Rect2, ratio: float, fill: Fill) -> void:
	bar_frame().draw(c.get_canvas_item(), r)
	var w := roundf((r.size.x - 6.0) * clampf(ratio, 0.0, 1.0))
	if w > 0.0:
		c.draw_texture_rect_region(SHEET, Rect2(r.position.x + 3.0, r.position.y + 3.0, w, r.size.y - 6.0),
			Rect2(85 + fill * 4, 0, 2, 8 if r.size.y >= 14.0 else 6))
