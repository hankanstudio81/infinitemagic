# hud_bars.gd
# 상단 경험치 바 + 레벨, 과부하 게이지(SpellRuntime.SHOW_OVERLOAD일 때만), 처치 콤보 카운터.
# 노드 하나의 _draw()로 그린다 (Label/ProgressBar 여러 개보다 가볍다).
class_name HudBars
extends Control

const WARN := 70.0       # 과부하 경고 구간 시작 (게이지 %)
const XP_COLOR := Color(0.36, 0.78, 1.0)

var level := 1
var xp_ratio := 0.0
var overload := 0.0      # 0~100
var fx_rate := 0         # 최근 1초 생성 수
var threshold := 150
var meltdown := false
var combo := 0
var boss_ratio := -1.0   # 보스 체력 비율 (없으면 -1)
var boss_name := ""
var _combo_pop := 0.0
var _t := 0.0
var _font: Font

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font

func bump_combo(n: int) -> void:
	if n > combo:
		_combo_pop = 1.0
	combo = n

func _process(delta: float) -> void:
	_t += delta
	_combo_pop = maxf(0.0, _combo_pop - delta * 5.0)
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	# 경험치 바 (맨 위 전체 폭)
	draw_rect(Rect2(0, 0, w, 5), Color(0, 0, 0, 0.6))
	draw_rect(Rect2(0, 0, w * clampf(xp_ratio, 0.0, 1.0), 5), XP_COLOR)
	draw_rect(Rect2(0, 4, w, 1), Color(0, 0, 0, 0.5))
	_text(Vector2(6, 16), "Lv %d" % level, 11, Color.WHITE)

	var bw := clampf(w * 0.42, 120.0, 260.0)
	var bx := (w - bw) * 0.5
	var by := 9.0
	if SpellRuntime.SHOW_OVERLOAD:
		_draw_overload(w, h, bw, bx, by)

	# 보스 체력바 (상단 가운데, 과부하 게이지가 보이면 그 아래)
	if boss_ratio >= 0.0:
		var yb := by + (24.0 if SpellRuntime.SHOW_OVERLOAD else 0.0)
		draw_rect(Rect2(bx - 1, yb - 1, bw + 2, 7), Color(0, 0, 0, 0.75))
		draw_rect(Rect2(bx, yb, bw * clampf(boss_ratio, 0.0, 1.0), 5), Color(1.0, 0.18, 0.39))
		_text(Vector2(bx, yb + 15), boss_name, 10, Color(1.0, 0.6, 0.7))

	# 처치 콤보 (5 이상일 때)
	if combo >= 5:
		var s := int(12 + 6 * _combo_pop + mini(combo, 200) / 25)
		var txt := "%d 연속 베기" % combo
		var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, s).x
		var cc := Color(1, 1, 1).lerp(Color(1.0, 0.85, 0.3), clampf(combo / 60.0, 0.0, 1.0))
		_text(Vector2(w - tw - 8.0, 72.0), txt, s, cc) # 오른쪽 위 (모드 버튼 아래, 왼쪽 HUD 글자와 겹치지 않게)

# 과부하 게이지(상단 가운데)와 경고 때 화면 가장자리 붉은 테두리
func _draw_overload(w: float, h: float, bw: float, bx: float, by: float) -> void:
	var g := clampf(overload / 100.0, 0.0, 1.0)
	var col := Color(0.5, 1.0, 0.55).lerp(Color(1.0, 0.85, 0.2), clampf(g / 0.7, 0.0, 1.0))
	if overload >= WARN:
		col = Color(1.0, 0.3, 0.3)
	var pulse := 0.5 + 0.5 * sin(_t * (18.0 if meltdown else 10.0))
	draw_rect(Rect2(bx - 1, by - 1, bw + 2, 8), Color(0, 0, 0, 0.7))
	draw_rect(Rect2(bx, by, bw * g, 6), col if not meltdown else col.lerp(Color.WHITE, pulse * 0.6))
	draw_rect(Rect2(bx + bw * WARN / 100.0, by - 2, 1, 10), Color(1, 1, 1, 0.8)) # 경고 눈금
	var label := "과부하 초당 %d" % fx_rate
	if meltdown:
		label = "과부하 최대!"
	elif overload >= WARN:
		label = "과부하 경고!  초당 %d" % fx_rate
	var lc := Color.WHITE if overload < WARN else Color(1.0, 0.75 + 0.25 * pulse, 0.75 + 0.25 * pulse)
	_text(Vector2(bx, by + 17), label, 10, lc)
	if fx_rate > threshold and not meltdown:
		_text(Vector2(bx + bw - 36, by + 15), "> %d" % threshold, 7, Color(1, 0.6, 0.4))
	if overload >= WARN:
		var a := (0.18 + 0.25 * pulse) * (1.6 if meltdown else 1.0)
		var t := 6.0 if not meltdown else 10.0
		var vc := Color(1, 0.1, 0.15, a)
		draw_rect(Rect2(0, 0, w, t), vc)
		draw_rect(Rect2(0, h - t, w, t), vc)
		draw_rect(Rect2(0, 0, t, h), vc)
		draw_rect(Rect2(w - t, 0, t, h), vc)

func _text(at: Vector2, s: String, fs: int, c: Color) -> void:
	draw_string_outline(_font, at, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 3, Color(0, 0, 0, c.a))
	draw_string(_font, at, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)
