# enemy_manager.gd
# 적 풀 + 추적 이동 + 공간 해시(거리 계산 충돌) + 상태이상/원소 반응 처리.
# 몬스터 정의(속성·특성·종족·공격 타입·크기·등급)는 MonsterData. 원거리/마법 몬스터의 탄은
# 노드 없이 Packed 배열 + 이 노드 하나의 _draw로 처리한다.
# Area2D/물리 바디를 쓰지 않는다: 수백 마리에서도 웹 빌드가 버티도록
# 셀 크기 32px 격자에 적을 넣고 원-원 거리로 판정한다.
class_name EnemyManager
extends Node2D

signal enemy_killed(pos: Vector2, enemy_type: int, rank: int)

const MAX_ENEMIES := 400
const CELL := 32.0
const MAX_SHOTS := 120
# 공간 질의 여유: 가장 큰 적(대형 보스) 반지름. 질의 범위에 더해 칸 밖에 걸친 큰 적도 잡는다.
const MAX_RADIUS := 23.0

# MonsterData.TYPES 순서와 같다
enum Type { GRUNT, RUNNER, BRUTE, ARCHER, IMP, FROST }


const E := SpellCompiler.Element

# 매 프레임 Color("hex") 문자열 파싱을 피하려고 상수로 둔다 (적 400마리 × 60fps)
const TINT_NORMAL := Color(1, 1, 1, 1)
const TINT_FLASH := Color(3, 3, 3, 1)
const TINT_FROZEN := Color(0.66, 0.94, 1.0)
const TINT_BURN := Color(1.0, 0.70, 0.54)
const TINT_SLOW := Color(0.78, 0.96, 1.0)
const TINT_CURSE := Color(0.85, 0.70, 1.0)
const BURN_POPUP := Color(1.0, 0.60, 0.24)
const TINTS := [TINT_NORMAL, TINT_FLASH, TINT_FROZEN, TINT_BURN, TINT_SLOW, TINT_CURSE]
const RANK_OUTLINE := [Color(0, 0, 0, 0), Color("ffd23f"), Color("ff2e63")]

class Enemy:
	var idx := 0
	var serial := 0 # 재사용될 때마다 바뀜: 투사체의 '이미 맞은 적' 기록용
	var alive := false
	var type := 0
	var pos := Vector2.ZERO
	var push := Vector2.ZERO
	var hp := 1.0
	var max_hp := 1.0
	var speed := 40.0
	var radius := 6.0
	var contact := 5.0
	var sprite: Sprite2D
	var flash := 0.0
	var chill_stacks := 0
	var slow_t := 0.0
	var frozen_t := 0.0
	var burn_t := 0.0
	var burn_dps := 0.0
	var burn_tick := 0.0
	var vuln_t := 0.0  # 증기: 받는 피해 +30%
	var curse_t := 0.0 # 저주: 받는 피해 +20%
	var shock_t := 0.0 # 감전 표시(플라즈마 판정용)
	var tint := -1     # 마지막으로 적용한 색 상태 (바뀔 때만 modulate 갱신)
	var rank := 0
	var element := -1
	var traits := 0    # MonsterData.T_* 비트
	var ranged := false
	var keep_range := 0.0
	var atk_t := 0.0
	var shot: Dictionary
	var status := false # 상태이상/재생이 하나라도 있을 때만 _tick_status 실행

var player: ArenaPlayer
var vfx: VfxPool
var popups: DamagePopups
var arena_rect := Rect2(0, 0, 960, 640)

var _enemies: Array[Enemy] = []
var _free: Array[int] = []
# 공간 격자: 고정 크기 평면 배열 (해시 없이 인덱스 = cy * cols + cx).
# 매 프레임 쓴 칸만 비워서 재사용한다 → 배열/딕셔너리 재할당 없음.
var _cells: Array = []
var _used: PackedInt32Array = PackedInt32Array()
var _cols := 1
var _rows := 1
var _textures: Dictionary = {}
var _serial := 0
var alive_count := 0
var last_spawned: Enemy # 테스트에서 방금 만든 적을 직접 다루기 위한 참조
var boss: Enemy        # 살아 있는 보스 (HUD 체력바용)
var _big_count := 0    # 반지름 10.5 초과 적 수 (챔피언 골렘·보스)
var weak_hits := 0     # 테스트/디버그: 약점·저항 적중 수
var resist_hits := 0

