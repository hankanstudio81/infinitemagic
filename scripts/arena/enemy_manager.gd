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
enum Type { GRUNT, RUNNER, BRUTE, ARCHER, IMP, FROST, BAT, MUD, SOLDIER, BOAR, SPIDER, GREMLIN, WISP, CORE, WRAITH, GHOUL, LIZARD, HOUND, TURRET, SHAMAN, HKNIGHT, WOLF, GIANT, LICH, IRON, GREAT, COLOSSUS, ARCHDEMON, RUNE }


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
# 시트 외곽선 색 (아트 공통 팔레트). 챔피언·보스 시트는 이 색만 등급 색으로 바꿔 한 번 굽는다.
const SHEET_OUTLINE := Color8(20, 12, 34)

# 시트 걷기 애니메이션 한 종류분 (종류마다 한 번 만들어 모든 적이 공유)
class AnimSet:
	var n := 0
	var sheets: Array[ImageTexture] = []  # 등급별 시트 (스프라이트는 hframes/frame으로 칸을 고른다)
	var frames: Array[AtlasTexture] = [] # rank * n + k: 처치 연출(_slice)에 넘길 현재 프레임 한 칸
	var ms := PackedFloat32Array()       # 프레임 표시 시간 (기준 속도에서)
	var mult := PackedFloat32Array()     # 프레임별 이동 속도 배수 (평균 1): 디딘 발이 미끄러지지 않게
	var speed := 1.0                     # 작가 기준 속도 px/ms (= 한 주기 이동 거리 / 한 주기 시간)
	var offset := Vector2.ZERO
	var base := 0                        # EnemyManager._anim_ms 안의 시작 위치
	var total := 0                       # 시트 칸 수 (걷기 n + 대기·공격)
	var idle := -1
	var atk := -1
	var atk_s := 0.0
	var glide := false                   # 날아다니는 몬스터: 날갯짓은 늘 같은 박자, 그림은 부드럽게 이동
	var muzzle := Vector2.ZERO           # 탄이 나가는 곳 (판정 중심 기준, 오른쪽을 볼 때). 활·손·지팡이 끝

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
	var power := 1.0 # 보스 광폭화 배수 (평소 1)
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
	var invincible := false # 실험실 허수아비: 피해는 기록만 하고 체력은 줄지 않는다
	var anchored := false   # 플레이어를 쫓지 않고 home으로 돌아간다 (넉백 후 제자리 복귀)
	var home := Vector2.ZERO
	var anim: AnimSet       # 시트 애니메이션 (없으면 단일 텍스처)
	var animated := false
	var anim_base := 0      # _anim_ms/_anim_mult 안의 시작 위치
	var anim_n := 0
	var anim_inv := 1.0     # 1 / 기준 속도 (ms per px)
	var anim_k := 0
	var anim_t := 0.0       # 현재 프레임에서 지난 시간 (ms, 기준 속도 환산)
	var flip := false
	var anim_idle := -1     # 시트 안 대기 프레임 (없으면 -1)
	var anim_atk := -1      # 시트 안 공격 프레임 (없으면 -1)
	var anim_atk_s := 0.0   # 공격 프레임을 보여 주는 시간 (초)
	var atk_show := 0.0
	var anim_glide := false
	var anim_special := false # 원거리이거나 날아다님 → _anim_special로 처리
	var shown := -1         # 지금 스프라이트에 보이는 시트 칸
	var step_off := Vector2.ZERO # 이번 프레임에 걸은 거리: 그림은 프레임 시작 자리에 두고 프레임이 바뀔 때 한 번에 옮긴다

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
var _anims: Array[AnimSet] = [] # 종류별 (애니메이션 없는 종류는 null)
# 매 프레임 경로용 평탄 배열: 모든 종류의 프레임 시간·속도 배수를 이어 붙인다 (en.anim_base부터 n칸).
# 다른 객체의 멤버를 거치지 않고 자기 배열을 바로 읽어 적 1마리당 비용을 줄인다.
var _anim_ms := PackedFloat32Array()
var _anim_mult := PackedFloat32Array()
var _serial := 0
var alive_count := 0
var ranged_count := 0 # 살아 있는 원거리·마법 적 수 (동시 상한용)
var dmg_mult := 1.0   # 시간에 따른 적 피해 배수 (arena가 시간표에서 넣는다)
var last_spawned: Enemy # 테스트에서 방금 만든 적을 직접 다루기 위한 참조
var boss: Enemy        # 살아 있는 보스 (HUD 체력바용)
var dummy_damage := 0.0 # 무적 적이 받은 누적 피해 (실험실 DPS 측정)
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
# 적 탄 그림: 8방향 (0 오른쪽부터 시계 방향 45°씩). 쏠 때 한 번 골라 두고 그릴 때는 그대로 쓴다
const SHOT_SHEET := "res://assets/sprites/fx/enemy_shots.png"
var _arrow_tex: Array[Texture2D] = []
var _bolt_tex: Array[Texture2D] = []
# "shot"의 "look"으로 고르는 탄 그림 (시트 3번째 줄부터): venom 독침, spark 번개, gale 바람
const SHOT_LOOKS := ["venom", "spark", "gale", "soul", "spike", "crystal", "shadow", "frost", "rune", "hellfire"]
var _look_tex := {}
var _shots_drawn := false
const SHOT_Z := 4 # 내 마법(1)·캐릭터(2)·이펙트(3)보다 위: 피해야 할 탄이 가려지지 않게
var _shot_layer: Node2D
# apply_hit 결과: 적중마다 Dictionary를 새로 만들지 않고 재사용 (호출 직후 값을 읽을 것)
var _res := {"damage": 0.0, "killed": false, "reaction": "NONE", "crit": false}

