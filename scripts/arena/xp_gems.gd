# xp_gems.gd
# 경험치 젬: 적이 죽은 자리에 떨어지고, 플레이어 획득 범위(자석)에 들어오면 빨려와 흡수된다.
# 노드를 젬마다 만들지 않고 고정 크기 배열 + 노드 하나의 _draw()로 그린다.
# 상한(MAX_GEMS)에 닿으면 새 젬을 가장 가까운 기존 젬에 '합쳐서' 개수를 늘리지 않는다
# (경험치는 사라지지 않고 젬 하나의 값만 커진다).
class_name XpGems
extends Node2D

signal collected(value: int)

const MAX_GEMS := 240
const MERGE_R := 48.0
const PICKUP_R := 7.0        # 이 거리 안이면 흡수
const PULL_SPEED := 260.0
const BASE_MAGNET := 44.0    # 기본 자석(획득) 범위

# 값에 따라 색/크기: 1 분홍, 5+ 초록, 20+ 빨강 (파랑은 얼음 장판의 얼음 조각과 헷갈려서 쓰지 않는다)
const COLORS := [Color(1.0, 0.48, 0.88), Color(0.45, 1.0, 0.55), Color(1.0, 0.36, 0.45)]

var player: ArenaPlayer
var magnet_radius := BASE_MAGNET
var active_count := 0
var merged_total := 0
var collected_total := 0
var last_us := 0

var _pos := PackedVector2Array()
var _val := PackedInt32Array()
var _pull := PackedByteArray()   # 1 = 플레이어에게 끌려가는 중 (한 번 끌리면 끝까지)
var _speed := PackedFloat32Array()
var _alive := PackedByteArray()
var _free: Array[int] = []
var _t := 0.0
# 보석 그림: 단계(분홍·초록·빨강) × 보통/반짝 = 6칸, 칸 11x13. 한 장에서 잘라 그린다
const GEM_SHEET: Texture2D = preload("res://assets/sprites/fx/xp_gems.png")
const GEM_CELL := Vector2(11, 13)
const GEM_HALF := Vector2(5, 6)

func _ready() -> void:
	_pos.resize(MAX_GEMS)
	_val.resize(MAX_GEMS)
	_pull.resize(MAX_GEMS)
	_speed.resize(MAX_GEMS)
	_alive.resize(MAX_GEMS)
	clear_all()

func clear_all() -> void:
	_free.clear()
	for i in range(MAX_GEMS):
		_alive[i] = 0
		_free.append(MAX_GEMS - 1 - i)
	active_count = 0
	queue_redraw()

func drop(at: Vector2, value: int) -> void:
	if _free.is_empty():
		# 상한: 가장 가까운 젬에 값을 합친다 (반경 밖이면 아무 젬에나)
		var best := -1
		var best_d := INF
		for i in range(MAX_GEMS):
			if _alive[i] == 0:
				continue
			var d := _pos[i].distance_squared_to(at)
			if d < best_d:
				best_d = d
				best = i
				if d < MERGE_R * MERGE_R:
					break
		if best >= 0:
			_val[best] += value
			merged_total += 1
		return
	var k: int = _free.pop_back()
	_alive[k] = 1
	_pos[k] = at + Vector2(randf_range(-3, 3), randf_range(-3, 3))
	_val[k] = value
	_pull[k] = 0
	_speed[k] = 0.0
	active_count += 1

# 화면의 모든 젬을 끌어온다 (테스트·자석 아이템용)
func vacuum() -> void:
	for i in range(MAX_GEMS):
		if _alive[i] == 1:
			_pull[i] = 1

func _process(delta: float) -> void:
	if active_count == 0 or player == null:
		return
	var t0 := Time.get_ticks_usec()
	delta *= HitStop.scale
	_t += delta
	var pp := player.global_position
	var mr2 := magnet_radius * magnet_radius
	var gained := 0
	for i in range(MAX_GEMS):
		if _alive[i] == 0:
			continue
		var p := _pos[i]
		var d2 := p.distance_squared_to(pp)
		if _pull[i] == 0:
			if d2 > mr2 or player.dead:
				continue
			_pull[i] = 1
		# 끌려오는 젬은 점점 빨라진다 (플레이어가 도망쳐도 따라잡게)
		_speed[i] = minf(_speed[i] + 900.0 * delta, PULL_SPEED + 200.0)
		if d2 <= PICKUP_R * PICKUP_R:
			gained += _val[i]
			_alive[i] = 0
			_free.append(i)
			active_count -= 1
			continue
		_pos[i] = p.move_toward(pp, _speed[i] * delta)
	if gained > 0:
		collected_total += gained
		collected.emit(gained)
	queue_redraw()
	last_us = Time.get_ticks_usec() - t0

func _draw() -> void:
	var blink := int(_t * 6.0) % 2 == 0
	for i in range(MAX_GEMS):
		if _alive[i] == 0:
			continue
		var v := _val[i]
		var tier := 0 if v < 5 else (1 if v < 20 else 2)
		var cell := tier * 2 + (1 if blink and (i & 3) == 0 else 0) # 넷 중 하나만 반짝여서 화면이 번쩍이지 않게
		draw_texture_rect_region(GEM_SHEET, Rect2(_pos[i].round() - GEM_HALF, GEM_CELL), Rect2(cell * GEM_CELL.x, 0.0, GEM_CELL.x, GEM_CELL.y))
