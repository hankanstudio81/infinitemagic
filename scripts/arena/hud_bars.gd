# hud_bars.gd
# 전투 HUD: 경험치 바, 레벨, 체력, 시간·처치 수, 보스 체력, 처치 콤보, 과부하 게이지(SpellRuntime.SHOW_OVERLOAD일 때만).
# 노드 하나의 _draw()로 그린다 (Label/ProgressBar 여러 개보다 가볍다).
# 값이 실제로 바뀌어 화면이 달라질 때만 다시 그린다. 문자열도 숫자가 바뀔 때만 만든다.
class_name HudBars
extends Control

const WARN := 70.0       # 과부하 경고 구간 시작 (게이지 %)
const LOW_HP := 0.3      # 이 아래로 떨어지면 체력 막대가 위험색
const HP_W := 116.0
const COMBO_FROM := 5    # 이 수부터 콤보를 보여준다
const COMBO_GOLD := Color(1.0, 0.85, 0.3)
const BOSS_TEXT := Color("ff9ab5")

# ---- 과부하 (숨겨 둔 기능. 켜져 있을 때만 매 프레임 그린다)
var overload := 0.0      # 0~100
var fx_rate := 0         # 최근 1초 생성 수
var threshold := 150
var meltdown := false

var boss_name := ""
var _combo := 0
var _combo_text := ""
var _combo_pop := 0.0
var _t := 0.0

# 화면에 보이는 값 (픽셀·정수 단위로 줄여서 비교한다)
var _level := -1
var _xp_px := -1
var _hp := -1
var _hp_max := 1
var _sec := -1
var _kills := -1
var _boss_px := -1
var _god := false
var _level_text := ""
var _hp_text := ""
var _time_text := ""
var _kill_text := ""

var _r_heart := UiTheme.icon_region("heart")
var _r_clock := UiTheme.icon_region("clock")
var _r_skull := UiTheme.icon_region("skull")
var _r_crown := UiTheme.icon_region("crown")

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func set_level(level: int, xp_ratio: float) -> void:
	var px := int(size.x * clampf(xp_ratio, 0.0, 1.0))
	if px != _xp_px:
		_xp_px = px
		queue_redraw()
	if level != _level:
		_level = level
		_level_text = str(level)
		queue_redraw()

func set_hp(hp: float, max_hp: float, god: bool) -> void:
	var v := maxi(0, ceili(hp))
	if v == _hp and god == _god and int(max_hp) == _hp_max:
		return
	_hp = v
	_hp_max = int(max_hp)
	_god = god
	_hp_text = "%d / %d" % [_hp, _hp_max]
	queue_redraw()

func set_run(seconds: float, kills: int) -> void:
	var s := int(seconds)
	if s != _sec:
		_sec = s
		_time_text = Progress.time_text(seconds)
		queue_redraw()
	if kills != _kills:
		_kills = kills
		_kill_text = str(kills)
		queue_redraw()

# ratio < 0 이면 보스 없음
func set_boss(ratio: float) -> void:
	var px := -1 if ratio < 0.0 else ceili(clampf(ratio, 0.0, 1.0) * _boss_rect().size.x)
	if px != _boss_px:
		_boss_px = px
		queue_redraw()

func set_combo(n: int) -> void:
	if n == _combo:
		return
	if n >= COMBO_FROM:
		_combo_text = "%d 연속 베기" % n
		if n > _combo:
			_combo_pop = 1.0
	if n >= COMBO_FROM or _combo >= COMBO_FROM:
		queue_redraw()
	_combo = n

func _process(delta: float) -> void:
	if _combo_pop > 0.0:
		_combo_pop = maxf(0.0, _combo_pop - delta * 5.0)
		queue_redraw()
	if SpellRuntime.SHOW_OVERLOAD:
		_t += delta
		queue_redraw()

# 세로 화면: 왼쪽 위 정보 아래에 넓게 / 가로 화면: 위쪽 가운데
func _boss_rect() -> Rect2:
	if size.y > size.x:
		return Rect2(24, 76, size.x - 48, 14)
	var w := clampf(size.x * 0.36, 160.0, 260.0)
	return Rect2(floorf((size.x - w) * 0.5), 28, w, 14)