func _ready() -> void:
	_build_grid()
	for t in range(MonsterData.TYPES.size()):
		var d: Dictionary = MonsterData.TYPES[t]
		var an: AnimSet = _build_anim(d["anim"]) if d.has("anim") else null
		_anims.append(an)
		if an:
			an.base = _anim_ms.size()
			_anim_ms.append_array(an.ms)
			_anim_mult.append_array(an.mult)
		for r in range(3):
			_textures[t * 3 + r] = _anims[t].frames[r * _anims[t].total] if _anims[t] else _bake_enemy_texture(t, r)
	_build_shot_textures()
	_shot_layer = Node2D.new()
	_shot_layer.z_index = SHOT_Z
	_shot_layer.draw.connect(_draw_shots)
	add_child(_shot_layer)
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
	dmg_mult = 1.0
	_shot_n = 0
	_shot_layer.queue_redraw()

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
	en.power = 1.0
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
	en.invincible = false
	en.anchored = false
	en.home = pos
	en.flash = 0.0
	en.chill_stacks = 0
	en.slow_t = 0.0
	en.frozen_t = 0.0
	en.burn_t = 0.0
	en.burn_dps = 0.0
	en.vuln_t = 0.0
	en.curse_t = 0.0
	en.shock_t = 0.0
	var an: AnimSet = _anims[type]
	en.anim = an
	en.animated = an != null
	en.step_off = Vector2.ZERO
	en.flip = false
	en.sprite.flip_h = false
	if an:
		# 무리가 발을 맞춰 걷지 않게 시작 프레임을 흩는다
		en.anim_base = an.base
		en.anim_n = an.n
		en.anim_inv = 1.0 / an.speed
		en.anim_idle = an.idle
		en.anim_atk = an.atk
		en.anim_atk_s = an.atk_s
		en.anim_glide = an.glide
		en.anim_special = an.glide or en.ranged
		en.atk_show = 0.0
		en.anim_k = randi() % an.n
		en.anim_t = randf() * an.ms[en.anim_k]
		en.sprite.texture = an.sheets[rank]
		en.sprite.hframes = an.total
		en.sprite.frame = en.anim_k
		en.shown = en.anim_k
		en.sprite.offset = an.offset
	else:
		en.sprite.texture = _textures[type * 3 + rank]
		en.sprite.hframes = 1
		en.sprite.frame = 0
		en.sprite.offset = Vector2.ZERO
	en.sprite.position = pos
	en.sprite.modulate = TINT_NORMAL
	en.tint = 0
	en.sprite.visible = true
	alive_count += 1
	if en.ranged:
		ranged_count += 1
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
	if en.ranged:
		ranged_count -= 1

