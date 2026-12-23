# vfx_pool.gd
# 발사·적중·폭발·소멸 / 처치 파열 / 픽셀 파편 / 연쇄 번개선을 풀링해서 재사용한다.
# 그리기: 이펙트마다 노드를 두지 않는다. 스프라이트 노드는 색·투명도가 제각각이면 하나씩 따로 그려지지만
#   (Compatibility 렌더러), 한 노드의 _draw에서 같은 시트로 그리면 한 번에 묶인다.
#   - 이 노드: 가산 블렌드 (링·빛·파편·베기선·번개선)
#   - _bodies: 일반 블렌드 (원소 이펙트 프레임, 두 동강 난 몸통)
# 상한(MAX_SPRITES, MAX_LINES)을 넘으면 가장 오래된 효과를 즉시 회수해 재사용한다.
class_name VfxPool
extends Node2D

const MAX_SPRITES := 220
const MAX_LINES := 48
const LINE_SEGS := 5
const LINE_WIDTH := 1.5

enum Kind { SPARK, BURST, SHARD, FLASH, HALF, SLASH, ANIM, WAVE }
enum Anim { BOOM, HIT, CAST, FIZZLE }

# 시트: art/fx/spell_fx.py. 원소마다 48px 한 줄, 맨 아래 줄은 색을 곱해 쓰는 흰 그림
const SHEET: Texture2D = preload("res://assets/sprites/fx/spell_fx.png")
const ROW_H := 48
const ANIM_ORIGIN: Array[Vector2] = [Vector2(0, 0), Vector2(192, 0), Vector2(192, 24), Vector2(240, 24)]
const ANIM_SIZE: PackedFloat32Array = [48.0, 24.0, 16.0, 16.0]
const ANIM_FRAMES: PackedInt32Array = [4, 4, 3, 3]
const ANIM_LIFE: PackedFloat32Array = [0.24, 0.18, 0.12, 0.15]
const BOOM_RADIUS := 24.0 # 폭발 그림의 반지름. 판정 반경에 맞춰 확대한다 (0.3초 이하라 비정수 허용)
const WAVE_ORIGIN := Vector2(0, 304) # 파동: 위쪽 절반만 있는 40x36 칸, 한 줄에 7칸, 원소마다 4장
const WAVE_CELL := Vector2(40, 36)
const WAVE_COLS := 7
const WAVE_FRAMES := 4
const WAVE_LIFE := 0.24
const WAVE_SNAP := PI / 16.0
const DUAL_WAVE_SCALE := 0.62 # 이중 원소 파동: 둘째 원소가 안쪽에서 한 겹 더 따라 나간다
const REACT_ORIGIN := Vector2(0, 448) # 원소 반응: 32x32 3장씩, 한 줄에 9칸
const REACT_SIZE := 32.0
const REACT_COLS := 9
const REACT_FRAMES := 3
const REACT_LIFE := 0.27
const REACTIONS := {"STEAM": 0, "SHATTER": 1, "FIRESTORM": 2, "LAVA": 3, "THUNDERCLOUD": 4, "PLASMA": 5, "EROSION": 6}
const SRC_RING := Rect2(0, 288, 16, 16)
const SRC_SOFT := Rect2(17, 288, 16, 16)
const SRC_SLASH := Rect2(34, 288, 24, 3)
const SRC_DOT := Rect2(61, 289, 2, 2)

class Fx:
	var idx := 0
	var active := false
	var kind := 0
	var tex: Texture2D
	var src := Rect2()
	var pos := Vector2.ZERO
	var rot := 0.0
	var scale := 1.0
	var color := Color.WHITE
	var alpha := 1.0      # 시작 투명도에 곱하는 값
	var vel := Vector2.ZERO
	var life := 0.0
	var max_life := 1.0
	var scale_from := 1.0
	var scale_to := 1.0
	var spin := 0.0
	var frames := 1
	var frame := 0
	var cell := 0         # 파동: 시트의 첫 칸 번호
	var el2 := -1         # 이중 원소의 둘째 원소 (폭발·파동에 겹쳐 그린다, 자리는 하나만 쓴다)