# 적 탄 (원거리·마법). 구조체 배열 대신 Packed 배열: 할당 없음, 캐시 친화적
var _shot_pos := PackedVector2Array()
var _shot_vel := PackedVector2Array()
var _shot_life := PackedFloat32Array()
var _shot_dmg := PackedFloat32Array()
var _shot_r := PackedFloat32Array()
var _shot_tex: Array[Texture2D] = []
var _shot_n := 0
var _shot_textures := {}
var _shots_drawn := false
# apply_hit 결과: 적중마다 Dictionary를 새로 만들지 않고 재사용 (호출 직후 값을 읽을 것)
var _res := {"damage": 0.0, "killed": false, "reaction": "NONE", "crit": false}

func _ready() -> void:
	_build_grid()
	for t in range(MonsterData.TYPES.size()):
		for r in range(3):
			_textures[t * 3 + r] = _bake_enemy_texture(t, r)
	_shot_textures[MonsterData.Attack.RANGED] = _bake_shot(Color("fff3b0"), 3)
	_shot_textures[MonsterData.Attack.MAGIC] = _bake_shot(Color("ff6b1a"), 5)
	_shot_pos.resize(MAX_SHOTS)
	_shot_vel.resize(MAX_SHOTS)
	_shot_life.resize(MAX_SHOTS)
	_shot_dmg.resize(MAX_SHOTS)
	_shot_r.resize(MAX_SHOTS)
	_shot_tex.resize(MAX_SHOTS)
	for i in range(MAX_ENEMIES):
		var en := Enemy.new()
		en.idx = i
		en.sprite = Sprite2D.new()
		en.sprite.visible = false
		add_child(en.sprite)
		_enemies.append(en)
		_free.append(MAX_ENEMIES - 1 - i)

func _build_grid() -> void:
	_cols = int(arena_rect.size.x / CELL) + 2
	_rows = int(arena_rect.size.y / CELL) + 2
	_cells.resize(_cols * _rows)
	for i in range(_cells.size()):
		var bucket: Array[Enemy] = [] # 타입 배열: 질의 루프에서 멤버 접근이 빨라진다
		_cells[i] = bucket
	_used.clear()

func _clear_grid() -> void:
	for i in _used:
		(_cells[i] as Array).clear()
	_used.clear()

func _cell_x(x: float) -> int:
	return clampi(floori((x - arena_rect.position.x) / CELL), 0, _cols - 1)

func _cell_y(y: float) -> int:
	return clampi(floori((y - arena_rect.position.y) / CELL), 0, _rows - 1)

func reset() -> void:
	for en in _enemies:
		if en.alive:
			_release(en)
	_clear_grid()
	_shot_n = 0
	queue_redraw()

# 화면 모드가 바뀌어 아레나 크기가 달라질 때: 적을 비우고 격자를 새 크기로 다시 만든다
func set_arena(rect: Rect2) -> void:
	reset()
	arena_rect = rect
	_build_grid()

func spawn(type: int, pos: Vector2, hp_mult: float = 1.0, rank: int = MonsterData.Rank.NORMAL) -> bool:
	if _free.is_empty():
		return false
	var en: Enemy = _enemies[_free.pop_back()]
	var d: Dictionary = MonsterData.TYPES[type]
	var rd: Dictionary = MonsterData.RANK_DATA[rank]
	_serial += 1
	en.serial = _serial
	en.alive = true
	en.type = type
	en.rank = rank
	en.pos = pos
	en.push = Vector2.ZERO
	en.max_hp = float(d["hp"]) * hp_mult * float(rd["hp"])
	en.hp = en.max_hp
	en.speed = float(d["speed"]) * randf_range(0.9, 1.1)
	en.radius = MonsterData.radius_of(type, rank)
	en.contact = float(d["contact"]) * float(rd["contact"])
	en.element = int(d["element"])
	en.traits = MonsterData.traits_of(type, rank)
	en.ranged = d.has("shot")
	en.shot = d.get("shot", {})
	en.keep_range = float(en.shot.get("range", 0.0))
	en.atk_t = randf_range(0.5, 1.5)
	en.sprite.scale = Vector2.ONE * float(rd["scale"])
	if rank == MonsterData.Rank.BOSS:
		boss = en
	if en.radius > 10.5:
		_big_count += 1
	en.status = false
	en.flash = 0.0
	en.chill_stacks = 0
	en.slow_t = 0.0
	en.frozen_t = 0.0
	en.burn_t = 0.0
	en.burn_dps = 0.0
	en.vuln_t = 0.0
	en.curse_t = 0.0
	en.shock_t = 0.0
	en.sprite.texture = _textures[type * 3 + rank]
	en.sprite.position = pos
	en.sprite.modulate = TINT_NORMAL
	en.tint = 0
	en.sprite.visible = true
	alive_count += 1
	last_spawned = en
	return true