# 보스 광폭화 한 단계: 속도·피해가 처음 값의 10%씩 오르고, 원거리 보스는 점점 다가온다
func rage(en: Enemy) -> void:
	var k := 1.0 + MonsterData.RAGE_STEP / en.power
	en.power += MonsterData.RAGE_STEP
	en.speed *= k
	en.contact *= k
	en.keep_range *= 0.9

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
			if en.anchored:
				# 허수아비: 밀려나면 제자리로 걸어서 돌아온다 (넉백 확인용), 공격하지 않음
				var back := en.home - en.pos
				var bl := back.length()
				move = back / bl * (0.0 if en.frozen_t > 0.0 else 70.0) if bl > 1.0 else Vector2.ZERO # 둔화 무시, 빙결 중엔 멈춤
				if bl <= 1.0 and en.push.length_squared() < 1.0:
					en.pos = en.home
			elif en.ranged:
				# 원거리/마법: 유지 거리 안쪽이면 물러나고, 사거리 안이면 멈춰서 쏜다
				if dist < en.keep_range * 0.7:
					move *= -0.6
				elif dist < en.keep_range:
					move = Vector2.ZERO
				en.atk_t -= delta
				if en.atk_t <= 0.0 and dist < en.keep_range * 1.25 and en.frozen_t <= 0.0:
					en.atk_t = float(en.shot["cd"]) * randf_range(0.85, 1.15)
					_fire_shot(en, to_p / dist)
					if en.anim_atk >= 0:
						en.atk_show = en.anim_atk_s
		if en.animated:
			# 거리 기반 걷기: 시간을 실제 걷는 속도에 비례해 흘리고, 프레임마다 속도를 adv에 맞춘다.
			# 빙결(속도 0)이면 그 자세로 멈추고, 둔화되면 걸음도 같이 느려진다. 프레임은 바뀔 때만 쓴다.
			# 멈춰 있으면 대기 프레임(있을 때), 방금 쐈으면 공격 프레임을 잠깐 보여 준다.
			var walk := move.length()
			if en.anim_special:
				move = _anim_special(en, move, walk, to_p.x, dist, delta)
			elif walk > 0.0:
				var k := en.anim_k
				var bi := en.anim_base + k
				var mx := move.x
				move *= _anim_mult[bi]
				en.step_off += move * delta
				en.anim_t += delta * walk * en.anim_inv
				if en.anim_t >= _anim_ms[bi]:
					en.step_off = Vector2.ZERO
					while en.anim_t >= _anim_ms[en.anim_base + k]:
						en.anim_t -= _anim_ms[en.anim_base + k]
						k += 1
						if k == en.anim_n:
							k = 0
					en.anim_k = k
					en.sprite.frame = k
				# 좌우 반전은 여유를 둬서 위아래로 걸을 때 깜빡이지 않게 한다
				if en.flip:
					if mx > walk * 0.25:
						en.flip = false
						en.sprite.flip_h = false
				elif mx < -walk * 0.25:
					en.flip = true
					en.sprite.flip_h = true
		en.pos += (move + en.push) * delta
		en.push = en.push.move_toward(Vector2.ZERO, 400.0 * delta)
		en.pos = en.pos.clamp(arena_rect.position, arena_rect.end)
		var ci := _cell_y(en.pos.y) * _cols + _cell_x(en.pos.x)
		var bucket: Array[Enemy] = _cells[ci]
		if bucket.is_empty():
			_used.append(ci)
		elif not en.anchored: # 실험실 허수아비는 서로 밀어내지 않는다 (막혀서 제자리로 못 돌아오는 것 방지)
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
		if player and dist < en.radius + player.radius and not en.anchored:
			player.take_damage(en.contact * dmg_mult)
		_update_sprite(en, delta)
	_update_shots(delta)
	last_us = Time.get_ticks_usec() - t0

