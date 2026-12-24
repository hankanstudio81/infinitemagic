# run_screens.gd
# 전투 밖 화면: 탑(시작) 화면, 업그레이드 화면, 결과 화면. 전투가 멈춘 동안(PROCESS_MODE_ALWAYS) 열린다.
#   탑   : 제목, 별가루·깨달음·최고 기록, [업그레이드], [시작]
#   업그레이드 : UpgradeScreen + [뒤로] [시작]
#   결과 : 버틴 시간, 처치, 받은 별가루, 새 깨달음, [탑으로] [다시 하기]
# 큰 버튼은 두 화면 모두 아래쪽(엄지 닿는 곳). PC 키: Enter/Space = 시작·다시 하기, R = 다시 하기, U = 업그레이드, Esc = 탑으로·뒤로
# 노드는 처음 한 번만 만들고 열 때 글자만 바꾼다. 배경은 크기가 바뀔 때만 다시 그린다.
class_name RunScreens
extends Control

signal play_pressed   # 시작 / 다시 하기
signal tower_pressed  # 탑으로

enum Page { NONE, TOWER, RESULT, UPGRADES }

const ARM_DELAY := 0.5 # 조이스틱을 끌던 손가락이 떨어지며 버튼이 눌리는 오입력 방지
const TOP_MARGIN := 58 # 오른쪽 위 화면 모드·실험실 버튼 줄 아래
const PANEL_W := 300.0
const STAR_DIM := Color(0.7, 0.62, 0.9, 0.7)
const RED := Color(1.0, 0.5, 0.5)
const SKY: Array[Color] = [Color("0b0716"), Color("100a1e"), Color("150e28"), Color("1b1332")] # 위에서 아래로 네 띠
const TOWER: Texture2D = preload("res://assets/sprites/ui/tower.png") # 칸 배치는 art/ui/tower_sheet.py
const TOWER_TOP := Rect2(0, 0, 88, 112)
const TOWER_BODY := Rect2(0, 112, 88, 32)
const MOON := Rect2(88, 0, 40, 40)
const HILLS := Rect2(88, 40, 40, 40)

var page: int = Page.NONE

var _margin: MarginContainer
var _panel: PanelContainer
var _title: Label
var _sub: Label
var _dust: Label
var _dust_detail: Label
var _insight: Label
var _insight_list: Label
var _note: Label
var _buttons: HBoxContainer
var _tower_btn: Button
var _play_btn: Button
var _gap: Control
var _menu: HBoxContainer     # 탑 화면의 성장 메뉴 줄
var _upgrade_btn: Button
var upgrade_screen: UpgradeScreen
var _progress: Progress
var _arm_t := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	set_process(false)
	resized.connect(_layout)

	_margin = MarginContainer.new()
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_margin)
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 5)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_child(col)

	_title = _label(col, 24, UiTheme.GOLD, true)
	_panel = PanelContainer.new()
	_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_panel)
	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 4)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(info)
	_sub = _label(info, 12, UiTheme.TEXT)
	_dust = _icon_label(info, "star", UiTheme.GOLD)
	_dust_detail = _label(info, 10, UiTheme.MUTED)
	_insight = _icon_label(info, "eye", UiTheme.CYAN)
	_insight_list = _label(info, 10, UiTheme.MUTED)
	upgrade_screen = UpgradeScreen.new()
	col.add_child(upgrade_screen)
	_gap = Control.new()
	_gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_gap)
	_note = _label(col, 10, RED, true)

	_menu = HBoxContainer.new()
	_menu.add_theme_constant_override("separation", 8)
	_menu.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_menu.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_menu)
	_upgrade_btn = _button(_menu, "업그레이드", 190, open_upgrades)

	_buttons = HBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 8)
	_buttons.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_buttons)
	_tower_btn = _button(_buttons, "탑으로", 110, _on_tower)
	_play_btn = _button(_buttons, "시작", 190, _on_play)
	_play_btn.theme_type_variation = "PrimaryButton" # 주 버튼만 보라 보석색

func _label(parent: Control, font_size: int, color: Color, outline := false) -> Label:
	var l := Label.new()
	UiTheme.text(l, font_size, color, outline)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

# 아이콘 + 글자 한 줄 (가운데)
func _icon_label(parent: Control, icon: String, color: Color) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(row)
	var t := TextureRect.new()
	t.texture = UiTheme.icon(icon)
	t.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(t)
	var l := _label(row, 12, color)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	return l

func _button(parent: Control, text: String, width: float, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 48)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