func _release(en: Enemy) -> void:
	if en == boss:
		boss = null
	if en.radius > 10.5:
		_big_count -= 1
	en.alive = false
	en.sprite.visible = false
	_free.append(en.idx)
	alive_count -= 1

var last_us := 0 # 이 시스템이 지난 프레임에 쓴 시간 (디버그 HUD/테스트용)

func _physics_process(delta: float) -> void:
	delta *= HitStop.scale
	var t0 := Time.get_ticks_usec()
	_clear_grid()
	var ppos := player.global_position if player else Vector2.ZERO
	for en in _enemies:
		if not en.alive:
			continue
		if en.status:
			_tick_status(en, delta)
			if not en.alive:
				continue
		var spd := en.speed
		if en.frozen_t > 0.0:
			spd = 0.0
		elif en.slow_t > 0.0:
			spd *= 0.6
		var to_p := ppos - en.pos
		var dist := to_p.length()
		var move := Vector2.ZERO
		if dist > 0.001:
			move = to_p / dist * spd
			if en.ranged:
				# 원거리/마법: 유지 거리 안쪽이면 물러나고, 사거리 안이면 멈춰서 쏜다
				if dist < en.keep_range * 0.7:
					move *= -0.6
				elif dist < en.keep_range:
					move = Vector2.ZERO
				en.atk_t -= delta
				if en.atk_t <= 0.0 and dist < en.keep_range * 1.25 and en.frozen_t <= 0.0:
					en.atk_t = float(en.shot["cd"]) * randf_range(0.85, 1.15)
					_fire_shot(en, to_p / dist)
		en.pos += (move + en.push) * delta
		en.push = en.push.move_toward(Vector2.ZERO, 400.0 * delta)
		en.pos = en.pos.clamp(arena_rect.position, arena_rect.end)
		var ci := _cell_y(en.pos.y) * _cols + _cell_x(en.pos.x)
		var bucket: Array[Enemy] = _cells[ci]
		if bucket.is_empty():
			_used.append(ci)
		else:
			# 같은 칸끼리만 가볍게 밀어내 뭉침 완화 (칸당 최대 6마리만 비교해 밀집 시 비용 제한)
			var n := mini(bucket.size(), 6)
			for k in range(n):
				var o := bucket[bucket.size() - 1 - k]
				var sep: Vector2 = en.pos - o.pos
				var min_d: float = en.radius + o.radius
				var l2 := sep.length_squared()
				if l2 < min_d * min_d and l2 > 0.0001:
					var l := sqrt(l2)
					en.pos += sep / l * (min_d - l) * 0.5
		bucket.append(en)
		if player and dist < en.radius + player.radius:
			player.take_damage(en.contact)
		_update_sprite(en, delta)
	_update_shots(delta)
	last_us = Time.get_ticks_usec() - t0

func _update_sprite(en: Enemy, delta: float) -> void:
	en.sprite.position = en.pos.round()
	var state := 0
	if en.flash > 0.0:
		en.flash -= delta
		state = 1 # 피격 섬광
	elif en.frozen_t > 0.0:
		state = 2
	elif en.burn_t > 0.0:
		state = 3
	elif en.slow_t > 0.0:
		state = 4
	elif en.curse_t > 0.0:
		state = 5
	if state != en.tint:
		en.tint = state
		en.sprite.modulate = TINTS[state]

