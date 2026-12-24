# damage_popups.gd
# 데미지 숫자 팝업 풀. 노드를 팝업마다 만들지 않고, 미리 잡아둔 슬롯을 재사용하며
# 노드 하나의 _draw()로 전부 그린다 (웹에서 Label 수백 개보다 훨씬 가볍다).
class_name DamagePopups
extends Node2D

const MAX_POPUPS := 150
const LIFE := 0.6

class PopEntry:
	var active := false
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var life := 0.0
	var text := ""
	var color := Color.WHITE
	var size := 8
	var font: Font = UiFont.F7
	var width := 0.0 # 생성 시 한 번만 측정 (매 프레임 문자열 폭 계산 제거)
	var order := 0
	var pop := 0.4   # 등장 순간 확대량
	var shake := false

var active_count := 0
var recycled_total := 0

var _pool: Array[PopEntry] = []
var _free: Array[int] = []
var _order := 0
var _rr := 0
var dropped_small := 0
var last_us := 0
var draw_us := 0
var lite := false # 과부하 상한: 치명타·처치 숫자만 보여준다

func _ready() -> void:
	for i in range(MAX_POPUPS):
		_pool.append(PopEntry.new())
		_free.append(MAX_POPUPS - 1 - i)

func clear_all() -> void:
	_free.clear()
	for i in range(MAX_POPUPS):
		_pool[i].active = false
		_free.append(MAX_POPUPS - 1 - i)
	active_count = 0
	queue_redraw()

# small = 도트 피해 등 작은 숫자, crit = 크게 + 흔들림, kill = 마무리 일격 (밝게 + 크게 튐)
func spawn(pos: Vector2, amount: float, color: Color, crit := false, small := false, kill := false) -> void:
	if lite and not crit and not kill:
		dropped_small += 1
		return
	var p := _spawn_entry(pos, amount, color, crit, small)
	if p == null:
		return
	if crit:
		p.pop = 0.9
		p.shake = true
	elif kill:
		p.pop = 0.65
		_set_size(p, 16 if p.size >= 12 else 12)
		p.color = color.lerp(Color.WHITE, 0.45)
		p.width = _text_width(p.text, p.size)

func _spawn_entry(pos: Vector2, amount: float, color: Color, crit := false, small := false) -> PopEntry:
	# 도트/연쇄 같은 작은 숫자는 풀이 70% 이상 차면 생략 (큰 숫자·치명타·처치 숫자를 우선 보여준다)
	if small and active_count >= int(MAX_POPUPS * 0.7):
		dropped_small += 1
		return null
	var p: PopEntry
	if not _free.is_empty():
		p = _pool[_free.pop_back()]
		active_count += 1
	else:
		p = _pool[_rr] # 가득 참: 라운드로빈 회수 (= 가장 오래된 것), O(1)
		_rr = (_rr + 1) % MAX_POPUPS
		recycled_total += 1
	_order += 1
	p.order = _order
	p.active = true
	p.pos = pos + Vector2(randf_range(-4, 4), 0)
	p.vel = Vector2(randf_range(-20, 20), -70.0 if not small else -40.0)
	p.life = LIFE
	p.text = str(int(round(amount)))
	p.color = color
	# 도트 폰트가 또렷한 크기만: 작은 숫자 8, 보통 10, 100 이상 12, 치명타 16 (100 이상 20)
	var big := amount >= 100.0
	_set_size(p, 8 if small else ((20 if big else 16) if crit else (12 if big else 10)))
	p.pop = 0.4
	p.shake = false
	p.width = _text_width(p.text, p.size)
	return p

func _set_size(p: PopEntry, fs: int) -> void:
	p.size = fs
	p.font = UiFont.at(fs)

# 숫자 폭 캐시: 같은 숫자·크기는 폰트 측정을 다시 하지 않는다 (적중마다 호출되는 경로)
var _width_cache := {}
func _text_width(text: String, fs: int) -> float:
	var key := text + "|" + str(fs)
	var w = _width_cache.get(key)
	if w == null:
		if _width_cache.size() > 2048:
			_width_cache.clear()
		w = UiFont.at(fs).get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		_width_cache[key] = w
	return w

func spawn_text(pos: Vector2, text: String, color: Color) -> void:
	var p := _spawn_entry(pos, 0.0, color)
	if p:
		p.text = text
		_set_size(p, 12)
		p.vel = Vector2(0, -35)
		p.width = p.font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, p.size).x

var _dirty := false

func _process(delta: float) -> void:
	delta *= HitStop.scale
	if active_count == 0:
		if _dirty: # 마지막 팝업이 사라진 프레임을 지운다
			_dirty = false
			queue_redraw()
		return
	_dirty = true
	var t0 := Time.get_ticks_usec()
	for i in range(MAX_POPUPS):
		var p := _pool[i]
		if not p.active:
			continue
		p.life -= delta
		if p.life <= 0.0:
			p.active = false
			_free.append(i)
			active_count -= 1
			continue
		p.pos += p.vel * delta
		p.vel.y += 160.0 * delta # 살짝 튀어 올랐다 떨어짐
	queue_redraw()
	last_us = Time.get_ticks_usec() - t0

func _draw() -> void:
	var t0 := Time.get_ticks_usec()
	for p in _pool:
		if not p.active:
			continue
		var t := 1.0 - p.life / LIFE
		# 등장 순간 1.4배로 튀었다가 줄어드는 '펑' 스케일.
		# 폰트 크기를 바꾸면 크기마다 글리프를 새로 래스터화하므로(모바일에서 특히 느림)
		# 글자 크기는 고정하고 draw_set_transform으로 확대만 한다.
		var pop := 1.0 + p.pop * maxf(0.0, 1.0 - t * 6.0)
		var col := p.color
		col.a = 1.0 if t < 0.6 else (1.0 - (t - 0.6) / 0.4)
		var at_pos := p.pos
		if p.shake and t < 0.2:
			at_pos.x += sin(t * 120.0) * 1.5 # 치명타: 짧게 부르르
		draw_set_transform(at_pos.round(), 0.0, Vector2(pop, pop))
		var at := Vector2(-p.width * 0.5, 0).round()
		draw_string_outline(p.font, at, p.text, HORIZONTAL_ALIGNMENT_LEFT, -1, p.size, 2, Color(0, 0, 0, col.a))
		draw_string(p.font, at, p.text, HORIZONTAL_ALIGNMENT_LEFT, -1, p.size, col)
	draw_set_transform(Vector2.ZERO)
	draw_us = Time.get_ticks_usec() - t0