# 원거리·날아다니는 몬스터 애니메이션 (걷는 근접보다 드물어 함수로 분리: 근접 경로를 가볍게 유지)
# 걷는 중이면 걷기 칸, 멈추면 대기(겨눔) 칸, 방금 쐈으면 공격 칸. 날면 늘 같은 박자. 늘 플레이어 쪽을 본다.
func _anim_special(en: Enemy, move: Vector2, walk: float, px: float, dist: float, delta: float) -> Vector2:
	if en.atk_show > 0.0:
		en.atk_show -= delta
		en.step_off = Vector2.ZERO
		if en.shown != en.anim_atk:
			en.shown = en.anim_atk
			en.sprite.frame = en.anim_atk
			en.anim_t = _anim_ms[en.anim_base + en.anim_k] # 다시 걸을 때 첫 틱에 걷기 칸으로 돌아가게
	elif en.anim_glide:
		# 날갯짓: 멈춰 있어도 계속, 이동 속도와 무관 (발이 없으니 미끄러짐도 없다)
		var k := en.anim_k
		en.anim_t += delta * 1000.0
		if en.anim_t >= _anim_ms[en.anim_base + k] or en.shown != k:
			while en.anim_t >= _anim_ms[en.anim_base + k]:
				en.anim_t -= _anim_ms[en.anim_base + k]
				k += 1
				if k == en.anim_n:
					k = 0
			en.anim_k = k
			en.shown = k
			en.sprite.frame = k
	elif walk > 0.0:
		var k := en.anim_k
		var bi := en.anim_base + k
		move *= _anim_mult[bi]
		en.step_off += move * delta
		en.anim_t += delta * walk * en.anim_inv
		if en.anim_t >= _anim_ms[bi]:
			en.step_off = Vector2.ZERO
			while en.anim_t >= _anim_ms[en.anim_base + k]:
				en.anim_t -= _anim_ms[en.anim_base + k]
				k += 1
				if k == en.anim_n:
					k = 0
			en.anim_k = k
			en.shown = k
			en.sprite.frame = k
	elif en.anim_idle >= 0 and en.shown != en.anim_idle:
		en.shown = en.anim_idle
		en.sprite.frame = en.anim_idle
		en.step_off = Vector2.ZERO
		en.anim_t = _anim_ms[en.anim_base + en.anim_k]
	if en.flip:
		if px > dist * 0.25:
			en.flip = false
			en.sprite.flip_h = false
	elif px < -dist * 0.25:
		en.flip = true
		en.sprite.flip_h = true
	return move

func _update_sprite(en: Enemy, delta: float) -> void:
	# 시트 애니메이션: 디딘 발이 프레임 안에서 미끄러지지 않게 프레임 시작 자리에 그린다 (판정 위치는 그대로)
	en.sprite.position = (en.pos - en.step_off).round()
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
			if en.invincible:
				dummy_damage += dmg
				en.hp = en.max_hp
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
	if en.invincible:
		dummy_damage += dmg
		en.hp = en.max_hp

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
		var power := 1.6 if (MonsterData.is_large(t) or rank > 0) else 1.0
		vfx.kill_burst(pos, PixelEffectGenerator.palette_for(elements, 0), dir, power * (1.5 if rank == MonsterData.Rank.BOSS else 1.0), en.anim.frames[rank * en.anim.total + en.sprite.frame] if en.animated else en.sprite.texture)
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

# 시트를 등급별로 한 번 굽고(외곽선 색 교체) 프레임마다 AtlasTexture를 만들어 둔다.
# 스프라이트는 시트 + frame으로 칸만 바꾸고(텍스처 교체 없음), 처치 연출(_slice)에는 현재 칸의 AtlasTexture를 넘긴다.
func _build_anim(def: Dictionary) -> AnimSet:
	var a := AnimSet.new()
	var cell: int = def["cell"]
	var src: Image = (load(def["sheet"]) as Texture2D).get_image()
	src.convert(Image.FORMAT_RGBA8)
	var ms: Array = def["ms"]
	a.total = src.get_width() / cell
	a.n = ms.size() # 걷기 칸 수. 그 뒤 칸은 대기·공격
	a.idle = int(def.get("idle", -1))
	a.atk = int(def.get("attack", -1))
	a.atk_s = float(def.get("attack_s", 0.0))
	a.glide = bool(def.get("glide", false))
	if def.has("muzzle"):
		a.muzzle = Vector2(float(def["muzzle"][0]), float(def["muzzle"][1]))
	var adv: Array = def["adv"]
	var total_ms := 0.0
	var total_adv := 0.0
	for k in range(a.n):
		total_ms += float(ms[k])
		total_adv += float(adv[k])
	a.speed = total_adv / total_ms
	for k in range(a.n):
		a.ms.append(float(ms[k]))
		# 프레임 k를 보이는 동안 몸은 다음 프레임의 adv만큼 간다
		a.mult.append(float(adv[(k + 1) % a.n]) / float(ms[k]) / a.speed)
	a.offset = Vector2(0.0, float(def.get("offset_y", 0.0)))
	for r in range(3):
		var img := src
		if r > 0:
			# 등급 테: 어두운 외곽선은 그대로 두고 그 바깥 1px에 등급 색을 두른다
			# (외곽선 자체를 바꾸면 해골처럼 밝은 몸은 테와 섞여 온몸이 금색으로 보인다). 로드 때 한 번만.
			img = src.duplicate() as Image
			var w := img.get_width()
			var h := img.get_height()
			for y in h:
				for x in w:
					if src.get_pixel(x, y).a > 0.0:
						continue
					var cx := x % cell
					var ring := (y > 0 and src.get_pixel(x, y - 1) == SHEET_OUTLINE) \
						or (y < h - 1 and src.get_pixel(x, y + 1) == SHEET_OUTLINE) \
						or (cx > 0 and src.get_pixel(x - 1, y) == SHEET_OUTLINE) \
						or (cx < cell - 1 and src.get_pixel(x + 1, y) == SHEET_OUTLINE)
					if ring:
						img.set_pixel(x, y, RANK_OUTLINE[r])
		var tex := ImageTexture.create_from_image(img)
		a.sheets.append(tex)
		for k in range(a.total):
			var at := AtlasTexture.new()
			at.atlas = tex
			at.region = Rect2(k * cell, 0, cell, cell)
			a.frames.append(at)
	return a