func _tick_status(en: Enemy, delta: float) -> void:
	en.status = en.slow_t > 0.0 or en.frozen_t > 0.0 or en.vuln_t > 0.0 or en.curse_t > 0.0 		or en.shock_t > 0.0 or en.burn_t > 0.0 or (en.traits & MonsterData.T_REGEN and en.hp < en.max_hp)
	en.slow_t = maxf(0.0, en.slow_t - delta)
	en.frozen_t = maxf(0.0, en.frozen_t - delta)
	en.vuln_t = maxf(0.0, en.vuln_t - delta)
	en.curse_t = maxf(0.0, en.curse_t - delta)
	en.shock_t = maxf(0.0, en.shock_t - delta)
	if en.slow_t <= 0.0:
		en.chill_stacks = 0
	if en.traits & MonsterData.T_REGEN and en.hp < en.max_hp:
		en.hp = minf(en.max_hp, en.hp + en.max_hp * MonsterData.REGEN_PER_SEC * delta)
	if en.burn_t > 0.0:
		en.burn_t -= delta
		en.burn_tick -= delta
		if en.burn_tick <= 0.0:
			en.burn_tick = 0.5
			var dmg := en.burn_dps * 0.5 * _damage_taken_mult(en)
			en.hp -= dmg
			if popups:
				popups.spawn(en.pos + Vector2(0, -6), dmg, BURN_POPUP, false, true)
			if en.hp <= 0.0:
				kill(en, Vector2.UP, [E.FIRE])
		if en.burn_t <= 0.0:
			en.burn_dps = 0.0

func _damage_taken_mult(en: Enemy) -> float:
	var m := 1.0
	if en.vuln_t > 0.0:
		m += 0.3
	if en.curse_t > 0.0:
		m += 0.2
	return m

# 적중 처리: 원소 상태이상 + 원소 반응(같은 주문의 이중 원소, 또는 이미 걸린 상태이상과의 반응).
# 반환: {"damage", "killed", "reaction", "crit"}
# power: 원소 숙련 상태이상 위력 (1.0 기본, 숙련 1당 +0.25)
# projectile: 화살·구체 직격 (갑각 특성 감쇠 대상)
# 반환 Dictionary는 재사용된다: 다음 apply_hit 전에 값을 읽을 것
func apply_hit(en: Enemy, base_damage: float, elements: Array, spell_reaction: String, dir: Vector2, power := 1.0, projectile := false) -> Dictionary:
	var dmg := base_damage
	# 몬스터 속성 상성 (약점 150% / 저항 50%) + 갑각
	var em := MonsterData.element_mult(en.element, elements)
	if em > 1.0:
		weak_hits += 1
	elif em < 1.0:
		resist_hits += 1
	dmg *= em
	if projectile and en.traits & MonsterData.T_ARMORED:
		dmg *= MonsterData.ARMOR_MULT
	var reaction := spell_reaction
	var crit := false
	# 다른 주문이 걸어둔 상태이상과의 교차 반응
	if reaction == "NONE":
		if elements.has(E.FIRE) and (en.slow_t > 0.0 or en.frozen_t > 0.0):
			reaction = "STEAM"
		elif elements.has(E.LIGHTNING) and en.frozen_t > 0.0:
			reaction = "SHATTER"
		elif elements.has(E.LIGHTNING) and en.burn_t > 0.0:
			reaction = "PLASMA"
		elif elements.has(E.FIRE) and en.shock_t > 0.0:
			reaction = "PLASMA"

	match reaction:
		"STEAM":
			en.vuln_t = 3.0
		"SHATTER":
			if en.frozen_t > 0.0:
				dmg *= 3.0
				en.frozen_t = 0.0
		"EROSION":
			if player:
				player.heal(0.5 * power)
	if elements.has(E.LIGHTNING) and randf() < minf(0.15 + 0.2 * (power - 1.0), 0.4):
		dmg *= 2.0 # 번개: 치명타
		crit = true

	dmg *= _damage_taken_mult(en)
	en.hp -= dmg
	en.flash = 0.06
	en.status = true

	for el in elements:
		match el:
			E.FIRE:
				en.burn_t = 3.0
				en.burn_dps = minf(en.burn_dps + base_damage * 0.25 * power, base_damage * 0.75 * power) # 3중첩 상한
			E.ICE:
				en.slow_t = 2.0
				en.chill_stacks += 1
				if en.chill_stacks >= (2 if power >= 1.5 else 3): # 얼음 숙련 2부터 2타 빙결
					en.chill_stacks = 0
					if not en.traits & MonsterData.T_UNSTOPPABLE: # 보스: 빙결 대신 둔화만
						en.frozen_t = 1.5 * minf(power, 2.0)
			E.LIGHTNING:
				en.shock_t = 1.0
			E.EARTH:
				en.push += dir.normalized() * 140.0 * minf(power, 2.0) * _push_mult(en)
			E.WIND:
				en.push += dir.normalized() * 220.0 * minf(power, 2.0) * _push_mult(en)
			E.SHADOW:
				en.curse_t = 3.0 * power

	var killed := false
	if en.hp <= 0.0:
		killed = true
		kill(en, dir, elements)
	_res["damage"] = dmg
	_res["killed"] = killed
	_res["reaction"] = reaction
	_res["crit"] = crit
	return _res

