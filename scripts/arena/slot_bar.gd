# slot_bar.gd
# 장착 주문 칸 (오른쪽 아래). 칸마다 주문 그림, 쿨다운 가림막, ★, PC에서는 숫자 키를 보여준다.
# 노드 하나의 _draw()로 그리고, 가림막 높이가 1px 이상 바뀔 때만 다시 그린다.
# 칸을 누르면 slot_tapped → 켜기/끄기.
class_name SlotBar
extends Control

signal slot_tapped(index: int)

const CELL := 40.0 # 모바일 최소 터치 크기
const GAP := 4.0
const MARGIN := 6.0
const PAD := 4.0
const INNER := CELL - PAD * 2.0
const SHADE := Color(0.05, 0.03, 0.1, 0.72)
const OFF_TINT := Color(0.4, 0.4, 0.45, 0.7)
const KEYS: Array[String] = ["1", "2", "3", "4"]

var show_keys := false: # PC 모드: 칸 왼쪽 위에 숫자 키
	set(v):
		show_keys = v
		queue_redraw()

var _tex: Array[Texture2D] = []
var _stars := PackedStringArray()
var _enabled := PackedByteArray()
var _shade := PackedInt32Array() # 남은 쿨다운 가림막 높이 (px)

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)

# 주문이 바뀌었을 때만
func set_slots(slots: Array[SpellRuntime.Slot]) -> void:
	_tex.clear()
	_stars.clear()
	_enabled.clear()
	_shade.resize(slots.size())
	_shade.fill(0)
	for s in slots:
		_tex.append(PixelEffectGenerator.get_or_bake(s.spell, 32))
		var star := int(s.spell.get("star", 0))
		_stars.append("★%d" % star if star > 0 else "")
		_enabled.append(1 if s.enabled else 0)
	custom_minimum_size = Vector2(maxf(0.0, slots.size() * (CELL + GAP) - GAP), CELL)
	offset_right = -MARGIN # 오른쪽 아래에 붙인다
	offset_bottom = -MARGIN
	offset_left = -MARGIN - custom_minimum_size.x
	offset_top = -MARGIN - CELL
	queue_redraw()

func update_cooldowns(slots: Array[SpellRuntime.Slot]) -> void:
	for i in range(mini(slots.size(), _shade.size())):
		var s := slots[i]
		var px := ceili(clampf(s.cd / maxf(0.01, float(s.spell["cooldown"])), 0.0, 1.0) * INNER)
		if px != _shade[i]:
			_shade[i] = px
			if _enabled[i]:
				queue_redraw()

func _draw() -> void:
	var ci := get_canvas_item()
	for i in range(_tex.size()):
		var x := i * (CELL + GAP)
		var on := _enabled[i] == 1
		UiTheme.slot().draw(ci, Rect2(x, 0, CELL, CELL))
		draw_texture(_tex[i], Vector2(x + PAD, PAD), Color.WHITE if on else OFF_TINT)
		if not on:
			draw_line(Vector2(x + 9, CELL - 9), Vector2(x + CELL - 9, 9), UiTheme.DANGER, 2.0)
		elif _shade[i] > 0:
			draw_rect(Rect2(x + PAD, PAD, INNER, _shade[i]), SHADE)
		if show_keys and i < KEYS.size():
			_text(UiFont.F7, Vector2(x + 5, 13), KEYS[i], 8, UiTheme.MUTED)
		if _stars[i] != "":
			_text(UiFont.F9, Vector2(x + 16, CELL - 5), _stars[i], 10, UiTheme.GOLD)

func _text(font: Font, at: Vector2, s: String, fs: int, c: Color) -> void:
	draw_string_outline(font, at, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 2, UiTheme.INK)
	draw_string(font, at, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)

func _gui_input(ev: InputEvent) -> void:
	var mb := ev as InputEventMouseButton
	if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		var i := int(mb.position.x / (CELL + GAP))
		if i >= 0 and i < _tex.size():
			slot_tapped.emit(i)
			accept_event()