# ---------------------------------------------------------------- 열기 / 닫기
func open_tower(progress: Progress) -> void:
	_progress = progress
	_title.text = "WIZARD TOWER\nSURVIVOR"
	_sub.text = "최고 기록 %s   클리어 %d회" % [Progress.time_text(progress.best_time), progress.clears] \
		if progress.runs > 0 else "보스 %d마리를 모두 쓰러뜨리고 탑을 지키세요" % Progress.FINAL_BOSS
	_dust.text = "별가루 %d" % progress.stardust
	_dust_detail.text = ""
	_insight.text = "깨달음 %d / %d" % [progress.insight_points(), Progress.INSIGHT_MAX]
	_insight_list.text = ""
	_note.text = "브라우저 데이터를 지우면 진행도 함께 사라집니다" if OS.has_feature("web") else ""
	_play_btn.text = "시작"
	# 살 수 있는 것이 있으면 금색 글자로 알린다
	_upgrade_btn.add_theme_color_override("font_color", UiTheme.GOLD if progress.can_buy_any() else UiTheme.TEXT)
	_open(Page.TOWER)

func open_upgrades() -> void:
	if page != Page.TOWER:
		return
	_note.text = ""
	_tower_btn.text = "뒤로"
	upgrade_screen.open(_progress)
	_open(Page.UPGRADES)

func open_result(progress: Progress, run: Progress.Run) -> void:
	_title.text = "탑을 지켜냈습니다!" if run.cleared else "쓰러졌습니다"
	_sub.text = "%s 버팀%s\n처치 %d   챔피언 %d   보스 %d" % [Progress.time_text(run.seconds),
		"  최고 기록!" if run.new_best else "", run.kills, run.champions, run.bosses]
	_dust.text = "별가루 +%d" % run.paid_dust
	var parts: Array[String] = ["시간 %d" % Progress.dust_time(run.seconds)]
	if run.champions > 0:
		parts.append("챔피언 %d" % (run.champions * Progress.DUST_CHAMPION))
	if run.bosses > 0:
		parts.append("보스 %d" % (run.bosses * Progress.DUST_BOSS))
	if run.cleared:
		parts.append("클리어 %d" % Progress.DUST_CLEAR)
	_dust_detail.text = "%s\n모은 별가루 %d" % [" + ".join(parts), progress.stardust]
	_insight.text = "깨달음 +%d  (%d / %d)" % [run.new_insights.size(), progress.insight_points(), Progress.INSIGHT_MAX]
	_insight_list.text = _insight_text(run.new_insights)
	_note.text = ""
	if run.assisted:
		_dust_detail.text = "모은 별가루 %d" % progress.stardust
		_note.text = "테스트 기능을 쓴 판이라 보상이 쌓이지 않습니다"
	elif progress.save_failed:
		_note.text = "진행을 저장하지 못했습니다. 저장 공간을 확인해 주세요"
	_play_btn.text = "다시 하기"
	_tower_btn.text = "탑으로"
	_open(Page.RESULT)

# 새 깨달음을 종류별로 한 줄씩 (한글은 음절 사이에서 줄이 바뀌므로 줄을 직접 나눈다)
static func _insight_text(keys: Array[String]) -> String:
	var bosses: Array[String] = []
	var reactions: Array[String] = []
	var evolved: Array[String] = []
	var cleared: Array[String] = []
	for k in keys:
		var id := k.get_slice("_", 1)
		match k.get_slice("_", 0):
			"boss": bosses.append(id)
			"react": reactions.append(CardDeck.reaction_name(id))
			"evolve": evolved.append(CardDeck.ELEMENT_NAMES[int(id)])
			"clear": cleared.append(Progress.DIFFICULTY_NAMES[int(id)])
	var lines: Array[String] = []
	if not bosses.is_empty():
		lines.append("한 판에 보스 %s마리" % (bosses[0] if bosses.size() == 1 else bosses[0] + "~" + bosses[-1]))
	if not reactions.is_empty():
		lines.append("첫 반응: " + ", ".join(reactions))
	if not evolved.is_empty():
		lines.append("★5 진화: " + ", ".join(evolved))
	if not cleared.is_empty():
		lines.append("첫 클리어: " + ", ".join(cleared))
	return "\n".join(lines)

func _open(p: int) -> void:
	page = p
	for l: Label in [_dust_detail, _insight_list, _note]:
		l.visible = l.text != ""
	_title.visible = p != Page.UPGRADES
	_panel.visible = p != Page.UPGRADES
	upgrade_screen.visible = p == Page.UPGRADES
	_menu.visible = p == Page.TOWER
	_tower_btn.visible = p != Page.TOWER
	_arm_t = ARM_DELAY
	_set_armed(false)
	visible = true
	set_process(true)
	_layout()

func close() -> void:
	page = Page.NONE
	visible = false
	set_process(false)