static func _push_mult(en: Enemy) -> float:
	if en.traits & MonsterData.T_STEADY:
		return 0.0 if not en.traits & MonsterData.T_UNSTOPPABLE else 0.2
	return 1.0

func kill(en: Enemy, dir: Vector2, elements: Array) -> void:
	if not en.alive:
		return
	var pos := en.pos
	var t := en.type
	var rank := en.rank
	if vfx:
		var power := 1.6 if (t == Type.BRUTE or rank > 0) else 1.0
		vfx.kill_burst(pos, PixelEffectGenerator.palette_for(elements, 0), dir, power * (1.5 if rank == MonsterData.Rank.BOSS else 1.0), en.sprite.texture)
	if elements.has(E.SHADOW) and player:
		player.heal(1.0) # 그림자: 처치 시 체력 흡수
	_release(en)
	enemy_killed.emit(pos, t, rank)

func is_alive(en: Enemy, serial: int) -> bool:
	return en.alive and en.serial == serial

# 질의 여유폭: 큰 적(반지름 > 10.5)이 없으면 좁게 → 살펴볼 칸 수가 줄어든다
func _reach_pad() -> float:
	return MAX_RADIUS if _big_count > 0 else 10.5

# 원 안의 적 (적 반지름 포함)
func query_circle(center: Vector2, r: float, out: Array) -> void:
	out.clear()
	var reach := r + _reach_pad()
	var x0 := _cell_x(center.x - reach)
	var x1 := _cell_x(center.x + reach)
	for cy in range(_cell_y(center.y - reach), _cell_y(center.y + reach) + 1):
		var row := cy * _cols
		for cx in range(x0, x1 + 1):
			var bucket: Array[Enemy] = _cells[row + cx]
			for en in bucket:
				if not en.alive:
					continue
				var rr := r + en.radius
				if en.pos.distance_squared_to(center) <= rr * rr:
					out.append(en)

# 가장 가까운 적. exclude: {serial: true}
# 중심 칸에서 바깥으로 한 겹씩 넓혀 가며 찾는다. k겹까지 본 뒤 찾은 적이 k*CELL 안이면
# 더 바깥 칸에 그보다 가까운 적은 있을 수 없으므로 바로 멈춘다 (밀집 구간에서 칸 수십 개 → 몇 개).
func nearest(center: Vector2, max_r: float, exclude: Dictionary = {}) -> Enemy:
	var best: Enemy = null
	var best_d := max_r * max_r
	var ccx := _cell_x(center.x)
	var ccy := _cell_y(center.y)
	var rings := ceili(max_r / CELL) + 1
	var check_ex := not exclude.is_empty()
	for k in range(rings + 1):
		var y0 := ccy - k
		var y1 := ccy + k
		for cy in range(maxi(y0, 0), mini(y1, _rows - 1) + 1):
			var edge_row := cy == y0 or cy == y1
			var row := cy * _cols
			var step := 1 if edge_row else 2 * k # 가장자리 줄은 전부, 가운데 줄은 양 끝 칸만
			var cx := ccx - k
			while cx <= ccx + k:
				if cx >= 0 and cx < _cols:
					var bucket: Array[Enemy] = _cells[row + cx]
					for en in bucket:
						if not en.alive or (check_ex and exclude.has(en.serial)):
							continue
						var d := en.pos.distance_squared_to(center)
						if d < best_d:
							best_d = d
							best = en
				if step == 0:
					break
				cx += step
		if best != null:
			var safe := k * CELL
			if best_d <= safe * safe:
				break
	return best

