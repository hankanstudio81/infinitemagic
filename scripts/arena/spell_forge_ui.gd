# spell_forge_ui.gd
# 레벨업 '미니 조합 작업대'. 전투가 멈춘 동안(PROCESS_MODE_ALWAYS) 열린다.
#
#   [대상 슬롯 줄]  기존 주문 1~4 / +NEW (빈 슬롯에 새 주문 제작)
#   [미리보기]      현재 → 합성 결과 텍스처, 자동 이름, 피해/횟수/시전 간격, 반응·위험 태그 (카드를 올릴 때마다 즉시 재계산)
#   [재료 트레이]   카드 3~5장. 탭/클릭으로 올리기·내리기, 최대 3장 (PICKED X / 3)
#   [조각 ◆N] [분해] [다시 뽑기 ◆2]   고른 카드를 조각으로 분해 / 조각으로 트레이 다시 뽑기
#   [비우기] [건너뛰기] [합성 확정]   합성 확정은 유효한 조합(1~3장)일 때만 활성. 건너뛰기 = 조각 +1
#
# 숙련: 대상 주문이 이미 가진 원소/형태 카드는 '숙련 ★+1' (★3·★5 진화)
# PC 키: 1~5 카드 토글 · Q/E 대상 슬롯 · Enter 합성 확정 · Backspace 비우기 · X 분해 · R 다시 뽑기
# 노드는 처음 한 번만 만들고(대상 칩 5, 카드 5) 레벨업마다 내용만 바꾼다.
class_name SpellForgeUI
extends Control

signal forged(target: int, recipe: Dictionary) # target == 슬롯 수 이면 새 슬롯
signal skipped

const MAX_TRAY := 5
const ARM_DELAY := 0.35 # 조이스틱을 끌던 손가락이 떨어지며 카드가 눌리는 오입력 방지

const TYPE_COLORS := {
	"form": Color("c79bff"), "element": Color("5ce1e6"), "modifier": Color("80ed99"), "trigger": Color("ff6b6b"),
}
const TYPE_LABELS := {"form": "형태", "element": "원소", "modifier": "변형자", "trigger": "트리거"}
const RISK_TAGS := ["OVERLOAD_RISK", "SELF_HP_COST", "SELF_HIT_RISK", "SLOW_CAST", "TRIGGER_DEPTH_LIMIT", "DEAD_MODS", "RANK_RESET"]
const GOOD_TAGS := ["STAR_UP", "EVOLVED"]
const MOD_TYPES := ["modifier", "trigger"]

class Chip:
	var panel: PanelContainer
	var icon: TextureRect
	var label: Label

class CardView:
	var panel: PanelContainer
	var icon: TextureRect
	var kind: Label
	var title: Label
	var desc: Label
	var badge: Label

var tray: Array = []
var recipes: Array = []
var target := 0
var picks: Array[int] = []   # 고른 트레이 카드 인덱스 (고른 순서)
var result: Dictionary = {}
var level := 1
var shards := 0              # 분해 조각 (런 동안 유지: arena가 열 때 넣고 닫을 때 읽는다)
var _draw_fn: Callable       # 다시 뽑기용 트레이 생성기

