# run_screens.gd
# 전투 밖 화면 두 장: 탑(시작) 화면과 결과 화면. 전투가 멈춘 동안(PROCESS_MODE_ALWAYS) 열린다.
#   탑   : 제목, 별가루·깨달음·최고 기록, [시작]
#   결과 : 버틴 시간, 처치, 받은 별가루, 새 깨달음, [탑으로] [다시 하기]
# 큰 버튼은 두 화면 모두 아래쪽(엄지 닿는 곳). PC 키: Enter/Space = 시작·다시 하기, R = 다시 하기, Esc = 탑으로
# 노드는 처음 한 번만 만들고 열 때 글자만 바꾼다. 배경은 크기가 바뀔 때만 다시 그린다.
class_name RunScreens
extends Control

signal play_pressed   # 시작 / 다시 하기
signal tower_pressed  # 탑으로

enum Page { NONE, TOWER, RESULT }

const ARM_DELAY := 0.5 # 조이스틱을 끌던 손가락이 떨어지며 버튼이 눌리는 오입력 방지
const TOP_MARGIN := 58 # 오른쪽 위 화면 모드·실험실 버튼 줄 아래
const GOLD := Color(1.0, 0.85, 0.3)
const PINK := Color(1.0, 0.84, 0.88)
const CYAN := Color(0.5, 0.86, 1.0)
const DIM := Color(1.0, 1.0, 1.0, 0.7)
const RED := Color(1.0, 0.5, 0.5)
const SKY := Color(0.05, 0.03, 0.12)
const RESULT_BG := Color(0.03, 0.01, 0.08, 0.92)
const STONE := Color(0.13, 0.09, 0.24)
const STONE_LIGHT := Color(0.19, 0.14, 0.33)
const ACCENT := Color(0.42, 0.25, 0.68)
const WINDOW := Color(1.0, 0.8, 0.35)

var page: int = Page.NONE

var _margin: MarginContainer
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

	_title = _label(col, 22, PINK)
	_sub = _label(col, 12, Color.WHITE)
	_dust = _label(col, 15, GOLD)
	_dust_detail = _label(col, 10, DIM)
	_insight = _label(col, 15, CYAN)
	_insight_list = _label(col, 10, DIM)
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(gap)
	_note = _label(col, 10, RED)

	_buttons = HBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 8)
	_buttons.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_buttons)
	_tower_btn = _button("탑으로", 110, _on_tower)
	_play_btn = _button("시작", 190, _on_play)
	# 주 버튼은 색을 채워 눈에 띄게
	_fill(_play_btn, "normal", ACCENT)
	_fill(_play_btn, "hover", ACCENT.lightened(0.12))
	_fill(_play_btn, "pressed", ACCENT.darkened(0.2))
	_fill(_play_btn, "disabled", ACCENT.darkened(0.45))

func _label(parent: Control, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 3)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(text: String, width: float, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 48)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 15)
	b.pressed.connect(cb)
	_buttons.add_child(b)
	return b

func _fill(b: Button, state: String, color: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(3)
	b.add_theme_stylebox_override(state, sb)

# ---------------------------------------------------------------- 열기 / 닫기
func open_tower(progress: Progress) -> void:
	_title.text = "WIZARD TOWER SURVIVOR"
	_sub.text = "최고 기록 %s   클리어 %d회" % [Progress.time_text(progress.best_time), progress.clears] \
		if progress.runs > 0 else "보스 %d마리를 모두 쓰러뜨리고 탑을 지키세요" % Progress.FINAL_BOSS
	_dust.text = "별가루 %d" % progress.stardust
	_dust_detail.text = ""
	_insight.text = "깨달음 %d / %d" % [progress.insight_points(), Progress.INSIGHT_MAX]
	_insight_list.text = ""
	_note.text = "브라우저 데이터를 지우면 진행도 함께 사라집니다" if OS.has_feature("web") else ""
	_play_btn.text = "시작"
	_tower_btn.visible = false
	_open(Page.TOWER)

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
	_tower_btn.visible = true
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
	if _margin == null:
		return
	var side := maxi(12, int((size.x - 480.0) * 0.5)) # 가로 화면에서는 글이 너무 넓게 퍼지지 않게
	var portrait := size.y > size.x
	_margin.add_theme_constant_override("margin_left", side)
	_margin.add_theme_constant_override("margin_right", side)
	_margin.add_theme_constant_override("margin_top", TOP_MARGIN + int(size.y * 0.05) if portrait else 20)
	_margin.add_theme_constant_override("margin_bottom", 36 if portrait else 14)
	queue_redraw()

# ---------------------------------------------------------------- 배경 (열 때/크기가 바뀔 때 한 번만)
func _draw() -> void:
	if page != Page.TOWER:
		draw_rect(Rect2(Vector2.ZERO, size), RESULT_BG)
		return
	draw_rect(Rect2(Vector2.ZERO, size), SKY)
	for i in range(40): # 고정된 자리의 별 (난수 없이)
		var p := Vector2(fposmod(i * 0.618034, 1.0) * size.x, fposmod(i * 0.381966 + i * i * 0.0137, 1.0) * size.y * 0.8)
		draw_rect(Rect2(p.floor(), Vector2.ONE if i % 4 else Vector2(2, 2)), DIM if i % 3 else CYAN)
	var cx := floorf(size.x * 0.5)
	var base := size.y
	var top := floorf(size.y * 0.52)
	draw_rect(Rect2(cx - 34, top, 68, base - top), STONE)
	draw_rect(Rect2(cx - 34, top, 10, base - top), STONE_LIGHT)
	draw_rect(Rect2(cx - 42, top - 10, 84, 14), STONE_LIGHT)
	for i in range(4):
		draw_rect(Rect2(cx - 42 + i * 24, top - 18, 12, 8), STONE_LIGHT)
	var y := top + 22.0
	while y < base - 110.0: # 버튼 뒤에는 창문을 그리지 않는다
		draw_rect(Rect2(cx - 5, y, 10, 14), WINDOW)
		y += 46.0

# ---------------------------------------------------------------- 입력
func _set_armed(on: bool) -> void:
	_play_btn.disabled = not on
	_tower_btn.disabled = not on

func _process(delta: float) -> void:
	_arm_t -= delta
	if _arm_t <= 0.0:
		_set_armed(true)
		set_process(false)

func _on_play() -> void:
	if visible and _arm_t <= 0.0:
		play_pressed.emit()

func _on_tower() -> void:
	if page == Page.RESULT and _arm_t <= 0.0:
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
	match k.physical_keycode:
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_on_play()
		KEY_R:
			if page == Page.RESULT:
				_on_play()
		KEY_ESCAPE:
			_on_tower()
