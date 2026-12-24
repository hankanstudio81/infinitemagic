# upgrade_screen.gd
# 탑 화면에서 여는 업그레이드 화면: 칸 8개(누르면 고르기) + 아래쪽 설명과 [내리기] [올리기].
# 내리면 쓴 별가루를 전부 돌려받으므로 확인 창은 없다. 바꿀 때마다 바로 저장한다.
# 노드는 처음 한 번만 만들고, 고르거나 사고팔 때만 글자를 바꾼다. PC 키: 방향키 고르기, +/- 올리기·내리기
class_name UpgradeScreen
extends VBoxContainer

signal changed

class Cell:
	var button: Button
	var level: Label
	var effect: Label

var progress: Progress
var selected := 0

var _cells: Array[Cell] = []
var _grid: GridContainer
var _dust: Label
var _name: Label
var _desc: Label
var _up: Button
var _down: Button

func _ready() -> void:
	add_theme_constant_override("separation", 6)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 5)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(head)
	var title := _label(head, 20, UiTheme.GOLD)
	title.text = "업그레이드"
	var gap := Control.new()
	gap.custom_minimum_size.x = 6
	head.add_child(gap)
	head.add_child(_icon("star", 12))
	_dust = _label(head, 12, UiTheme.GOLD)
	_dust.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	_grid = GridContainer.new()
	_grid.add_theme_constant_override("h_separation", 5)
	_grid.add_theme_constant_override("v_separation", 5)
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_grid)
	for i in range(Upgrades.DEFS.size()):
		_cells.append(_make_cell(i))

	var detail := PanelContainer.new()
	detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(detail)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail.add_child(row)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)
	_name = _label(info, 12, UiTheme.TEXT)
	_desc = _label(info, 10, UiTheme.MUTED)
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc.custom_minimum_size.y = 26 # 두 줄 자리를 잡아 두어 고를 때 높이가 흔들리지 않게
	_down = _button(row, lower)
	_up = _button(row, raise)
	_up.theme_type_variation = "PrimaryButton"

func _label(parent: Control, font_size: int, color: Color) -> Label:
	var l := Label.new()
	UiTheme.text(l, font_size, color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _icon(icon_name: String, px: int) -> TextureRect:
	var t := TextureRect.new()
	t.texture = UiTheme.icon(icon_name)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.custom_minimum_size = Vector2(px, px)
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return t

func _button(parent: Control, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(72, 44)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _make_cell(i: int) -> Cell:
	var d := Upgrades.DEFS[i]
	var c := Cell.new()
	c.button = Button.new()
	c.button.focus_mode = Control.FOCUS_NONE
	c.button.pressed.connect(select.bind(i))
	_grid.add_child(c.button)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.button.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 7)
	row.add_child(_icon(d["icon"], 24))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 1)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(col)
	_label(col, 12, UiTheme.TEXT).text = d["name"]
	c.effect = _label(col, 10, UiTheme.MUTED)
	c.level = _label(row, 12, UiTheme.MUTED)
	c.level.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return c

# ---------------------------------------------------------------- 열기 / 갱신
func open(p: Progress) -> void:
	progress = p
	refresh()

# portrait: 2열 4줄 / 가로: 4열 2줄
func layout(width: float, portrait: bool) -> void:
	var cols := 2 if portrait else 4
	_grid.columns = cols
	var w := floorf((width - 5.0 * (cols - 1)) / cols)
	for c in _cells:
		c.button.custom_minimum_size = Vector2(w, 50)

func select(i: int) -> void:
	selected = clampi(i, 0, _cells.size() - 1)
	refresh()

func raise() -> void:
	if progress.buy_upgrade(Upgrades.DEFS[selected]["id"]):
		refresh()
		changed.emit()

func lower() -> void:
	if progress.refund_upgrade(Upgrades.DEFS[selected]["id"]):
		refresh()
		changed.emit()

func refresh() -> void:
	_dust.text = str(progress.stardust)
	for i in range(_cells.size()):
		var d := Upgrades.DEFS[i]
		var lv := progress.upgrade_level(d["id"])
		var c := _cells[i]
		var full: bool = lv >= (d["costs"] as Array).size()
		c.level.text = "%d/%d" % [lv, (d["costs"] as Array).size()]
		c.level.add_theme_color_override("font_color", UiTheme.GOLD if full else UiTheme.MUTED)
		c.effect.text = Upgrades.effect_text(d, lv) if lv > 0 else "없음"
		var style := UiTheme.slot(i == selected)
		for state: String in ["normal", "hover", "pressed"]:
			c.button.add_theme_stylebox_override(state, style)
	var sel := Upgrades.DEFS[selected]
	var id: String = sel["id"]
	var level := progress.upgrade_level(id)
	var cost := progress.upgrade_cost(id)
	_name.text = str(sel["name"]) if cost < 0 else "%s  다음: %s" % [sel["name"], Upgrades.effect_text(sel, level + 1)]
	_desc.text = sel["desc"]
	_up.text = "최대" if cost < 0 else "올리기\n%d" % cost
	_up.disabled = cost < 0 or cost > progress.stardust
	_down.text = "내리기" if level == 0 else "내리기\n+%d" % int(sel["costs"][level - 1])
	_down.disabled = level == 0

func handle_key(code: Key) -> void:
	match code:
		KEY_LEFT: select(selected - 1)
		KEY_RIGHT: select(selected + 1)
		KEY_UP: select(selected - _grid.columns)
		KEY_DOWN: select(selected + _grid.columns)
		KEY_EQUAL, KEY_KP_ADD: raise()
		KEY_MINUS, KEY_KP_SUBTRACT: lower()