func _draw() -> void:
	var w := size.x
	# 경험치 바 (맨 위 전체 폭)
	UiTheme.draw_bar(self, Rect2(-2, -2, w + 4, 12), _xp_px / maxf(1.0, w), UiTheme.Fill.XP)
	# 레벨 칸 + 체력
	UiTheme.slot().draw(get_canvas_item(), Rect2(5, 13, 28, 28))
	_text(UiFont.F7, Vector2(5, 24), "LV", 8, UiTheme.MUTED, 28.0)
	_text(UiFont.F11, Vector2(5, 36), _level_text, 12, UiTheme.GOLD, 28.0)
	var ratio := float(_hp) / float(_hp_max)
	UiTheme.draw_bar(self, Rect2(40, 13, HP_W, 14), ratio, UiTheme.Fill.HP_LOW if ratio < LOW_HP else UiTheme.Fill.HP)
	_icon(_r_heart, Vector2(35, 14))
	# 막대 안 작은 숫자는 외곽선이 획을 메우므로 그림자만
	draw_string(UiFont.F7, Vector2(47, 24), _hp_text, HORIZONTAL_ALIGNMENT_CENTER, HP_W - 8.0, 8, UiTheme.INK)
	draw_string(UiFont.F7, Vector2(46, 23), _hp_text, HORIZONTAL_ALIGNMENT_CENTER, HP_W - 8.0, 8, UiTheme.TEXT)
	if _god:
		_text(UiFont.F9, Vector2(44 + HP_W, 24), "무적", 10, UiTheme.CYAN)
	# 시간 / 처치
	_icon(_r_clock, Vector2(37, 29))
	_text(UiFont.F11, Vector2(52, 40), _time_text, 12, UiTheme.TEXT)
	_icon(_r_skull, Vector2(93, 29))
	_text(UiFont.F11, Vector2(107, 40), _kill_text, 12, UiTheme.TEXT)

	# 보스 체력바
	if _boss_px >= 0:
		var br := _boss_rect()
		UiTheme.draw_bar(self, br, _boss_px / br.size.x, UiTheme.Fill.BOSS)
		_icon(_r_crown, Vector2(br.position.x - 5, br.position.y + 1))
		_text(UiFont.F9, Vector2(br.position.x, br.position.y - 3), boss_name, 10, BOSS_TEXT, br.size.x)

	# 처치 콤보 (오른쪽 위 버튼 아래). 커지는 효과는 배율로만 준다 → 글자를 새로 굽지 않는다
	if _combo >= COMBO_FROM:
		var fs := 24 if _combo >= 100 else 12
		var tw := UiFont.F11.get_string_size(_combo_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var y := 114.0 if size.y > size.x else 74.0
		var s := 1.0 + 0.35 * _combo_pop
		draw_set_transform(Vector2(w - 8.0, y), 0.0, Vector2(s, s))
		_text(UiFont.F11, Vector2(-tw, 0), _combo_text, fs, Color.WHITE.lerp(COMBO_GOLD, clampf(_combo / 60.0, 0.0, 1.0)))
		draw_set_transform(Vector2.ZERO)

	if SpellRuntime.SHOW_OVERLOAD:
		var bw := clampf(w * 0.42, 120.0, 260.0)
		_draw_overload(w, size.y, bw, (w - bw) * 0.5, 50.0)

# 과부하 게이지와 경고 때 화면 가장자리 붉은 테두리
func _draw_overload(w: float, h: float, bw: float, bx: float, by: float) -> void:
	var g := clampf(overload / 100.0, 0.0, 1.0)
	var pulse := 0.5 + 0.5 * sin(_t * (18.0 if meltdown else 10.0))
	UiTheme.draw_bar(self, Rect2(bx, by, bw, 12), g, UiTheme.Fill.BOSS if overload >= WARN else UiTheme.Fill.HP)
	draw_rect(Rect2(bx + bw * WARN / 100.0, by - 1, 1, 14), Color(1, 1, 1, 0.8)) # 경고 눈금
	var label := "과부하 초당 %d" % fx_rate
	if meltdown:
		label = "과부하 최대!"
	elif overload >= WARN:
		label = "과부하 경고!  초당 %d" % fx_rate
	var lc := Color.WHITE if overload < WARN else Color(1.0, 0.75 + 0.25 * pulse, 0.75 + 0.25 * pulse)
	_text(UiFont.F9, Vector2(bx, by + 23), label, 10, lc)
	if fx_rate > threshold and not meltdown:
		_text(UiFont.F7, Vector2(bx + bw - 36, by + 22), "> %d" % threshold, 8, Color(1, 0.6, 0.4))
	if overload >= WARN:
		var a := (0.18 + 0.25 * pulse) * (1.6 if meltdown else 1.0)
		var t := 6.0 if not meltdown else 10.0
		var vc := Color(1, 0.1, 0.15, a)
		draw_rect(Rect2(0, 0, w, t), vc)
		draw_rect(Rect2(0, h - t, w, t), vc)
		draw_rect(Rect2(0, 0, t, h), vc)
		draw_rect(Rect2(w - t, 0, t, h), vc)

func _icon(region: Rect2, at: Vector2) -> void:
	draw_texture_rect_region(UiTheme.SHEET, Rect2(at, region.size), region)

# center_w > 0 이면 그 폭의 가운데에 쓴다
func _text(font: Font, at: Vector2, s: String, fs: int, c: Color, center_w := -1.0) -> void:
	var al := HORIZONTAL_ALIGNMENT_CENTER if center_w > 0.0 else HORIZONTAL_ALIGNMENT_LEFT
	draw_string_outline(font, at, s, al, center_w, fs, 2, UiTheme.INK)
	draw_string(font, at, s, al, center_w, fs, c)
