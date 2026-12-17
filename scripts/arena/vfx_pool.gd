# vfx_pool.gd
# 타격 스파크 / 처치 파열 / 픽셀 파편 / 폭발 플래시 / 연쇄 번개선을 풀링해서 재사용한다.
# 상한(MAX_SPRITES, MAX_LINES)을 넘으면 가장 오래된 효과를 즉시 회수해 재사용한다.
class_name VfxPool
extends Node2D

const MAX_SPRITES := 220
const MAX_LINES := 48

enum Kind { SPARK, BURST, SHARD, FLASH, HALF, SLASH }

class Fx:
	var idx := 0
	var active := false
	var kind := 0
	var sprite: Sprite2D
	var vel := Vector2.ZERO
	var life := 0.0
	var max_life := 1.0
	var scale_from := 1.0
	var scale_to := 1.0
	var order := 0
	var spin := 0.0

class LineFx:
	var active := false
	var line: Line2D
	var life := 0.0
	var max_life := 0.12
	var order := 0

var active_sprites := 0
var active_lines := 0
var recycled_total := 0 # 상한 때문에 강제 회수된 수 (HUD/테스트용)
var spawned_this_second := 0
var lite := false # 과부하 상한: 장식(파편·두 동강)을 끈다
var slices := 0   # 두 동강 연출 횟수 (테스트용)

var _fx: Array[Fx] = []
var _free_idx: Array[int] = []
var _lines: Array[LineFx] = []
var _order := 0
var _tex_ring: ImageTexture
var _tex_dot: ImageTexture
var _tex_soft: ImageTexture
var _tex_slash: ImageTexture
var _add_mat: CanvasItemMaterial
var _shake_cb: Callable
var _rr := 0
var _line_rr := 0
var last_us := 0

func _ready() -> void:
	_tex_ring = _bake_ring(16)
	_tex_dot = _bake_dot()
	_tex_soft = _bake_soft(16)
	_tex_slash = _bake_slash()
	_add_mat = CanvasItemMaterial.new()
	_add_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	for i in range(MAX_SPRITES):
		var f := Fx.new()
		f.idx = i
		_free_idx.append(MAX_SPRITES - 1 - i)
		f.sprite = Sprite2D.new()
		f.sprite.visible = false
		f.sprite.material = _add_mat
		add_child(f.sprite)
		_fx.append(f)
	for i in range(MAX_LINES):
		var l := LineFx.new()
		l.line = Line2D.new()
		l.line.width = 1.5
		l.line.visible = false
		l.line.material = _add_mat
		add_child(l.line)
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
			l.line.visible = false
			active_lines -= 1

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
	_order += 1
	f.order = _order
	f.active = true
	f.sprite.visible = true
	f.sprite.rotation = 0.0
	f.sprite.region_enabled = false
	f.sprite.material = _add_mat
	f.spin = 0.0
	active_sprites += 1
	spawned_this_second += 1
	return f

func _free_fx(f: Fx) -> void:
	f.active = false
	f.sprite.visible = false
	active_sprites -= 1
	_free_idx.append(f.idx)

func _emit(kind: int, tex: Texture2D, pos: Vector2, color: Color, life: float, s0: float, s1: float, vel := Vector2.ZERO) -> Fx:
	var f := _acquire()
	f.kind = kind
	f.sprite.texture = tex
	f.sprite.position = pos
	f.sprite.modulate = color
	f.sprite.scale = Vector2.ONE * s0
	f.vel = vel
	f.life = life
	f.max_life = life
	f.scale_from = s0
	f.scale_to = s1
	return f

# 풀이 80% 이상 차면 파편 같은 장식용 효과는 생략한다 (링/플래시 같은 핵심 타격감은 유지)
func _busy() -> bool:
	return lite or active_sprites >= int(MAX_SPRITES * 0.8)

func spark(pos: Vector2, pal: Array, big := false) -> void:
	_emit(Kind.SPARK, _tex_ring, pos, pal[1], 0.14, 0.3, 1.1 if big else 0.75)
	if _busy():
		return
	for i in range(2 if not big else 4):
		var a := randf() * TAU
		_emit(Kind.SHARD, _tex_dot, pos, pal[0], randf_range(0.12, 0.22), 1.0, 0.5, Vector2.from_angle(a) * randf_range(60.0, 140.0))