class LineFx:
	var active := false
	var color := Color.WHITE
	var pts := PackedVector2Array()
	var ang := PackedFloat32Array()
	var length := PackedFloat32Array()
	var life := 0.0
	var max_life := 0.12

var active_sprites := 0
var active_lines := 0
var recycled_total := 0 # 상한 때문에 강제 회수된 수 (HUD/테스트용)
var spawned_this_second := 0
var lite := false # 과부하 상한: 장식(파편·두 동강)을 끈다
var slices := 0   # 두 동강 연출 횟수 (테스트용)

var _fx: Array[Fx] = []
var _free_idx: Array[int] = []
var _lines: Array[LineFx] = []
var _bodies: Node2D
var _shake_cb: Callable
var _rr := 0
var _line_rr := 0
# 이번 프레임에 그릴 목록 (크기 고정, 앞에서부터 개수만큼 유효)
var _adds: Array[Fx] = []
var _anims: Array[Fx] = []
var _halves: Array[Fx] = []
var _add_n := 0
var _anim_n := 0
var _half_n := 0
var _drawn := false
var _bodies_drawn := false
var last_us := 0  # 갱신 + 직전 그리기 시간
var _draw_us := 0
var _body_us := 0

func _ready() -> void:
	var add_mat := CanvasItemMaterial.new()
	add_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = add_mat
	_bodies = Node2D.new()
	_bodies.show_behind_parent = true
	_bodies.draw.connect(_draw_bodies)
	add_child(_bodies)
	for i in range(MAX_SPRITES):
		var f := Fx.new()
		f.idx = i
		_free_idx.append(MAX_SPRITES - 1 - i)
		_fx.append(f)
	_adds.resize(MAX_SPRITES)
	_anims.resize(MAX_SPRITES)
	_halves.resize(MAX_SPRITES)
	for i in range(MAX_LINES):
		var l := LineFx.new()
		l.pts.resize(LINE_SEGS + 1)
		l.ang.resize(LINE_SEGS)
		l.length.resize(LINE_SEGS)
		_lines.append(l)

func set_shake_callback(cb: Callable) -> void:
	_shake_cb = cb

func clear_all() -> void:
	for f in _fx:
		if f.active:
			_free_fx(f)
	for l in _lines:
		if l.active:
			l.active = false
			active_lines -= 1
	# 그리기 목록도 비운다: 멈춘 동안 다시 그려지면 반납된 효과를 그리게 된다
	_add_n = 0
	_anim_n = 0
	_half_n = 0
	queue_redraw()
	_bodies.queue_redraw()

func _acquire() -> Fx:
	if not _free_idx.is_empty():
		return _activate(_fx[_free_idx.pop_back()])
	# 상한 도달: 가장 오래된 효과부터 정리 (가득 찬 동안 라운드로빈 = 오래된 순, O(1))
	var oldest: Fx = _fx[_rr]
	_rr = (_rr + 1) % MAX_SPRITES
	recycled_total += 1
	active_sprites -= 1 # 즉시 재사용 (free 목록에는 넣지 않음)
	return _activate(oldest)

func _activate(f: Fx) -> Fx:
	f.active = true
	f.rot = 0.0
	f.spin = 0.0
	f.alpha = 1.0
	f.el2 = -1
	active_sprites += 1
	spawned_this_second += 1
	return f

func _free_fx(f: Fx) -> void:
	f.active = false
	f.tex = null
	active_sprites -= 1
	_free_idx.append(f.idx)

func _emit(kind: int, tex: Texture2D, src: Rect2, pos: Vector2, color: Color, life: float, s0: float, s1: float, vel := Vector2.ZERO) -> Fx:
	var f := _acquire()
	f.kind = kind
	f.tex = tex
	f.src = src
	f.pos = pos
	f.color = color
	f.scale = s0
	f.vel = vel
	f.life = life
	f.max_life = life
	f.scale_from = s0
	f.scale_to = s1
	return f