func _layout() -> void:
	if upgrade_screen == null:
		return
	var portrait := size.y > size.x
	var side := maxi(12, int((size.x - (616.0 if page == Page.UPGRADES else 480.0)) * 0.5)) # 가로 화면에서는 글이 너무 넓게 퍼지지 않게
	upgrade_screen.layout(size.x - side * 2, portrait)
	_margin.add_theme_constant_override("margin_left", side)
	_margin.add_theme_constant_override("margin_right", side)
	_margin.add_theme_constant_override("margin_top", TOP_MARGIN + int(size.y * 0.05) if portrait else (32 if page == Page.UPGRADES else 20))
	_margin.add_theme_constant_override("margin_bottom", 36 if portrait else 14)
	_panel.custom_minimum_size.x = minf(PANEL_W, size.x - side * 2)
	queue_redraw()

# ---------------------------------------------------------------- 배경 (열 때/크기가 바뀔 때 한 번만)
func _draw() -> void:
	if page == Page.RESULT:
		draw_rect(Rect2(Vector2.ZERO, size), UiTheme.DIM_BG)
		return
	var w := size.x
	var h := size.y
	var portrait := h > w
	for i in range(SKY.size()):
		var y0 := floorf(h * i / SKY.size())
		draw_rect(Rect2(0, y0, w, h - y0), SKY[i])
	for i in range(48): # 고정된 자리의 별 (난수 없이)
		var p := Vector2(fposmod(i * 0.618034, 1.0) * w, fposmod(i * 0.381966 + i * i * 0.0137, 1.0) * h * 0.8)
		draw_rect(Rect2(p.floor(), Vector2.ONE if i % 4 else Vector2(2, 2)), STAR_DIM if i % 3 else UiTheme.CYAN)
	if page == Page.TOWER:
		draw_texture_rect_region(TOWER, Rect2(Vector2(floorf(w * 0.12), floorf(h * (0.42 if portrait else 0.14))), MOON.size), MOON)
	if page == Page.UPGRADES:
		return # 칸이 화면을 채우므로 하늘만
	# 먼 산 (2배로 옆으로 이어 붙임)
	var hy := h - (150.0 if portrait else 84.0)
	draw_rect(Rect2(0, hy + 78, w, h - hy - 78), Color("241a3a"))
	var hx := 0.0
	while hx < w:
		draw_texture_rect_region(TOWER, Rect2(Vector2(hx, hy), HILLS.size * 2.0), HILLS)
		hx += HILLS.size.x * 2.0
	# 탑: 세로 화면은 2배로 가운데 / 가로 화면은 글과 겹치지 않게 오른쪽
	var s := 2.0
	var at := Vector2(floorf(w * 0.5 - TOWER_TOP.size.x * s * 0.5), floorf(h * 0.44)) if portrait \
		else Vector2(w - TOWER_TOP.size.x * s - 14.0, floorf(h * 0.2))
	draw_texture_rect_region(TOWER, Rect2(at, TOWER_TOP.size * s), TOWER_TOP)
	var y := at.y + TOWER_TOP.size.y * s
	while y < h:
		draw_texture_rect_region(TOWER, Rect2(Vector2(at.x, y), TOWER_BODY.size * s), TOWER_BODY)
		y += TOWER_BODY.size.y * s

# ---------------------------------------------------------------- 입력
func _set_armed(on: bool) -> void:
	_play_btn.disabled = not on
	_tower_btn.disabled = not on
	_upgrade_btn.disabled = not on

func _process(delta: float) -> void:
	_arm_t -= delta
	if _arm_t <= 0.0:
		_set_armed(true)
		set_process(false)

func _on_play() -> void:
	if visible and _arm_t <= 0.0:
		play_pressed.emit()

func _on_tower() -> void:
	if _arm_t > 0.0:
		return
	if page == Page.UPGRADES:
		open_tower(_progress)
	elif page == Page.RESULT:
		tower_pressed.emit()

func _input(event: InputEvent) -> void:
	if not visible:
		return
	var k := event as InputEventKey
	if k == null or k.physical_keycode in [KEY_F2, KEY_F6, KEY_F11] or (k.physical_keycode == KEY_ENTER and k.alt_pressed):
		return # 화면 모드·전체화면·실험실은 전투 밖에서도 쓴다
	get_viewport().set_input_as_handled() # 나머지 전투 단축키는 막는다
	if not k.pressed or k.echo:
		return
	if page == Page.UPGRADES:
		upgrade_screen.handle_key(k.physical_keycode)
	match k.physical_keycode:
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_on_play()
		KEY_R:
			if page == Page.RESULT:
				_on_play()
		KEY_U:
			if page == Page.TOWER and _arm_t <= 0.0:
				open_upgrades()
		KEY_ESCAPE:
			_on_tower()