var _chips: Array[Chip] = []
var _views: Array[CardView] = []
var _title: Label
var _counter: Label
var _hint: Label
var _cur_icon: TextureRect
var _new_icon: TextureRect
var _name: Label
var _stats: Label
var _tags: RichTextLabel
var _grid: GridContainer
var _col: VBoxContainer
var _forge_btn: Button
var _clear_btn: Button
var _skip_btn: Button
var _shard_label: Label
var _shard_box: HBoxContainer
var _tools_row: HBoxContainer
var _btn_row: HBoxContainer
var _scrap_btn: Button
var _reroll_btn: Button
var _arm_t := 0.0
var _flash_t := 0.0
var _mobile := true
var _press := ""

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dim := ColorRect.new()
	dim.color = UiTheme.DIM_BG
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 5)
	_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_col)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_col.add_child(head)
	_title = _label(12, UiTheme.GOLD)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_counter = _label(12, UiTheme.GOLD)
	head.add_child(_counter)
	_hint = _label(10, UiTheme.MUTED)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_col.add_child(_hint)

	# 대상 슬롯 줄
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 4)
	chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_col.add_child(chips)
	for i in range(CardDeck.MAX_SLOTS + 1):
		_chips.append(_make_chip(chips, i))

	# 미리보기
	var pv := PanelContainer.new()
	pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_col.add_child(pv)
	var ph := HBoxContainer.new()
	ph.add_theme_constant_override("separation", 6)
	ph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(ph)
	_cur_icon = _framed_icon(ph, false)
	var arrow := _label(12, UiTheme.GOLD)
	arrow.text = "▶"
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ph.add_child(arrow)
	_new_icon = _framed_icon(ph, true)
	var pt := VBoxContainer.new()
	pt.add_theme_constant_override("separation", 1)
	pt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ph.add_child(pt)
	_name = _label(12, UiTheme.GOLD)
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pt.add_child(_name)
	_stats = _label(10, UiTheme.TEXT)
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pt.add_child(_stats)
	_tags = RichTextLabel.new()
	_tags.bbcode_enabled = true
	_tags.fit_content = true
	_tags.scroll_active = false
	_tags.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pt.add_child(_tags)

	# 재료 트레이
	_grid = GridContainer.new()
	_grid.add_theme_constant_override("h_separation", 5)
	_grid.add_theme_constant_override("v_separation", 5)
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_col.add_child(_grid)
	for i in range(MAX_TRAY):
		_views.append(_make_card(i))

	# 분해 / 다시 뽑기 줄
	var tools := HBoxContainer.new()
	_tools_row = tools
	tools.add_theme_constant_override("separation", 6)
	tools.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_col.add_child(tools)
	_shard_box = HBoxContainer.new()
	_shard_box.add_theme_constant_override("separation", 3)
	_shard_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tools.add_child(_shard_box)
	var si := _icon(12)
	si.texture = UiTheme.icon("shard")
	_shard_box.add_child(si)
	_shard_label = _label(12, UiTheme.CYAN)
	_shard_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_shard_box.add_child(_shard_label)
	_scrap_btn = _button("분해", scrap_picks)
	_reroll_btn = _button("다시 뽑기", reroll)
	_scrap_btn.custom_minimum_size.x = 84
	_reroll_btn.custom_minimum_size.x = 110
	tools.add_child(_scrap_btn)
	tools.add_child(_reroll_btn)

	# 버튼 (하단, 엄지 닿는 곳)
	var btns := HBoxContainer.new()
	_btn_row = btns
	btns.add_theme_constant_override("separation", 6)
	btns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_col.add_child(btns)
	_clear_btn = _button("비우기", clear_picks)
	_skip_btn = _button("건너뛰기", skip)
	_forge_btn = _button("합성 확정", confirm)
	_forge_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_forge_btn.theme_type_variation = "PrimaryButton"
	for b in [_clear_btn, _skip_btn, _forge_btn]:
		btns.add_child(b)

# ---------------------------------------------------------------- 위젯
func _label(size: int, color: Color) -> Label:
	var l := Label.new()
	UiTheme.text(l, size, color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _icon(s: int) -> TextureRect:
	var t := TextureRect.new()
	t.custom_minimum_size = Vector2(s, s)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return t

# 칸 테두리 안에 32x32 주문 그림을 1배로 (도트가 뭉개지지 않게)
func _framed_icon(parent: Control, selected: bool) -> TextureRect:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UiTheme.slot(selected))
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	var t := _icon(32)
	p.add_child(t)
	return t

func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(56, 40) # 모바일 최소 터치 크기
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b

func _make_chip(parent: Control, i: int) -> Chip:
	var c := Chip.new()
	c.panel = PanelContainer.new()
	c.panel.mouse_filter = Control.MOUSE_FILTER_STOP
	c.panel.gui_input.connect(func(ev): _on_tap("chip", i, ev))
	parent.add_child(c.panel)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 2)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.panel.add_child(h)
	c.icon = _icon(32)
	h.add_child(c.icon)
	c.label = _label(10, Color.WHITE)
	c.label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(c.label)
	return c

