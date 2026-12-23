# spell_lab_ui.gd
# 마법 실험실 하단 조합 패널. 원소·형태·변형자/트리거·숙련(★)을 직접 골라 레시피를 만든다.
# 바뀔 때마다 recipe_changed를 보내고, 아레나는 그 레시피 하나만 자동 시전한다.
#
#   [이름 / 수치 / 특성·태그 / 피해 측정]
#   [원소 6] [형태 6]            원소는 최대 2개(누른 순서 = 주/보조), 형태는 1개
#   [변형자 10 + 트리거 4]        누르면 맨 뒤에 추가 (트리거 오른쪽 전체가 하위 주문 = 조합 규칙 그대로)
#   [현재 변형자 줄]              칩을 누르면 빠진다
#   [★원소 -/+] [★형태 -/+] [몬스터 ▶] [비우기] [나가기]
#
# 노드는 처음 한 번만 만들고, 조합이 바뀔 때만 텍스트를 갱신한다 (매 프레임 갱신은 DPS 줄만, 0.25초마다).
class_name SpellLabUI
extends Control

signal recipe_changed(recipe: Dictionary)
signal dummy_next
signal exit_pressed

const E := SpellCompiler.Element
const F := SpellCompiler.Form
const MOD_IDS := ["split", "echo", "power", "enlarge", "haste", "extend", "pierce", "bounce", "homing", "blood_pact",
	"on_hit", "on_kill", "on_expire", "periodic"]
const MOD_SHORT := {"split": "분열", "echo": "메아리", "power": "강화", "enlarge": "확대", "haste": "가속", "extend": "연장",
	"pierce": "관통", "bounce": "튕김", "homing": "유도", "blood_pact": "피의계약",
	"on_hit": "적중시", "on_kill": "처치시", "on_expire": "소멸시", "periodic": "매초"}
const TRIGGER_IDS := ["on_hit", "on_kill", "on_expire", "periodic"]
const EL_COLOR := Color("5ce1e6")
const FORM_COLOR := Color("c77dff")
const MOD_COLOR := Color("80ed99")
const TRIG_COLOR := Color("ff6b6b")
const GOLD := Color(1.0, 0.85, 0.3)

var elements: Array[int] = [E.FIRE]
var form := F.ARROW
var mods: Array[String] = []
var el_rank := 0
var form_rank := 0
var dummy_name := ""