func _build_shot_textures() -> void:
	var sheet: Texture2D = load(SHOT_SHEET)
	for k in range(8):
		var ar := AtlasTexture.new()
		ar.atlas = sheet
		ar.region = Rect2(k * 13, 0, 11, 11)
		_arrow_tex.append(ar)
		var bo := AtlasTexture.new()
		bo.atlas = sheet
		bo.region = Rect2(k * 13, 11, 13, 13)
		_bolt_tex.append(bo)
	for li in range(SHOT_LOOKS.size()):
		var arr: Array[Texture2D] = []
		for k in range(8):
			var at := AtlasTexture.new()
			at.atlas = sheet
			at.region = Rect2(k * 13, 24 + li * 13, 13, 13)
			arr.append(at)
		_look_tex[SHOT_LOOKS[li]] = arr

# ---------------------------------------------------------------- 적 탄
func _fire_shot(en: Enemy, dir: Vector2) -> void:
	if _shot_n >= MAX_SHOTS:
		return
	var i := _shot_n
	_shot_n += 1
	var sh := en.shot
	var spd: float = sh["speed"]
	var start := en.pos + dir * en.radius
	if en.animated and en.anim.muzzle != Vector2.ZERO:
		# 그림 속 활·손 위치에서 쏘고, 거기서 플레이어를 다시 겨눈다 (판정은 그대로 플레이어 중심에 닿는다)
		var m := en.anim.muzzle
		start = en.pos + Vector2(m.x if dir.x >= 0.0 else -m.x, m.y)
		if player:
			var to := player.global_position - start
			var l := to.length()
			if l > 1.0:
				dir = to / l
	_shot_pos[i] = start
	_shot_vel[i] = dir * spd
	_shot_life[i] = float(sh["range"]) * 1.6 / spd
	_shot_dmg[i] = float(sh["dmg"]) * float(MonsterData.RANK_DATA[en.rank]["contact"]) * en.power * dmg_mult
	_shot_r[i] = float(sh["radius"])
	var k := int(roundf(dir.angle() / (PI * 0.25))) & 7
	if sh.has("look"):
		_shot_tex[i] = _look_tex[sh["look"]][k]
	elif int(MonsterData.TYPES[en.type]["attack"]) == MonsterData.Attack.MAGIC:
		_shot_tex[i] = _bolt_tex[k]
	else:
		_shot_tex[i] = _arrow_tex[k]

func _update_shots(delta: float) -> void:
	if _shot_n == 0:
		if _shots_drawn:
			_shots_drawn = false
			_shot_layer.queue_redraw()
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
	_shot_layer.queue_redraw()

func shot_count() -> int:
	return _shot_n

func _draw_shots() -> void:
	for i in range(_shot_n):
		var t: Texture2D = _shot_tex[i]
		_shot_layer.draw_texture(t, (_shot_pos[i] - t.get_size() * 0.5).round())