# 종류별 몸 색 + 등급 외곽선 (챔피언 금색, 보스 붉은색). 스프라이트 크기는 등급 배율로 키운다.
func _bake_enemy_texture(t: int, rank: int) -> ImageTexture:
	var d: Dictionary = MonsterData.TYPES[t]
	var s: int = MonsterData.SIZE_SPRITE[int(d["size"])]
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var body: Color = d["body"]
	var dark: Color = body.darkened(0.45)
	var c := (s - 1) * 0.5
	var edge := 0.9 if rank == 0 else 0.72
	for y in s:
		for x in s:
			var dx := (x - c) / (s * 0.5)
			var dy := (y - c) / (s * 0.5)
			var r := dx * dx + dy * dy * 1.2
			if r <= edge * 0.69:
				img.set_pixel(x, y, body)
			elif r <= edge:
				img.set_pixel(x, y, dark)
			elif rank > 0 and r <= 1.0:
				img.set_pixel(x, y, RANK_OUTLINE[rank])
	# 눈 두 개 (원거리·마법은 붉은 눈)
	var ey := int(s * 0.4)
	var ex := maxi(2, int(s * 0.3))
	var eye := Color("ff4d4d") if int(d["attack"]) != MonsterData.Attack.MELEE else Color("fff3b0")
	img.set_pixel(ex, ey, eye)
	img.set_pixel(s - 1 - ex, ey, eye)
	return ImageTexture.create_from_image(img)

func _bake_shot(col: Color, r: int) -> ImageTexture:
	var s := r * 2 + 1
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in s:
		for x in s:
			var d := Vector2(x - r, y - r).length()
			if d <= r * 0.5:
				img.set_pixel(x, y, Color.WHITE)
			elif d <= r:
				img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

# ---------------------------------------------------------------- 적 탄
func _fire_shot(en: Enemy, dir: Vector2) -> void:
	if _shot_n >= MAX_SHOTS:
		return
	var i := _shot_n
	_shot_n += 1
	var sh := en.shot
	var spd: float = sh["speed"]
	_shot_pos[i] = en.pos + dir * en.radius
	_shot_vel[i] = dir * spd
	_shot_life[i] = float(sh["range"]) * 1.6 / spd
	_shot_dmg[i] = float(sh["dmg"]) * float(MonsterData.RANK_DATA[en.rank]["contact"])
	_shot_r[i] = float(sh["radius"])
	_shot_tex[i] = _shot_textures[int(MonsterData.TYPES[en.type]["attack"])]

func _update_shots(delta: float) -> void:
	if _shot_n == 0:
		if _shots_drawn:
			_shots_drawn = false
			queue_redraw()
		return
	var ppos := player.global_position if player else Vector2.INF
	var pr := player.radius if player else 0.0
	var i := 0
	while i < _shot_n:
		_shot_life[i] -= delta
		_shot_pos[i] += _shot_vel[i] * delta
		var hit := false
		if player and not player.dead:
			var rr := pr + _shot_r[i]
			hit = _shot_pos[i].distance_squared_to(ppos) <= rr * rr
			if hit:
				player.take_damage(_shot_dmg[i])
		if hit or _shot_life[i] <= 0.0:
			# 마지막 탄을 이 자리로 옮겨 제거 (O(1), 순서 무관)
			_shot_n -= 1
			_shot_pos[i] = _shot_pos[_shot_n]
			_shot_vel[i] = _shot_vel[_shot_n]
			_shot_life[i] = _shot_life[_shot_n]
			_shot_dmg[i] = _shot_dmg[_shot_n]
			_shot_r[i] = _shot_r[_shot_n]
			_shot_tex[i] = _shot_tex[_shot_n]
			continue
		i += 1
	_shots_drawn = true
	queue_redraw()

func shot_count() -> int:
	return _shot_n

func _draw() -> void:
	for i in range(_shot_n):
		var t: Texture2D = _shot_tex[i]
		draw_texture(t, (_shot_pos[i] - t.get_size() * 0.5).round())