# 원소 이펙트 프레임 재생 (일반 블렌드, 투명도 변화 없음)
func _play(anim: int, element: int, pos: Vector2, scale_mult := 1.0) -> Fx:
	var sz := ANIM_SIZE[anim]
	var at := ANIM_ORIGIN[anim]
	at.y += element * ROW_H
	var f := _emit(Kind.ANIM, SHEET, Rect2(at, Vector2(sz, sz)), pos.round(), Color.WHITE, ANIM_LIFE[anim], scale_mult, scale_mult)
	f.frames = ANIM_FRAMES[anim]
	f.frame = 0
	return f

# 풀이 80% 이상 차면 파편 같은 장식용 효과는 생략한다 (링/플래시 같은 핵심 타격감은 유지)
func _busy() -> bool:
	return lite or active_sprites >= int(MAX_SPRITES * 0.8)

func hit(pos: Vector2, element: int, pal: Array, big := false) -> void:
	_play(Anim.HIT, element, pos, 1.5 if big else 1.0)
	_hit_shards(pos, pal, big)

func _hit_shards(pos: Vector2, pal: Array, big: bool) -> void:
	if _busy():
		return
	for i in range(2 if not big else 4):
		var a := randf() * TAU
		_emit(Kind.SHARD, SHEET, SRC_DOT, pos, pal[0], randf_range(0.12, 0.22), 1.0, 0.5, Vector2.from_angle(a) * randf_range(60.0, 140.0))

# 원소 반응: 적중 효과를 대신한다 (개수가 늘지 않게). radius = 그림이 덮을 반경
func react(pos: Vector2, reaction: String, pal: Array, radius := 16.0) -> void:
	var cell: int = REACTIONS[reaction] * REACT_FRAMES
	var s := radius * 2.0 / REACT_SIZE
	# 칸이 한 줄 안에서 이어지므로(9칸 = 3종) 일반 프레임 재생과 같은 방식으로 넘긴다
	var at := REACT_ORIGIN + Vector2(cell % REACT_COLS, cell / REACT_COLS) * REACT_SIZE
	var f := _emit(Kind.ANIM, SHEET, Rect2(at, Vector2(REACT_SIZE, REACT_SIZE)), pos.round(), Color.WHITE, REACT_LIFE, s, s)
	f.frames = REACT_FRAMES
	f.frame = 0
	_hit_shards(pos, pal, false)

func boom(pos: Vector2, element: int, radius: float, element2 := -1) -> void:
	_play(Anim.BOOM, element, pos, radius / BOOM_RADIUS).el2 = element2

# 파동: 시전 위치에서 부채꼴로 밀려나간다
func wave(pos: Vector2, dir: Vector2, element: int, radius: float, element2 := -1) -> void:
	var s := radius / WAVE_CELL.x
	var f := _emit(Kind.WAVE, SHEET, Rect2(WAVE_ORIGIN, WAVE_CELL), pos.round(), Color.WHITE, WAVE_LIFE, s, s)
	f.rot = snappedf(dir.angle(), WAVE_SNAP)
	f.frames = WAVE_FRAMES
	f.frame = 0
	f.cell = element * WAVE_FRAMES
	f.el2 = element2

# 발사 빛·소멸은 장식이라 풀이 붐비면 생략한다
func cast(pos: Vector2, element: int) -> void:
	if not _busy():
		_play(Anim.CAST, element, pos)

func fizzle(pos: Vector2, element: int) -> void:
	if not _busy():
		_play(Anim.FIZZLE, element, pos)