var _mobile := true
var _panel: PanelContainer
var _col: VBoxContainer
var _name: Label
var _stats: Label
var _tags: RichTextLabel
var _dps: Label
var _base_grid: GridContainer
var _mod_grid: GridContainer
var _chain: HFlowContainer
var _ctrl: HFlowContainer
var _el_btns: Array[Button] = []
var _form_btns: Array[Button] = []
var _mod_btns: Array[Button] = []
var _chain_btns: Array[Button] = []
var _star_label: Label
var _dummy_btn: Button
var _hint := ""

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.03, 0.1, 0.88)
	sb.border_color = Color(1, 1, 1, 0.2)
	sb.border_width_top = 1
	sb.set_content_margin_all(5)
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 4)
	_panel.add_child(_col)

	var head := HBoxContainer.new()
	_col.add_child(head)
	_name = _label(12, GOLD)
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.clip_text = true
	head.add_child(_name)
	_dps = _label(11, Color("7fdbff"))
	head.add_child(_dps)
	_stats = _label(9, Color("fff3b0"))
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_col.add_child(_stats)
	_tags = RichTextLabel.new()
	_tags.bbcode_enabled = true
	_tags.fit_content = true
	_tags.scroll_active = false
	_tags.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tags.add_theme_font_size_override("normal_font_size", 9)
	_col.add_child(_tags)

	_base_grid = _grid()
	for e in range(6):
		var b := _button(CardDeck.ELEMENT_NAMES[e], EL_COLOR)
		b.pressed.connect(toggle_element.bind(e))
		_base_grid.add_child(b)
		_el_btns.append(b)
	for f in range(6):
		var b := _button(CardDeck.FORM_NAMES[f], FORM_COLOR)
		b.pressed.connect(set_form.bind(f))
		_base_grid.add_child(b)
		_form_btns.append(b)
	_mod_grid = _grid()
	for id in MOD_IDS:
		var b := _button(MOD_SHORT[id], TRIG_COLOR if TRIGGER_IDS.has(id) else MOD_COLOR)
		b.pressed.connect(add_mod.bind(id))
		b.tooltip_text = (CardDeck.TRIGGER_INFO[id] if TRIGGER_IDS.has(id) else CardDeck.MOD_INFO[id])[1]
		_mod_grid.add_child(b)
		_mod_btns.append(b)

	_chain = HFlowContainer.new()
	_chain.add_theme_constant_override("h_separation", 3)
	_chain.add_theme_constant_override("v_separation", 3)
	_chain.custom_minimum_size.y = 0
	_col.add_child(_chain)
	for i in range(CardDeck.MAX_MODS):
		var b := _button("", Color.WHITE)
		b.custom_minimum_size = Vector2(0, 40)
		b.pressed.connect(remove_mod.bind(i))
		_chain.add_child(b)
		_chain_btns.append(b)

	_ctrl = HFlowContainer.new() # 모바일 폭(360)에서 넘치면 다음 줄로
	_ctrl.add_theme_constant_override("h_separation", 3)
	_ctrl.add_theme_constant_override("v_separation", 3)
	_col.add_child(_ctrl)
	_ctrl.add_child(_small_btn("원소★-", func(): set_ranks(el_rank - 1, form_rank)))
	_ctrl.add_child(_small_btn("원소★+", func(): set_ranks(el_rank + 1, form_rank)))
	_star_label = _label(11, GOLD)
	_star_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_ctrl.add_child(_star_label)
	_ctrl.add_child(_small_btn("형태★-", func(): set_ranks(el_rank, form_rank - 1)))
	_ctrl.add_child(_small_btn("형태★+", func(): set_ranks(el_rank, form_rank + 1)))
	_dummy_btn = _small_btn("몬스터", func(): dummy_next.emit())
	_dummy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ctrl.add_child(_dummy_btn)
	_ctrl.add_child(_small_btn("비우기", clear_mods))
	_ctrl.add_child(_small_btn("나가기", func(): exit_pressed.emit()))

