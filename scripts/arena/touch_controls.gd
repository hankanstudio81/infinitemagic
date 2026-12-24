# touch_controls.gd
# 모바일(세로 화면) 터치 조작: HUD 아래부터 하단 버튼 줄 위까지 어디든 누르면
# 그 자리에 가상 조이스틱이 생긴다(플로팅 조이스틱).
# 하단 왼쪽 버튼 줄: 책(로드아웃) / 화살표(재시작) / 톱니(디버그 줄 열기)
# 톱니를 켜면 한 줄 더: 무적 / 일시정지 / +100(적 소환) / LV+(즉시 레벨업)
# 하단 오른쪽 슬롯 아이콘은 Arena에서 탭하면 켜기/끄기.
# 데스크톱에서는 project.godot의 emulate_touch_from_mouse로 마우스 드래그로도 시험할 수 있다.
class_name TouchControls
extends Control

signal loadout_pressed
signal restart_pressed
signal debug_toggled(on: bool)
signal god_pressed
signal pause_pressed
signal spawn_pressed
signal levelup_pressed
signal zoom_step(dir: int) # 두 손가락 핀치: +1 확대 / -1 축소

const STICK_RADIUS := 28.0
const DEAD_ZONE := 0.15
const TOP_RESERVED := 0.25 # 화면 위 25%는 HUD 영역
const ROW_H := 46.0        # 버튼 한 줄 높이(40 + 간격)

var direction := Vector2.ZERO # 플레이어가 읽는 이동 벡터 (길이 0~1)
var touch_used := false       # 한 번이라도 터치가 들어오면 true → 도움말 전환
var debug_on := false

var _finger := -1
var _touches := {}      # 손가락 index → 위치 (핀치 판정용)
var _pinch_base := 0.0
var _origin := Vector2.ZERO
var _knob := Vector2.ZERO
var _debug_row: HBoxContainer

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE # 버튼/슬롯 입력을 가로채지 않는다
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	_debug_row = _row([["", "무적", god_pressed], ["pause", "일시정지", pause_pressed], ["", "+100", spawn_pressed], ["", "LV+", levelup_pressed]])
	_debug_row.visible = false
	rows.add_child(_debug_row)
	var main_row := _row([["book", "로드아웃 바꾸기", loadout_pressed], ["restart", "다시 시작", restart_pressed]])
	var dbg := _make_button("gear", "디버그 버튼")
	dbg.toggle_mode = true
	dbg.toggled.connect(set_debug)
	main_row.add_child(dbg)
	rows.add_child(main_row)
	add_child(rows)
	rows.grow_vertical = Control.GROW_DIRECTION_BEGIN
	rows.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 6)

# 일반(PC) 모드에서는 터치 UI 전체를 숨기고 입력도 받지 않는다
func set_enabled(on: bool) -> void:
	visible = on
	set_process_input(on)
	if not on:
		_release()

func set_debug(on: bool) -> void:
	debug_on = on
	_debug_row.visible = on
	debug_toggled.emit(on)

func _row(defs: Array) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	for d in defs:
		var b := _make_button(d[0], d[1])
		var sig: Signal = d[2]
		b.pressed.connect(func(): sig.emit())
		box.add_child(b)
	return box

# 아이콘이 없으면 글자 버튼
func _make_button(icon: String, text: String) -> Button:
	var b: Button
	if icon != "":
		b = UiTheme.icon_button(icon, text)
	else:
		b = Button.new()
		b.text = text
		b.custom_minimum_size = Vector2(44, 40) # 모바일 최소 터치 크기
		b.focus_mode = Control.FOCUS_NONE
		UiTheme.text(b, 10, UiTheme.TEXT)
	b.modulate = Color(1, 1, 1, 0.85)
	return b

func bottom_reserved() -> float:
	return ROW_H * (2.0 if debug_on else 1.0) + 10.0

func _input(event: InputEvent) -> void:
	_track_pinch(event)
	if _touches.size() >= 2:
		return # 두 손가락이면 이동 대신 줌
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _finger == -1 and _in_stick_area(t.position):
			_finger = t.index
			_origin = t.position
			_knob = t.position
			touch_used = true
			_update_dir()
		elif not t.pressed and t.index == _finger:
			_release()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _finger:
			_knob = d.position
			# 손가락이 멀리 끌려가면 조이스틱 중심도 따라온다
			var off := _knob - _origin
			if off.length() > STICK_RADIUS * 1.5:
				_origin = _knob - off.normalized() * STICK_RADIUS * 1.5
			_update_dir()

# 두 손가락 거리 변화가 25%를 넘을 때마다 줌 한 단계
func _track_pinch(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_touches[t.index] = t.position
		else:
			_touches.erase(t.index)
		_pinch_base = _pinch_dist()
		if _touches.size() >= 2 and _finger != -1:
			_release() # 핀치 시작 → 조이스틱 해제
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if not _touches.has(d.index):
			return
		_touches[d.index] = d.position
		if _touches.size() < 2 or _pinch_base <= 1.0:
			return
		var ratio := _pinch_dist() / _pinch_base
		if ratio > 1.25 or ratio < 0.8:
			zoom_step.emit(1 if ratio > 1.0 else -1)
			_pinch_base = _pinch_dist()

func _pinch_dist() -> float:
	if _touches.size() < 2:
		return 0.0
	var ps: Array = _touches.values()
	return (ps[0] as Vector2).distance_to(ps[1])

# 앱이 백그라운드로 가거나 포커스를 잃으면 손을 뗀 이벤트가 안 올 수 있다 → 조이스틱이 눌린 채 남지 않게 해제
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT \
			or what == NOTIFICATION_APPLICATION_PAUSED:
		_release()

func _release() -> void:
	if not is_inside_tree() or get_tree() == null:
		return
	_finger = -1
	direction = Vector2.ZERO
	queue_redraw()

func _in_stick_area(p: Vector2) -> bool:
	var h := get_viewport_rect().size.y
	return p.y > h * TOP_RESERVED and p.y < h - bottom_reserved()

func _update_dir() -> void:
	var v := (_knob - _origin) / STICK_RADIUS
	direction = Vector2.ZERO if v.length() < DEAD_ZONE else v.limit_length(1.0)
	queue_redraw()

func _draw() -> void:
	if _finger == -1:
		return
	draw_circle(_origin, STICK_RADIUS, Color(0.08, 0.05, 0.14, 0.45))
	draw_arc(_origin, STICK_RADIUS, 0.0, TAU, 32, Color(0.84, 0.68, 0.32, 0.7), 2.0)
	var knob := (_origin + direction * STICK_RADIUS).round()
	draw_circle(knob, 11.0, UiTheme.INK)
	draw_circle(knob, 10.0, Color("7b4dd6"))
	draw_circle(knob + Vector2(-2, -2), 6.0, Color("c79bff"))
	draw_rect(Rect2(knob + Vector2(-5, -5), Vector2(3, 3)), Color("f6f0ff"))