func kill_burst(pos: Vector2, pal: Array, dir: Vector2, power := 1.0, body: Texture2D = null) -> void:
	# '썰리는' 느낌: 베는 선 + 두 동강 난 몸통 + 큰 링 + 순간 플래시 + 타격 방향으로 쏟아지는 파편
	var cut := randf_range(-0.35, 0.35) # 거의 수평으로 베인다 (몸통 위/아래 반쪽과 맞춘다)
	var sl := _emit(Kind.SLASH, SHEET, SRC_SLASH, pos, Color(1, 1, 1, 1), 0.09, 0.8 * power, 1.7 * power)
	sl.rot = cut
	if body and not _busy():
		_slice(pos, body, dir, cut, power)
	if not _busy(): # 가산 블렌드라 여러 마리가 겹쳐 죽으면 하얗게 뭉친다 → 절반 밝기, 붐비면 생략
		_emit(Kind.FLASH, SHEET, SRC_SOFT, pos, (pal[1] as Color) * 0.45, 0.1, 1.2 * power, 1.8 * power)
	_emit(Kind.BURST, SHEET, SRC_RING, pos, pal[0], 0.28, 0.5, 2.0 * power)
	var base_a := dir.angle() if dir.length_squared() > 0.0 else randf() * TAU
	var shards := int(6 * power) if not _busy() else 2
	for i in range(shards):
		var a := base_a + randf_range(-1.1, 1.1)
		var c: Color = pal[i % 3]
		_emit(Kind.SHARD, SHEET, SRC_DOT, pos, c, randf_range(0.25, 0.45), randf_range(1.0, 1.6), 0.3, Vector2.from_angle(a) * randf_range(80.0, 220.0))
	if power > 1.2 and _shake_cb.is_valid():
		_shake_cb.call(3.0)

# 적 텍스처를 위/아래 반쪽으로 잘라 서로 반대로 미끄러지며 사라지게 한다 (스프라이트 2개)
func _slice(pos: Vector2, body: Texture2D, dir: Vector2, cut: float, power: float) -> void:
	var w := float(body.get_width())
	var h := float(body.get_height())
	var n := Vector2.from_angle(cut - PI * 0.5) # 베는 선의 위쪽 법선
	var drift := dir.normalized() * 30.0 if dir.length_squared() > 0.0 else Vector2.ZERO
	for k in range(2):
		var top := k == 0
		var f := _emit(Kind.HALF, body, Rect2(0, 0 if top else h * 0.5, w, h * 0.5), pos + n * (h * 0.25) * (1.0 if top else -1.0), Color.WHITE,
			0.32, 1.0, 0.85, drift + n * (70.0 if top else -55.0) * power)
		f.rot = cut
		f.spin = -2.5 if top else 2.0
	slices += 1

func chain(a: Vector2, b: Vector2, color: Color) -> void:
	var lf: LineFx = null
	if active_lines < MAX_LINES:
		for l in _lines:
			if not l.active:
				lf = l
				break
	if lf == null:
		lf = _lines[_line_rr] # 가득 참: 라운드로빈 회수
		_line_rr = (_line_rr + 1) % MAX_LINES
		recycled_total += 1
	else:
		active_lines += 1
	lf.active = true
	lf.life = lf.max_life
	lf.color = color
	# 번개 지그재그: 마디의 각도·길이는 여기서 한 번만 계산한다
	var n := (b - a).orthogonal().normalized()
	lf.pts[0] = a
	for i in range(1, LINE_SEGS):
		lf.pts[i] = a.lerp(b, float(i) / LINE_SEGS) + n * randf_range(-5.0, 5.0)
	lf.pts[LINE_SEGS] = b
	for i in range(LINE_SEGS):
		var d := lf.pts[i + 1] - lf.pts[i]
		lf.ang[i] = d.angle()
		lf.length[i] = d.length()

func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_step(delta)
	# 그릴 것이 있거나, 직전 프레임에 그린 것을 지워야 할 때만 다시 그린다
	var any := _add_n > 0 or active_lines > 0
	if any or _drawn:
		queue_redraw()
	else:
		_draw_us = 0
	_drawn = any
	any = _anim_n > 0 or _half_n > 0
	if any or _bodies_drawn:
		_bodies.queue_redraw()
	else:
		_body_us = 0
	_bodies_drawn = any
	last_us = Time.get_ticks_usec() - t0 + _draw_us + _body_us