func kill_burst(pos: Vector2, pal: Array, dir: Vector2, power := 1.0, body: Texture2D = null) -> void:
	# '썰리는' 느낌: 베는 선 + 두 동강 난 몸통 + 큰 링 + 순간 플래시 + 타격 방향으로 쏟아지는 파편
	var cut := randf_range(-0.35, 0.35) # 거의 수평으로 베인다 (몸통 위/아래 반쪽과 맞춘다)
	var sl := _emit(Kind.SLASH, _tex_slash, pos, Color(1, 1, 1, 1), 0.09, 0.8 * power, 1.7 * power)
	sl.sprite.rotation = cut
	if body and not _busy():
		_slice(pos, body, dir, cut, power)
	_emit(Kind.FLASH, _tex_soft, pos, Color(pal[1], 0.9), 0.1, 1.2 * power, 1.8 * power)
	_emit(Kind.BURST, _tex_ring, pos, pal[0], 0.28, 0.5, 2.0 * power)
	var base_a := dir.angle() if dir.length_squared() > 0.0 else randf() * TAU
	var shards := int(6 * power) if not _busy() else 2
	for i in range(shards):
		var a := base_a + randf_range(-1.1, 1.1)
		var c: Color = pal[i % 3]
		_emit(Kind.SHARD, _tex_dot, pos, c, randf_range(0.25, 0.45), randf_range(1.0, 1.6), 0.3, Vector2.from_angle(a) * randf_range(80.0, 220.0))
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
		var f := _emit(Kind.HALF, body, pos + n * (h * 0.25) * (1.0 if top else -1.0), Color.WHITE,
			0.32, 1.0, 0.85, drift + n * (70.0 if top else -55.0) * power)
		f.sprite.material = null # 몸통은 일반 블렌드 (가산하면 하얗게 뜬다)
		f.sprite.region_enabled = true
		f.sprite.region_rect = Rect2(0, 0 if top else h * 0.5, w, h * 0.5)
		f.sprite.rotation = cut
		f.spin = -2.5 if top else 2.0
	slices += 1

func flash(pos: Vector2, tex: Texture2D, color: Color, radius: float, life := 0.18, rot := 0.0) -> void:
	var tex_px := float(tex.get_width())
	var s := radius * 2.0 / tex_px
	var f := _emit(Kind.FLASH, tex, pos, color, life, s * 0.7, s)
	f.sprite.rotation = rot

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
	_order += 1
	lf.order = _order
	lf.active = true
	lf.life = lf.max_life
	lf.line.visible = true
	lf.line.default_color = color
	lf.line.clear_points()
	# 번개 지그재그
	var segs := 5
	var n := (b - a).orthogonal().normalized()
	lf.line.add_point(a)
	for i in range(1, segs):
		var t := float(i) / segs
		lf.line.add_point(a.lerp(b, t) + n * randf_range(-5.0, 5.0))
	lf.line.add_point(b)

func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_step(delta)
	last_us = Time.get_ticks_usec() - t0

func _step(delta: float) -> void:
	delta *= HitStop.scale
	for f in _fx:
		if not f.active:
			continue
		f.life -= delta
		if f.life <= 0.0:
			_free_fx(f)
			continue
		var t := 1.0 - f.life / f.max_life
		f.sprite.scale = Vector2.ONE * lerpf(f.scale_from, f.scale_to, t)
		f.sprite.modulate.a = 1.0 - t * t
		if f.kind == Kind.SHARD or f.kind == Kind.HALF:
			f.sprite.position += f.vel * delta
			f.vel *= 0.9
			f.sprite.rotation += f.spin * delta
	for l in _lines:
		if not l.active:
			continue
		l.life -= delta
		if l.life <= 0.0:
			l.active = false
			l.line.visible = false
			active_lines -= 1
		else:
			l.line.modulate.a = l.life / l.max_life

static func _bake_ring(s: int) -> ImageTexture:
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := (s - 1) * 0.5
	for y in s:
		for x in s:
			var d := Vector2(x - c, y - c).length() / (s * 0.5)
			if d >= 0.7 and d <= 0.95:
				img.set_pixel(x, y, Color.WHITE)
	return ImageTexture.create_from_image(img)

# 베는 선: 가운데가 가장 밝고 양끝이 가늘어지는 24x3 픽셀
static func _bake_slash() -> ImageTexture:
	var img := Image.create(24, 3, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for x in 24:
		var edge := absf(x - 11.5) / 12.0
		img.set_pixel(x, 1, Color(1, 1, 1, 1.0 - edge * 0.5))
		if edge < 0.55:
			img.set_pixel(x, 0, Color(1, 1, 1, 0.45))
			img.set_pixel(x, 2, Color(1, 1, 1, 0.45))
	return ImageTexture.create_from_image(img)

static func _bake_dot() -> ImageTexture:
	var img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	return ImageTexture.create_from_image(img)

static func _bake_soft(s: int) -> ImageTexture:
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := (s - 1) * 0.5
	for y in s:
		for x in s:
			var d := Vector2(x - c, y - c).length() / (s * 0.5)
			if d <= 1.0:
				# 픽셀아트 느낌을 위해 3단계로 양자화한 원형 글로우
				var a := 1.0 if d < 0.4 else (0.6 if d < 0.7 else 0.25)
				img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)