# ---------------------------------------------------------------- 위젯
func _label(fs: int, c: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", c)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 2)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _grid() -> GridContainer:
	var g := GridContainer.new()
	g.add_theme_constant_override("h_separation", 3)
	g.add_theme_constant_override("v_separation", 3)
	_col.add_child(g)
	return g

func _button(text: String, accent: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.clip_text = true
	b.custom_minimum_size = Vector2(0, 40) # 모바일 최소 터치 높이
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 10)
	b.add_theme_color_override("font_color", accent.lerp(Color.WHITE, 0.35))
	return b

func _small_btn(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(40, 40)
	b.add_theme_font_size_override("font_size", 9)
	b.pressed.connect(cb)
	return b

# ---------------------------------------------------------------- 열기 / 배치
func open(mobile: bool) -> void:
	_mobile = mobile
	visible = true
	layout()
	_emit()

func close() -> void:
	visible = false

# 모바일(세로): 원소/형태 6열 2줄, 변형자 7열 2줄 / PC(가로 640x360): 12열 1줄, 14열 1줄로 높이를 줄인다
func layout() -> void:
	_base_grid.columns = 6 if _mobile else 12
	_mod_grid.columns = 7 if _mobile else 14
	var h := 40 if _mobile else 32
	for b in _el_btns + _form_btns + _mod_btns:
		b.custom_minimum_size.y = h
	_stats.visible = true

func panel_height() -> float:
	return _panel.size.y if visible else 0.0

# ---------------------------------------------------------------- 조합 편집
func toggle_element(e: int) -> void:
	if elements.has(e):
		if elements.size() > 1:
			elements.erase(e)
	else:
		if elements.size() >= SpellCompiler.MAX_ELEMENTS:
			elements.remove_at(1) # 보조 원소 교체
		elements.append(e)
	_emit()

func set_form(f: int) -> void:
	form = f
	_emit()

func add_mod(id: String) -> void:
	if mods.size() >= CardDeck.MAX_MODS:
		_hint = "변형자는 최대 %d개" % CardDeck.MAX_MODS
	elif TRIGGER_IDS.has(id) and _trigger_count() >= CardDeck.MAX_TRIGGERS:
		_hint = "트리거는 최대 %d개" % CardDeck.MAX_TRIGGERS
	else:
		mods.append(id)
		_hint = ""
	_emit()

func remove_mod(i: int) -> void:
	if i < mods.size():
		mods.remove_at(i)
	_hint = ""
	_emit()

func clear_mods() -> void:
	mods.clear()
	el_rank = 0
	form_rank = 0
	_hint = ""
	_emit()

func set_ranks(er: int, fr: int) -> void:
	er = maxi(er, 0)
	fr = maxi(fr, 0)
	if er + fr > SpellCompiler.MAX_STAR:
		_hint = "숙련도는 ★%d이 최대" % SpellCompiler.MAX_STAR
		_emit()
		return
	el_rank = er
	form_rank = fr
	_hint = ""
	_emit()

func _trigger_count() -> int:
	var n := 0
	for m in mods:
		if TRIGGER_IDS.has(m):
			n += 1
	return n

# 트리거는 sub_recipe 없이 넣는다 → 컴파일러가 '트리거 오른쪽 슬롯 전체 = 부모 원소·형태의 하위 주문'으로 묶는다
func build_recipe() -> Dictionary:
	var out_mods: Array = []
	for m in mods:
		out_mods.append(SpellPresets.mod(m))
	var els: Array = []
	els.assign(elements)
	return {"elements": els, "form": form, "modifiers": out_mods, "el_rank": el_rank, "form_rank": form_rank}

func set_recipe(r: Dictionary) -> void:
	elements.assign(r.get("elements", [E.FIRE]))
	form = int(r.get("form", F.ARROW))
	mods.clear()
	for m in r.get("modifiers", []):
		mods.append(str(m.get("id", "")))
	el_rank = int(r.get("el_rank", 0))
	form_rank = int(r.get("form_rank", 0))
	_emit()

func _emit() -> void:
	var r := build_recipe()
	_refresh(SpellCompiler.compile(r))
	recipe_changed.emit(r)

# ---------------------------------------------------------------- 표시 (조합이 바뀔 때만)
func _refresh(sp: Dictionary) -> void:
	_name.text = CardDeck.auto_name(sp)
	var lines := CardDeck.preview_lines({}, sp)
	_stats.text = "  ".join(lines) if not _mobile else "\n".join(lines.slice(0, 3)) + ("\n" + "  ".join(lines.slice(3)) if lines.size() > 3 else "")
	var tags := CardDeck.preview_tags({}, sp, build_recipe())
	var tag_txt := ""
	for t in tags:
		tag_txt += " [color=#ff9f43]%s[/color]" % CardDeck.tag_name(str(t))
	if _hint != "":
		tag_txt += "  [color=#ff6b6b]%s[/color]" % _hint
	_tags.text = "[color=#b8b0d0]%s[/color]%s" % [CardDeck.trait_text(sp), tag_txt]
	for e in range(6):
		var on := elements.has(e)
		_el_btns[e].text = CardDeck.ELEMENT_NAMES[e] + ("①" if on and elements[0] == e else ("②" if on else ""))
		_el_btns[e].modulate = Color.WHITE if on else Color(1, 1, 1, 0.55)
	for f in range(6):
		_form_btns[f].modulate = Color.WHITE if f == form else Color(1, 1, 1, 0.55)
	for i in range(_chain_btns.size()):
		var b := _chain_btns[i]
		b.visible = i < mods.size()
		if b.visible:
			var id := mods[i]
			b.text = "%d %s ×" % [i + 1, MOD_SHORT[id]]
			b.add_theme_color_override("font_color", (TRIG_COLOR if TRIGGER_IDS.has(id) else MOD_COLOR).lerp(Color.WHITE, 0.35))
	_star_label.text = " 원소★%d 형태★%d " % [el_rank, form_rank]
	_dummy_btn.text = "몬스터: " + dummy_name

func set_dummy_name(n: String) -> void:
	dummy_name = n
	_dummy_btn.text = "몬스터: " + n

func set_dps(dps: float, total: float) -> void:
	_dps.text = "DPS %d  누적 %d" % [int(dps), int(total)]