func _step(delta: float) -> void:
	delta *= HitStop.scale
	_add_n = 0
	_anim_n = 0
	_half_n = 0
	for f in _fx:
		if not f.active:
			continue
		f.life -= delta
		if f.life <= 0.0:
			_free_fx(f)
			continue
		var t := 1.0 - f.life / f.max_life
		if f.kind == Kind.ANIM or f.kind == Kind.WAVE:
			f.frame = mini(f.frames - 1, int(t * f.frames))
			_anims[_anim_n] = f
			_anim_n += 1
			continue
		f.scale = lerpf(f.scale_from, f.scale_to, t)
		f.alpha = 1.0 - t * t
		if f.kind == Kind.SHARD or f.kind == Kind.HALF:
			f.pos += f.vel * delta
			f.vel *= 0.9
			f.rot += f.spin * delta
		if f.kind == Kind.HALF:
			_halves[_half_n] = f
			_half_n += 1
		else:
			_adds[_add_n] = f
			_add_n += 1
	if active_lines == 0:
		return
	for l in _lines:
		if not l.active:
			continue
		l.life -= delta
		if l.life <= 0.0:
			l.active = false
			active_lines -= 1

func _draw() -> void:
	var t0 := Time.get_ticks_usec()
	for i in range(_add_n):
		var f := _adds[i]
		var c := f.color
		c.a = f.alpha
		var size := f.src.size * f.scale
		if f.rot == 0.0:
			draw_texture_rect_region(f.tex, Rect2(f.pos - size * 0.5, size), f.src, c)
		else:
			draw_set_transform(f.pos, f.rot)
			draw_texture_rect_region(f.tex, Rect2(size * -0.5, size), f.src, c)
			draw_set_transform(Vector2.ZERO)
	if active_lines > 0:
		for l in _lines:
			if not l.active:
				continue
			var c := l.color
			c.a = l.life / l.max_life
			for k in range(LINE_SEGS):
				draw_set_transform(l.pts[k], l.ang[k])
				draw_texture_rect_region(SHEET, Rect2(0.0, LINE_WIDTH * -0.5, l.length[k], LINE_WIDTH), SRC_DOT, c)
		draw_set_transform(Vector2.ZERO)
	_draw_us = Time.get_ticks_usec() - t0

func _draw_bodies() -> void:
	var t0 := Time.get_ticks_usec()
	for i in range(_half_n):
		var f := _halves[i]
		var c := f.color
		c.a = f.alpha
		var size := f.src.size * f.scale
		_bodies.draw_set_transform(f.pos, f.rot)
		_bodies.draw_texture_rect_region(f.tex, Rect2(size * -0.5, size), f.src, c)
	if _half_n > 0:
		_bodies.draw_set_transform(Vector2.ZERO)
	for i in range(_anim_n):
		var f := _anims[i]
		var size := f.src.size * f.scale
		var src := f.src
		if f.kind == Kind.WAVE:
			_bodies.draw_set_transform(f.pos, f.rot)
			_draw_wave(f.cell + f.frame, size)
			if f.el2 >= 0:
				_draw_wave(f.el2 * WAVE_FRAMES + f.frame, size * DUAL_WAVE_SCALE)
			_bodies.draw_set_transform(Vector2.ZERO)
			continue
		src.position.x += f.frame * src.size.x
		_bodies.draw_texture_rect_region(SHEET, Rect2(f.pos - size * 0.5, size), src)
		if f.el2 >= 0: # 폭발 안쪽에 둘째 원소의 절반 크기 터짐 (적중 그림 재사용)
			var sz2 := ANIM_SIZE[Anim.HIT]
			var at2 := ANIM_ORIGIN[Anim.HIT] + Vector2(f.frame * sz2, f.el2 * ROW_H)
			_bodies.draw_texture_rect_region(SHEET, Rect2(f.pos - size * 0.25, size * 0.5), Rect2(at2, Vector2(sz2, sz2)))
	_body_us = Time.get_ticks_usec() - t0

func _draw_wave(cell: int, size: Vector2) -> void:
	var src := Rect2(WAVE_ORIGIN + Vector2(cell % WAVE_COLS, cell / WAVE_COLS) * WAVE_CELL, WAVE_CELL)
	_bodies.draw_texture_rect_region(SHEET, Rect2(0.0, -size.y, size.x, size.y), src)
	_bodies.draw_texture_rect_region(SHEET, Rect2(0.0, 0.0, size.x, -size.y), src) # 아래쪽 절반 = 뒤집기