func _make_card(i: int) -> CardView:
	var v := CardView.new()
	v.panel = PanelContainer.new()
	v.panel.mouse_filter = Control.MOUSE_FILTER_STOP
	v.panel.gui_input.connect(func(ev): _on_tap("card", i, ev))
	_grid.add_child(v.panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.panel.add_child(col)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(top)
	v.kind = _label(10, Color.WHITE)
	v.kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(v.kind)
	v.badge = _label(10, UiTheme.GOLD)
	top.add_child(v.badge)
	var gap := Control.new() # 종류 띠 아래 선만큼 띄운다
	gap.custom_minimum_size.y = 3
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(gap)
	var mid := HBoxContainer.new()
	mid.add_theme_constant_override("separation", 3)
	mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(mid)
	v.icon = _icon(32)
	mid.add_child(v.icon)
	v.title = _label(12, UiTheme.TEXT)
	v.title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	v.title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mid.add_child(v.title)
	v.desc = _label(10, UiTheme.MUTED)
	v.desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(v.desc)
	return v

# ---------------------------------------------------------------- 열기 / 상태
# recipes: 현재 슬롯 레시피들, new_tray: CardDeck.draw_tray 결과
func open(lv: int, slot_recipes: Array, new_tray: Array, mobile: bool, shard_count := 0, draw_fn := Callable()) -> void:
	level = lv
	shards = shard_count
	_draw_fn = draw_fn
	recipes = slot_recipes
	tray = new_tray
	picks.clear()
	_mobile = mobile
	target = 0 if not recipes.is_empty() else recipes.size()
	_layout()
	_arm_t = ARM_DELAY
	visible = true
	_refresh()

func close() -> void:
	visible = false
	tray = []
	picks.clear()

func can_new() -> bool:
	return recipes.size() < CardDeck.MAX_SLOTS

func is_new_target() -> bool:
	return target >= recipes.size()

func set_target(t: int) -> void:
	var max_t := recipes.size() if can_new() else recipes.size() - 1
	target = clampi(t, 0, max_t)
	_refresh()

func toggle_pick(i: int) -> void:
	if i < 0 or i >= tray.size():
		return
	if picks.has(i):
		picks.erase(i)
	elif picks.size() >= CardDeck.MAX_PICKS:
		# 3장이 꽉 찼으면 안내만 하고 아무것도 바꾸지 않는다 (고른 카드를 눌러 빼고 교체)
		_warn("최대 %d장까지! 고른 카드를 다시 눌러 빼고 바꾸세요" % CardDeck.MAX_PICKS)
		return
	else:
		picks.append(i)
	_refresh()

func clear_picks() -> void:
	picks.clear()
	_refresh()

func picked_cards() -> Array:
	var out: Array = []
	for i in picks:
		out.append(tray[i])
	return out

func confirm() -> void:
	if not visible or _arm_t > 0.0 or not result.get("valid", false):
		return
	forged.emit(target, result["recipe"])

func skip() -> void:
	if not visible or _arm_t > 0.0:
		return
	shards += CardDeck.SHARD_SKIP
	skipped.emit()

# 분해: 고른 카드를 트레이에서 빼고 장당 조각 1개
func scrap_picks() -> void:
	if not visible or _arm_t > 0.0:
		return
	if picks.is_empty():
		_warn("분해할 카드를 먼저 고르세요")
		return
	var keep: Array = []
	for i in range(tray.size()):
		if not picks.has(i):
			keep.append(tray[i])
	shards += picks.size() * CardDeck.SHARD_PER_CARD
	tray = keep
	picks.clear()
	_refresh()

# 다시 뽑기: 조각 2개로 트레이 전체를 새로
func reroll() -> void:
	if not visible or _arm_t > 0.0:
		return
	if shards < CardDeck.REROLL_COST:
		_warn("조각이 부족해요 (◆%d 필요)" % CardDeck.REROLL_COST)
		return
	if not _draw_fn.is_valid():
		return
	shards -= CardDeck.REROLL_COST
	tray = _draw_fn.call()
	picks.clear()
	_refresh()

func _warn(msg: String) -> void:
	_flash_t = 0.6
	_hint.text = msg
	_hint.add_theme_color_override("font_color", UiTheme.DANGER)

# ---------------------------------------------------------------- 배치
func _layout() -> void:
	var vp := get_viewport_rect().size
	var w := minf(344.0, vp.x - 12.0) if _mobile else minf(620.0, vp.x - 16.0)
	_col.custom_minimum_size = Vector2(w, 0)
	# 모바일: 분해/다시 뽑기를 별도 줄(세로 여유) / PC: 하단 버튼 줄에 합쳐 세로 360에 맞춘다
	var host: HBoxContainer = _tools_row if _mobile else _btn_row
	var k := 0
	for n in [_shard_box, _scrap_btn, _reroll_btn]:
		if n.get_parent() != host:
			n.reparent(host)
		host.move_child(n, k)
		k += 1
	_shard_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _mobile else Control.SIZE_SHRINK_BEGIN
	_tools_row.visible = _mobile
	var cols := 3 if _mobile else MAX_TRAY
	_grid.columns = cols
	var cw := (w - 5.0 * (cols - 1)) / cols
	for v in _views:
		v.panel.custom_minimum_size = Vector2(cw, 86 if _mobile else 84)
	var n_chips := recipes.size() + (1 if can_new() else 0)
	var chip_w := (w - 4.0 * (n_chips - 1)) / n_chips
	for i in range(_chips.size()):
		_chips[i].panel.custom_minimum_size = Vector2(chip_w, 40)

# ---------------------------------------------------------------- 갱신 (카드를 올릴 때마다 즉시 재계산)
func _refresh() -> void:
	var base: Dictionary = {} if is_new_target() else recipes[target]
	result = CardDeck.compose(base, picked_cards())
	_title.text = "레벨 %d  주문 합성" % level
	_counter.text = "선택한 카드: %d / %d" % [picks.size(), CardDeck.MAX_PICKS]
	if _flash_t <= 0.0:
		_hint.add_theme_color_override("font_color", UiTheme.MUTED)
		_hint.text = _default_hint()

	# 대상 칩
	for i in range(_chips.size()):
		var c := _chips[i]
		var exists := i < recipes.size()
		var is_new_chip := i == recipes.size() and can_new()
		c.panel.visible = exists or is_new_chip
		if not c.panel.visible:
			continue
		var sel := i == target
		c.panel.add_theme_stylebox_override("panel", UiTheme.slot(sel))
		if exists:
			var sp := SpellCompiler.compile(recipes[i])
			c.icon.texture = PixelEffectGenerator.get_or_bake(sp, 32)
			c.icon.visible = true
			c.label.text = "%d %s%s" % [i + 1, CardDeck.FORM_NAMES[int(sp["form"])],
				(" ★%d" % int(sp["star"])) if int(sp["star"]) > 0 else ""]
		else:
			c.icon.visible = false
			c.label.text = "+ 새 주문"

	# 미리보기
	var before: Dictionary = {} if is_new_target() else SpellCompiler.compile(base)
	_cur_icon.texture = null if before.is_empty() else PixelEffectGenerator.get_or_bake(before, 32)
	if result["valid"]:
		# 합성 결과 텍스처: cache_key로 한 번만 굽고 이후 재사용 (같은 조합을 다시 올려도 다시 굽지 않음)
		_new_icon.texture = PixelEffectGenerator.get_or_bake(result["after"], 32)
		_new_icon.modulate = Color.WHITE
		_name.text = result["name"]
		_stats.text = _stat_text(result["lines"])
		# 특성(회색) + 반응·위험 태그를 한 줄에
		_tags.text = "[color=#b8b0d0]%s[/color]  %s" % [CardDeck.trait_text(result["after"]), _tags_bbcode(result["tags"])]
		_tags.visible = true
	else:
		_new_icon.texture = _cur_icon.texture
		_new_icon.modulate = Color(1, 1, 1, 0.3)
		_name.text = ("새 주문 (슬롯 %d)" % (recipes.size() + 1)) if before.is_empty() else CardDeck.auto_name(before)
		_stats.text = "> " + str(result["reason"])
		if not before.is_empty():
			_stats.text = _stat_text(CardDeck.preview_lines({}, before)) + "\n> " + str(result["reason"])
		_tags.visible = false

	# 트레이
	for i in range(MAX_TRAY):
		var v := _views[i]
		if i >= tray.size():
			v.panel.visible = false
			continue
		var c: Dictionary = tray[i]
		v.panel.visible = true
		var order := picks.find(i)
		var col: Color = TYPE_COLORS.get(c["type"], Color.WHITE)
		v.panel.add_theme_stylebox_override("panel", UiTheme.card(c["type"], order >= 0))
		v.icon.texture = _card_icon(c, base)
		v.kind.text = ("%d " % (i + 1) if not _mobile else "") + TYPE_LABELS.get(c["type"], "")
		v.kind.add_theme_color_override("font_color", col)
		v.title.text = c["title"]
		v.desc.text = c["desc"]
		if _is_mastery_card(base, c):
			v.desc.text = "보유 중 → 숙련 ★+1"
			v.desc.add_theme_color_override("font_color", UiTheme.GOLD)
		else:
			v.desc.add_theme_color_override("font_color", UiTheme.MUTED)
		v.badge.text = "#%d" % (order + 1) if order >= 0 else ""
		v.panel.modulate = Color(1, 1, 1, 0.55) if _arm_t > 0.0 else Color.WHITE

	_forge_btn.disabled = not result["valid"]
	_forge_btn.text = ("새 주문 합성" if is_new_target() else "합성 확정") + (" (%d장)" % picks.size() if picks.size() > 0 else "")
	_clear_btn.disabled = picks.is_empty()
	_shard_label.text = "조각 %d" % shards
	_scrap_btn.text = "분해 +◆%d" % picks.size() if not picks.is_empty() else "분해"
	_scrap_btn.disabled = picks.is_empty()
	_reroll_btn.text = "다시 뽑기 ◆%d" % CardDeck.REROLL_COST
	_reroll_btn.disabled = shards < CardDeck.REROLL_COST

# 세로 화면은 한 줄에 하나, 가로 화면은 세로가 짧으므로 한 줄에 둘씩
func _stat_text(lines: Array) -> String:
	if _mobile:
		return "\n".join(lines)
	var out := ""
	for i in range(lines.size()):
		out += str(lines[i]) + ("     " if i % 2 == 0 else "\n")
	return out.strip_edges()

# 카드 그림: 원소 = 그 원소의 구체, 형태 = 대상 주문 원소로 그린 그 형태 (주문 그림을 그대로 쓴다), 나머지 = 아이콘
func _card_icon(c: Dictionary, base: Dictionary) -> Texture2D:
	var type: String = c["type"]
	if MOD_TYPES.has(type):
		return UiTheme.icon(str(c["value"]))
	var sp := {}
	if type == "element":
		sp = {"elements": [int(c["value"])], "form": SpellCompiler.Form.ORB}
	else:
		var els: Array = base.get("elements", [])
		sp = {"elements": [int(els[0]) if not els.is_empty() else SpellCompiler.Element.SHADOW], "form": int(c["value"])}
	return PixelEffectGenerator.get_or_bake(sp, 32)

# 대상 주문이 이미 가진 원소/형태 → 숙련 카드
static func _is_mastery_card(base: Dictionary, c: Dictionary) -> bool:
	if base.is_empty():
		return false
	if c["type"] == "element":
		return (base["elements"] as Array).has(int(c["value"]))
	if c["type"] == "form":
		return int(base["form"]) == int(c["value"])
	return false

func _default_hint() -> String:
	var base := "새 주문 만들기: 형태 1장 + 원소 (+ 변형자)" if is_new_target() \
		else "슬롯 %d 강화: 원소·형태·변형자를 더해요" % (target + 1)
	return base + " (1~%d장)" % CardDeck.MAX_PICKS

static func _tags_bbcode(tags: Array) -> String:
	var parts: Array[String] = []
	for t in tags:
		if t == "OVERLOAD_RISK" and not SpellRuntime.SHOW_OVERLOAD:
			continue
		var risk := RISK_TAGS.has(t)
		var col := "#ff9f43" if risk else ("#ffd23f" if GOOD_TAGS.has(t) else "#5ce1e6")
		parts.append("[color=%s]%s[/color]" % [col, ("!" if risk else "") + CardDeck.tag_name(str(t))])
	return " ".join(parts)

# ---------------------------------------------------------------- 입력
func _process(delta: float) -> void:
	if not visible:
		return
	if _arm_t > 0.0:
		_arm_t -= delta
		if _arm_t <= 0.0:
			_refresh()
	if _flash_t > 0.0:
		_flash_t -= delta
		_counter.modulate = Color(1, 0.4, 0.4) if int(_flash_t * 10.0) % 2 == 0 else Color.WHITE
		if _flash_t <= 0.0:
			_counter.modulate = Color.WHITE
			_refresh()

# 탭/클릭: 같은 칸 안에서 눌렀다 뗐을 때만 (드래그하던 손가락 오입력 방지)
func _on_tap(kind: String, i: int, ev: InputEvent) -> void:
	var mb := ev as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	var key := "%s%d" % [kind, i]
	if mb.pressed:
		_press = key
		return
	if _press != key or _arm_t > 0.0:
		_press = ""
		return
	_press = ""
	if kind == "chip":
		set_target(i)
	else:
		toggle_pick(i)

func _input(event: InputEvent) -> void:
	if not visible:
		return
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	get_viewport().set_input_as_handled() # 작업대가 열린 동안 전투 단축키는 막는다
	if _arm_t > 0.0:
		return
	var n := k.physical_keycode - KEY_1
	if n >= 0 and n < MAX_TRAY:
		toggle_pick(n)
		return
	match k.physical_keycode:
		KEY_Q:
			set_target(target - 1)
		KEY_E:
			set_target(target + 1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			confirm()
		KEY_BACKSPACE:
			clear_picks()
		KEY_X:
			scrap_picks()
		KEY_R:
			reroll()
