# spell_runtime.gd
# 장착 주문 슬롯 자동 시전 + 주문 오브젝트(투사체/장판/오라/정령) 풀 + 트리거 하위 주문 실행.
#
# 성능 가드레일
#  - 주문 오브젝트는 MAX_OBJECTS(300)개를 미리 만들어 재사용. 넘치면 가장 오래된 것부터 회수.
#  - 프레임당 트리거 하위 주문 시전 수 상한(MAX_TRIGGER_CASTS_PER_FRAME). 초과분은 버린다.
#  - 충돌은 EnemyManager의 공간 해시로 거리 계산 (물리 엔진 미사용).
#  - 텍스처는 PixelEffectGenerator 캐시만 사용 (매 프레임 픽셀 계산 없음).
class_name SpellRuntime
extends Node2D

signal cast_fired(slot_index: int)
signal overload_maxed            # 과부하 게이지가 상한(100)에 닿은 순간

const MAX_OBJECTS := 300
const MAX_TRIGGER_CASTS_PER_FRAME := 48
const MAX_PENDING := 128     # 메아리 재시전 대기열 상한 (트리거 연쇄로 무한히 쌓이지 않게)
const ECHO_DELAY := 0.4
const TARGET_RANGE := 240.0
# 장판 중심의 최대 거리. 적이 더 멀면 그쪽 길목에 깐다 (세로 화면 반폭 180, 가로 화면 반높이 135 안쪽)
const ZONE_CAST_RANGE := 110.0
const TICK := 0.5           # 장판/오라 피해 주기 (표의 피해는 초당)
const ORBIT_RADIUS := 34.0
const ORBIT_TICK := 0.4     # 정령이 같은 적을 다시 때리는 간격
const AREA_FRAME_TIME := 0.28   # 장판·오라·정령의 두 장 교대 간격
const AREA_GROW := 0.16         # 펼쳐지는 시간
const AREA_SHRINK := 0.22       # 오므라드는 시간
const AREA_Z := -6              # 이 노드(z 1) 기준: 바닥(-10) 위, 적(0) 아래에 깔린다
# 과부하를 화면에 보일지 (게이지·붉은 테두리·문구·흔들림·위험 표시). 꺼도 경량 모드와 히트스톱 생략은 뒤에서 그대로 돈다.
const SHOW_OVERLOAD := false
const OVERLOAD_THRESHOLD := 150 # 1초 동안 생성된 투사체·폭발 수 임계치 (기획서)
const OVERLOAD_GAIN := 0.1      # 임계치 초과 1개당 초당 게이지 상승
const OVERLOAD_DECAY := 6.0     # 임계치 아래일 때 초당 감소
const MELTDOWN_EXIT := 60.0     # 상한 연출 해제 지점 (히스테리시스)
const HITSTOP_OFF_AT := 50.0    # 게이지가 이만큼 차면 히트스톱 생략

# 같은 장판이 이 비율(반경 기준)보다 가까이 겹치면 하나만 그린다. 피해는 모두 그대로 들어간다.
const AREA_THIN := 0.75
const REACT_FX_GAP := 0.06     # 반응 그림의 최소 간격. 그 사이 적중은 일반 적중 그림
const PLASMA_RADIUS := 22.0
const SHATTER_RADIUS := 28.0
const CRIT_COLOR := Color(1.0, 0.95, 0.46)
const CHAIN_POPUP := Color(1.0, 0.9, 0.0)
const CHAIN_COLOR := Color("ffffff")    # 번개 팔레트 코어색 (매 연쇄마다 배열을 만들지 않도록 상수)
const SHOT_FRAME_TIME := 0.08   # 투사체 깜빡임 간격
const ARROW_OFFSET := Vector2(-5, 0) # 화살 촉이 판정 중심에 오도록 그림을 뒤로 민다
const ARROW_SNAP := PI / 16.0   # 그림 각도만 11.25도 단위로 맞춘다 (어중간한 각도의 픽셀 깨짐 방지). 이동 방향은 그대로
const NO_ELEMENTS: Array = []
# 카운터 키 문자열을 매 적중마다 이어 붙이지 않도록 미리 만든 키
const REACTION_KEYS := {"STEAM": "reaction_STEAM", "SHATTER": "reaction_SHATTER", "FIRESTORM": "reaction_FIRESTORM",
	"LAVA": "reaction_LAVA", "THUNDERCLOUD": "reaction_THUNDERCLOUD", "PLASMA": "reaction_PLASMA", "EROSION": "reaction_EROSION"}
const TRIGGER_KEYS := {"hit": "trigger_hit", "kill": "trigger_kill", "expire": "trigger_expire", "periodic": "trigger_periodic"}
const E := SpellCompiler.Element
const F := SpellCompiler.Form

enum Kind { PROJECTILE, ZONE, AURA, ORBITER }

class SpellObj:
	var idx := 0
	var active := false
	var kind := 0
	var spell: Dictionary
	var tex: Texture2D
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var life := 0.0
	var max_life := 1.0
	var radius := 4.0
	var pierce_left := 0
	var bounce_left := 0
	var homing := 0.0
	var target: EnemyManager.Enemy
	var target_serial := -1
	var retarget_t := 0.0
	var tick_t := 0.0
	var periodic_t := 1.0
	var hit: Dictionary = {}
	var sprite: Sprite2D
	var order := 0
	var depth := 0
	var follow_player := false
	var orbit_angle := 0.0
	var base_scale := 1.0 # 장판·오라의 다 펼쳐진 크기
	var grown := false

class Slot:
	var recipe: Dictionary
	var spell: Dictionary
	var cd := 0.0
	var saved := 0.0 # 마나를 기다리는 동안 이 슬롯 몫으로 모아 둔 마나 (다른 슬롯이 쓰지 못한다)
	var enabled := true

var player: ArenaPlayer
var enemies: EnemyManager
var vfx: VfxPool
var popups: DamagePopups
var arena_rect := Rect2(0, 0, 960, 640)

var slots: Array[Slot] = []
var active_count := 0
var recycled_total := 0
var throttled_triggers := 0
var overload_gauge := 0.0     # 0~100 (감시자 연동은 다음 단계)
var spawned_last_second := 0  # 최근 1초(0.1초 버킷 10개 이동창) 투사체·폭발 생성 수
var meltdown := false          # 게이지 상한: 장식 효과·작은 숫자를 줄이는 경량 모드
var meltdown_count := 0
var peak_per_second := 0
var waiting_for_mana := false
var dropped_echoes := 0
var last_us := 0 # 지난 물리 프레임 처리 시간 (디버그 HUD/테스트용)
# 테스트/디버그용 누적 카운터: 시전, 메아리, 트리거 이벤트별, 원소 반응별
var counters := {"casts": 0, "echo_casts": 0, "spawned": 0, "hits": 0}

var _objs: Array[SpellObj] = []
var _free: Array[int] = []
var _order := 0
var _pending: Array[Dictionary] = []  # 메아리 재시전 대기열
var _trigger_budget := MAX_TRIGGER_CASTS_PER_FRAME
var _spawn_counter := 0
var _bucket_t := 0.0
var _shot_t := 0.0
var _shot_frame := 0          # 모든 투사체가 시계 하나를 같이 쓴다
var _shot_flip := false       # 이번 프레임에 그림이 바뀌었는가
var _area_t := 0.0
var _area_frame := 0
var _area_flip := false
# 화면에 그리는 장판 목록 (크기 고정, 앞에서 _shown_n개만 유효)
var _shown_areas: Array[SpellObj] = []
var _shown_n := 0
var _buckets := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
var _bucket_i := 0
var _buf: Array = []
# 폭발·장판·파동 대상 목록: 트리거로 재귀 호출되므로 깊이별 버퍼를 빌려 쓴다 (duplicate 할당 제거)
var _buf_pool: Array[Array] = []
var _buf_depth := 0
var _chain_ex := {}
var _bounds := Rect2()   # 투사체 소멸 경계 (아레나 + 32px), 매 프레임 grow 계산 제거
var _reaction_popup_t := 0.0
var _react_fx_t := 0.0
var _hit_alt := 0 # 이중 원소: 적중 그림을 두 원소가 번갈아 쓴다
var _rr := 0 # 풀이 가득 찼을 때 회수할 슬롯 (라운드로빈 = 가장 오래 전에 재사용된 슬롯)

func _ready() -> void:
	_shown_areas.resize(MAX_OBJECTS)
	for i in range(MAX_OBJECTS):
		var o := SpellObj.new()
		o.idx = i
		o.sprite = Sprite2D.new()
		o.sprite.visible = false
		add_child(o.sprite)
		_objs.append(o)
		_free.append(MAX_OBJECTS - 1 - i)

# ---------------------------------------------------------------- 슬롯
func set_loadout(recipes: Array) -> void:
	slots.clear()
	for r in recipes:
		var s := Slot.new()
		s.recipe = r
		s.spell = SpellCompiler.compile(r)
		_prebake(s.spell)
		s.cd = 0.2 * slots.size()
		slots.append(s)

# 조합이 확정되는 시점에 하위 주문까지 텍스처를 미리 구워 둔다.
func _prebake(spell: Dictionary) -> void:
	_bake_textures(spell)
	for sub in spell["triggered_spells"]:
		_prebake(sub)

# 텍스처를 컴파일된 주문에 붙여 둔다: 시전 때 캐시 키 문자열을 만들지 않는다.
static func _bake_textures(spell: Dictionary) -> void:
	var form: int = spell["form"]
	match form:
		F.ARROW, F.ORB:
			spell["tex"] = PixelEffectGenerator.get_shot(spell)
		F.ZONE, F.AURA:
			spell["tex"] = PixelEffectGenerator.get_area(spell)
		F.SUMMON:
			spell["tex"] = PixelEffectGenerator.get_spirit(spell)
		_:
			spell["tex"] = null # 파동은 VfxPool이 시트에서 바로 그린다

# ---------------------------------------------------------------- 레벨업 카드 연결
func recipes() -> Array:
	var out: Array = []
	for s in slots:
		out.append(s.recipe)
	return out

# 새 슬롯: 조합 확정 → 컴파일 → 하위 주문까지 텍스처 베이크(cache_key 기준 한 번)
func add_slot(recipe: Dictionary) -> void:
	var s := Slot.new()
	s.recipe = recipe
	s.spell = SpellCompiler.compile(recipe)
	_prebake(s.spell)
	s.cd = 0.1
	slots.append(s)

# 기존 슬롯에 합산된 레시피 반영. 이미 날아가는 오브젝트는 예전 주문 그대로 끝까지 간다.
func set_slot_recipe(i: int, recipe: Dictionary) -> void:
	var s := slots[i]
	s.recipe = recipe
	s.spell = SpellCompiler.compile(recipe)
	_prebake(s.spell)
	s.cd = minf(s.cd, 0.1) # 바뀐 주문을 바로 보여준다

func toggle_slot(i: int) -> void:
	if i >= 0 and i < slots.size():
		slots[i].enabled = not slots[i].enabled

func clear_all() -> void:
	for o in _objs:
		if o.active:
			_release(o)
	_pending.clear()
	overload_gauge = 0.0
	meltdown = false
	_buckets.fill(0)
	_set_lite(false)

# ---------------------------------------------------------------- 메인 루프
func reset_counters() -> void:
	counters = {"casts": 0, "echo_casts": 0, "spawned": 0, "hits": 0}

func _count(key: String, n := 1) -> void:
	counters[key] = int(counters.get(key, 0)) + n

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_physics_step(delta * HitStop.scale)
	last_us = Time.get_ticks_usec() - t0

func _physics_step(delta: float) -> void:
	_trigger_budget = MAX_TRIGGER_CASTS_PER_FRAME
	_bounds = arena_rect.grow(32.0)
	_reaction_popup_t = maxf(0.0, _reaction_popup_t - delta)
	_react_fx_t = maxf(0.0, _react_fx_t - delta)
	_tick_overload(delta)
	if player == null or player.dead:
		_update_objects(delta)
		return

	waiting_for_mana = false
	# 마나 나누기: 기다리는 슬롯마다 회복량을 똑같이 나눠 모은다. 싼 주문은 자기 몫으로 계속 쏘고,
	# 비싼 주문은 자기 몫을 모아 언젠가는 반드시 나간다.
	var share := ArenaPlayer.MANA_REGEN * delta / maxi(1, slots.size())
	var saved_all := 0.0
	for s in slots:
		if not s.enabled:
			s.saved = 0.0
		saved_all += s.saved
	for i in range(slots.size()):
		var s := slots[i]
		s.cd = maxf(0.0, s.cd - delta)
		if not s.enabled or s.cd > 0.0:
			continue
		var cost := cast_cost(s.spell)
		var others := saved_all - s.saved
		var keep := 0.0 if s.saved >= cost else others # 자기 몫을 다 모았으면 남의 몫과 상관없이 쏜다
		if not player.can_pay(cost + keep, (s.spell["risk_tags"] as Array).has("SELF_HP_COST")):
			waiting_for_mana = true
			var before := s.saved
			s.saved = minf(cost, s.saved + share)
			saved_all += s.saved - before
			continue
		if _try_cast_slot(s, cost, keep):
			saved_all = others
			s.saved = 0.0
			s.cd = float(s.spell["cooldown"])
			cast_fired.emit(i)

	# 메아리 재시전
	for j in range(_pending.size() - 1, -1, -1):
		var p := _pending[j]
		p["t"] -= delta
		if p["t"] <= 0.0:
			_pending.remove_at(j)
			var origin: Vector2 = p["origin"]
			var dir: Vector2 = p["dir"]
			if p["from_player"]:
				origin = player.cast_origin() # 지팡이 보주에서 발사
				var tgt := enemies.nearest(player.global_position, TARGET_RANGE * 1.5)
				if tgt:
					dir = (tgt.pos - origin).normalized()
			_count("echo_casts")
			_fire(p["spell"], origin, dir, p["depth"], p["from_player"])

	_update_objects(delta)

# 실제로 내는 마나. 비용이 최대 마나보다 큰 주문은 마나가 가득 찼을 때 전부 써서 시전한다 (영영 못 쏘는 일이 없게).
static func cast_cost(spell: Dictionary) -> float:
	return minf(float(spell["mana_cost"]), ArenaPlayer.MAX_MANA)

func _try_cast_slot(s: Slot, cost: float, keep: float) -> bool:
	var spell := s.spell
	var risk: Array = spell["risk_tags"]
	var blood := risk.has("SELF_HP_COST")
	var tgt := enemies.nearest(player.global_position, TARGET_RANGE)
	if tgt == null:
		return false
	var origin := player.cast_origin() # 지팡이 보주에서 발사
	player.spend(cost, blood, keep)
	if risk.has("SELF_HP_COST"):
		player.hp = maxf(1.0, player.hp - 1.0) # 피의 계약 대가
	cast_spell(spell, origin, (tgt.pos - origin).normalized(), 0, true)
	return true

func cast_spell(spell: Dictionary, origin: Vector2, dir: Vector2, depth: int, from_player: bool) -> void:
	var casts := maxi(1, int(spell["cast_count"]))
	_count("casts")
	_fire(spell, origin, dir, depth, from_player)
	for c in range(1, casts):
		if _pending.size() >= MAX_PENDING:
			dropped_echoes += casts - c
			break
		_pending.append({"t": ECHO_DELAY * c, "spell": spell, "origin": origin, "dir": dir,
			"depth": depth, "from_player": from_player})

func _fire(spell: Dictionary, origin: Vector2, dir: Vector2, depth: int, from_player: bool) -> void:
	if dir.length_squared() < 0.0001:
		dir = Vector2.from_angle(randf() * TAU)
	var n := maxi(1, int(spell["proj_count"]))
	var form: int = spell["form"]
	if not spell.has("tex"):
		_bake_textures(spell) # 슬롯을 거치지 않은 직접 시전
	var tex: Texture2D = spell["tex"]
	if from_player: # 발사 빛은 직접 쏠 때만 (트리거 하위 주문은 생략)
		vfx.cast(origin, spell["elements"][0])
	match form:
		F.ARROW, F.ORB:
			var spread := minf(deg_to_rad(12.0) * (n - 1), deg_to_rad(150.0))
			if n >= 12:
				spread = TAU * (1.0 - 1.0 / n) # 아주 많으면 원형 탄막
			for k in range(n):
				var a := dir.angle() + (0.0 if n == 1 else lerpf(-spread * 0.5, spread * 0.5, float(k) / (n - 1)))
				var o := _spawn(Kind.PROJECTILE, spell, tex, origin, depth)
				var spd: float = spell["speed"]
				o.vel = Vector2.from_angle(a) * spd
				o.life = float(spell["duration"])
				o.max_life = o.life
				o.radius = 5.0 if form == F.ARROW else 7.0
				o.pierce_left = int(spell["pierce"])
				o.bounce_left = int(spell["bounce"])
				o.homing = float(spell["homing"])
				o.sprite.hframes = PixelEffectGenerator.SHOT_FRAMES
				o.sprite.frame = (_shot_frame + o.idx) & 1
				if form == F.ARROW:
					o.sprite.offset = ARROW_OFFSET
					o.sprite.rotation = snappedf(a, ARROW_SNAP) # 구체는 세워 둔 채로 난다 (회전하면 픽셀이 깨진다)
		F.WAVE:
			for k in range(n):
				var a := dir.angle() + (0.0 if n == 1 else lerpf(-PI * 0.6, PI * 0.6, float(k) / (n - 1)))
				_wave(spell, origin, Vector2.from_angle(a), depth)
		F.ZONE:
			for k in range(n):
				var at := origin
				if from_player:
					var tgt := enemies.nearest(origin, TARGET_RANGE)
					at = origin + (tgt.pos - origin).limit_length(ZONE_CAST_RANGE) if tgt else origin + dir * 60.0
				if n > 1:
					at += Vector2.from_angle(TAU * k / n) * float(spell["radius"]) * 0.8
				_spawn_area(Kind.ZONE, spell, tex, at, depth, false)
		F.AURA:
			for k in range(n):
				_spawn_area(Kind.AURA, spell, tex, origin, depth, from_player)
		F.SUMMON:
			for k in range(n):
				var o := _spawn_area(Kind.ORBITER, spell, tex, origin, depth, from_player)
				o.orbit_angle = TAU * k / n + randf() * 0.3
				o.radius = 7.0
				vfx.cast(origin + Vector2.from_angle(o.orbit_angle) * ORBIT_RADIUS, spell["elements"][0])

func _spawn_area(kind: int, spell: Dictionary, tex: Texture2D, at: Vector2, depth: int, follow: bool) -> SpellObj:
	var o := _spawn(kind, spell, tex, at, depth)
	o.life = float(spell["duration"])
	o.max_life = o.life
	o.radius = float(spell["radius"])
	o.follow_player = follow
	o.tick_t = 0.0
	o.sprite.hframes = PixelEffectGenerator.AREA_FRAMES
	o.sprite.frame = (_area_frame + o.idx) & 1
	if kind != Kind.ORBITER:
		o.base_scale = o.radius / PixelEffectGenerator.area_radius(o.radius)
		o.grown = false
		o.sprite.scale = Vector2.ONE * o.base_scale * 0.3
		o.sprite.z_index = AREA_Z
		_show_area(o)
	return o

# 겹친 장판 솎기: 수십 장이 쌓이면 불투명한 덩어리가 되고 그리는 비용도 커진다
func _show_area(o: SpellObj) -> void:
	var near := o.radius * AREA_THIN
	near *= near
	for i in range(_shown_n):
		var s := _shown_areas[i]
		if s != o and s.active and s.sprite.visible and s.tex == o.tex and s.pos.distance_squared_to(o.pos) < near:
			o.sprite.visible = false
			return
	o.sprite.visible = true
	if _shown_n < MAX_OBJECTS:
		_shown_areas[_shown_n] = o
		_shown_n += 1

# 장판 프레임이 바뀔 때(0.28초)마다 다시 고른다: 대표가 끝나면 남은 장판이 이어받는다
func _refresh_areas() -> void:
	_shown_n = 0
	for o in _objs:
		if o.active and (o.kind == Kind.ZONE or o.kind == Kind.AURA):
			_show_area(o)

func _wave(spell: Dictionary, origin: Vector2, dir: Vector2, depth: int) -> void:
	# 파동: 전방 부채꼴 즉발 피해. 오브젝트 대신 밀려나가는 이펙트만 남긴다.
	var r: float = float(spell["radius"])
	vfx.wave(origin, dir, spell["elements"][0], r, _second_element(spell))
	_spawn_counter += 1
	var targets := _take_buf()
	enemies.query_circle(origin, r, targets)
	var dmg: float = spell["damage_per_hit"]
	for en in targets:
		var to: Vector2 = en.pos - origin
		if to.length_squared() < 1.0 or to.normalized().dot(dir) >= 0.5:
			_hit(spell, en, dmg, dir, depth, true, null)
	_give_buf()

# ---------------------------------------------------------------- 풀
func _spawn(kind: int, spell: Dictionary, tex: Texture2D, pos: Vector2, depth: int) -> SpellObj:
	var o: SpellObj
	if not _free.is_empty():
		o = _objs[_free.pop_back()]
		active_count += 1
	else:
		# 상한 도달 → 가장 오래된 효과부터 정리 (소멸 트리거는 발동하지 않음).
		# 풀이 가득 찬 동안은 라운드로빈으로 회수하므로 O(1)이고, 회수 순서가 곧 오래된 순서다.
		o = _objs[_rr]
		_rr = (_rr + 1) % MAX_OBJECTS
		recycled_total += 1
	_order += 1
	_spawn_counter += 1
	counters["spawned"] += 1
	o.order = _order
	o.active = true
	o.kind = kind
	o.spell = spell
	o.tex = tex
	o.pos = pos
	o.vel = Vector2.ZERO
	o.depth = depth
	o.hit.clear()
	o.target = null
	o.target_serial = -1
	o.retarget_t = 0.0
	o.periodic_t = 1.0
	o.pierce_left = 0
	o.bounce_left = 0
	o.homing = 0.0
	o.follow_player = false
	if o.sprite.z_index != 0:
		o.sprite.z_index = 0
	o.sprite.flip_h = false
	o.sprite.frame = 0
	o.sprite.hframes = 1
	o.sprite.offset = Vector2.ZERO
	o.sprite.texture = tex
	o.sprite.position = pos
	o.sprite.rotation = 0.0
	o.sprite.scale = Vector2.ONE
	o.sprite.visible = true
	return o

func _release(o: SpellObj) -> void:
	o.active = false
	o.sprite.visible = false
	o.spell = {}
	_free.append(o.idx)
	active_count -= 1

func _expire(o: SpellObj) -> void:
	var spell := o.spell
	var pos := o.pos
	var dir := o.vel.normalized()
	var depth := o.depth
	_release(o)
	_run_triggers(spell, "expire", pos, dir, depth)

# ---------------------------------------------------------------- 오브젝트 갱신
func _update_objects(delta: float) -> void:
	_shot_t += delta
	_shot_flip = _shot_t >= SHOT_FRAME_TIME
	if _shot_flip:
		_shot_t = fmod(_shot_t, SHOT_FRAME_TIME)
		_shot_frame ^= 1
	_area_t += delta
	_area_flip = _area_t >= AREA_FRAME_TIME
	if _area_flip:
		_area_t = fmod(_area_t, AREA_FRAME_TIME)
		_area_frame ^= 1
		_refresh_areas()
	for o in _objs:
		if not o.active:
			continue
		o.life -= delta
		if o.life <= 0.0:
			if o.kind == Kind.PROJECTILE: # 아무것도 못 맞히고 사거리가 끝남
				vfx.fizzle(o.pos, o.spell["elements"][0])
			elif o.kind == Kind.ORBITER:
				vfx.fizzle(o.sprite.position, o.spell["elements"][0])
			_expire(o)
			continue
		# 주기마다 트리거 (1초)
		o.periodic_t -= delta
		if o.periodic_t <= 0.0:
			o.periodic_t = 1.0
			var ord := o.order
			_run_triggers(o.spell, "periodic", o.pos, o.vel.normalized(), o.depth)
			if o.order != ord:
				continue
		match o.kind:
			Kind.PROJECTILE:
				_update_projectile(o, delta)
			Kind.ZONE, Kind.AURA:
				_update_area(o, delta)
			Kind.ORBITER:
				_update_orbiter(o, delta)

func _update_projectile(o: SpellObj, delta: float) -> void:
	if o.homing > 0.0:
		o.retarget_t -= delta
		if o.target == null or not enemies.is_alive(o.target, o.target_serial) or o.retarget_t <= 0.0:
			o.retarget_t = 0.2
			o.target = enemies.nearest(o.pos, 160.0, o.hit)
			o.target_serial = o.target.serial if o.target else -1
		if o.target and enemies.is_alive(o.target, o.target_serial):
			var want := (o.target.pos - o.pos).angle()
			var cur := o.vel.angle()
			var turn := clampf(wrapf(want - cur, -PI, PI), -o.homing * 6.0 * delta, o.homing * 6.0 * delta)
			o.vel = o.vel.rotated(turn)
			if o.spell["form"] == F.ARROW:
				o.sprite.rotation = snappedf(o.vel.angle(), ARROW_SNAP) # 방향이 바뀌는 투사체만 매 프레임 회전 갱신
	if _shot_flip:
		o.sprite.frame = (_shot_frame + o.idx) & 1
	o.pos += o.vel * delta
	o.sprite.position = o.pos.round()
	if not _bounds.has_point(o.pos):
		_expire(o)
		return

	enemies.query_circle(o.pos, o.radius, _buf)
	var ord := o.order # 트리거가 풀을 꽉 채워 이 슬롯을 회수했는지 확인용
	for en in _buf:
		if o.hit.has(en.serial):
			continue
		var spell := o.spell
		var dir := o.vel.normalized()
		if spell["form"] == F.ORB:
			_explode(o, spell, o.pos, dir)
			if o.order != ord:
				return
			if o.pierce_left > 0:
				o.pierce_left -= 1
				o.hit[en.serial] = true
				continue
			_expire(o)
			return
		o.hit[en.serial] = true
		_hit(spell, en, float(spell["damage_per_hit"]), dir, o.depth, true, o)
		if o.order != ord:
			return
		if o.pierce_left > 0:
			o.pierce_left -= 1
			continue
		if o.bounce_left > 0:
			o.bounce_left -= 1
			var nxt := enemies.nearest(o.pos, 140.0, o.hit)
			if nxt:
				o.vel = (nxt.pos - o.pos).normalized() * o.vel.length()
				o.sprite.rotation = snappedf(o.vel.angle(), ARROW_SNAP)
				return
		_expire(o)
		return

func _explode(o: SpellObj, spell: Dictionary, at: Vector2, dir: Vector2) -> void:
	var r: float = spell["radius"]
	vfx.boom(at, spell["elements"][0], r, _second_element(spell))
	var targets := _take_buf()
	enemies.query_circle(at, r, targets)
	var depth := o.depth
	var dmg: float = spell["damage_per_hit"]
	_spawn_counter += 1 # 폭발 1회
	for en in targets:
		_hit(spell, en, dmg, (en.pos - at).normalized() if en.pos != at else dir, depth, true, o)
	_give_buf()

func _update_area(o: SpellObj, delta: float) -> void:
	if o.follow_player and player:
		o.pos = player.global_position
	o.sprite.position = o.pos.round()
	if _area_flip:
		o.sprite.frame = (_area_frame + o.idx) & 1
	# 펼쳐질 때와 오므라들 때만 크기를 바꾼다. 유지 중에는 실제 픽셀 크기 그대로 (회전·투명도 변화 없음)
	if not o.grown:
		var t := minf(1.0, (o.max_life - o.life) / AREA_GROW)
		o.grown = t >= 1.0
		o.sprite.scale = Vector2.ONE * o.base_scale * lerpf(0.3, 1.0, t)
	elif o.life < AREA_SHRINK:
		o.sprite.scale = Vector2.ONE * o.base_scale * (o.life / AREA_SHRINK)
	o.tick_t -= delta
	if o.tick_t > 0.0:
		return
	o.tick_t = TICK
	var dmg := float(o.spell["damage_per_hit"]) * TICK
	var targets := _take_buf()
	enemies.query_circle(o.pos, o.radius, targets)
	# 틱 도중 오브젝트가 회수돼도 이번 틱 피해는 캡처한 값으로 끝까지 처리
	var spell := o.spell
	var center := o.pos
	var depth := o.depth
	for en in targets:
		var d: Vector2 = en.pos - center
		_hit(spell, en, dmg, d.normalized() if d.length_squared() > 0.01 else Vector2.RIGHT, depth, false, null)
	_give_buf()

func _update_orbiter(o: SpellObj, delta: float) -> void:
	var center := player.global_position if (o.follow_player and player) else o.pos
	o.orbit_angle += 3.2 * delta
	var p := center + Vector2.from_angle(o.orbit_angle) * ORBIT_RADIUS
	o.vel = (p - o.pos) / maxf(delta, 0.0001)
	o.pos = p if o.follow_player else o.pos
	var draw_pos := p
	o.sprite.position = draw_pos.round()
	if _area_flip:
		o.sprite.frame = (_area_frame + o.idx) & 1
		o.sprite.flip_h = sin(o.orbit_angle) > 0.0 # 도는 방향을 바라본다
	o.tick_t -= delta
	if o.tick_t <= 0.0:
		o.tick_t = 0.1
		# 같은 적은 ORBIT_TICK마다 다시 맞을 수 있다 → hit 기록을 주기적으로 비움
		if o.retarget_t <= 0.0:
			o.retarget_t = ORBIT_TICK
			o.hit.clear()
	o.retarget_t -= delta
	enemies.query_circle(draw_pos, o.radius, _buf)
	var ord := o.order
	for en in _buf:
		if o.hit.has(en.serial):
			continue
		o.hit[en.serial] = true
		_hit(o.spell, en, float(o.spell["damage_per_hit"]), (en.pos - draw_pos).normalized(), o.depth, true, o)
		if o.order != ord:
			return

# ---------------------------------------------------------------- 적중 / 반응 / 트리거
func _hit(spell: Dictionary, en: EnemyManager.Enemy, dmg: float, dir: Vector2, depth: int, allow_chain: bool, src: SpellObj) -> void:
	if not en.alive:
		return
	var elements: Array = spell["elements"]
	var pos: Vector2 = en.pos
	var projectile := src != null and src.kind == Kind.PROJECTILE
	var res := enemies.apply_hit(en, dmg, elements, spell["reaction"], dir, spell.get("status_power", 1.0), projectile)
	# apply_hit의 결과 Dictionary는 재사용되므로 바로 지역 변수로 옮긴다
	var crit: bool = res["crit"]
	var killed: bool = res["killed"]
	var dealt: float = res["damage"]
	var reaction: String = res["reaction"]
	var pal := PixelEffectGenerator.palette_for(elements, 0)
	counters["hits"] += 1
	popups.spawn(pos + Vector2(0, -8), dealt, CRIT_COLOR if crit else pal[1], crit, false, killed)
	if reaction != "NONE" and _react_fx_t <= 0.0:
		_react_fx_t = REACT_FX_GAP
		var react_r := SHATTER_RADIUS if reaction == "SHATTER" else (PLASMA_RADIUS if reaction == "PLASMA" else 16.0)
		vfx.react(pos, reaction, pal, react_r)
	else:
		_hit_alt ^= 1
		vfx.hit(pos, elements[_hit_alt if elements.size() > 1 else 0], pal, crit)
	# 히트스톱: 치명타·파쇄만 (자잘한 적중마다 멈추면 끊김처럼 느껴진다). 최소 간격은 HitStop이 지킨다.
	if crit:
		HitStop.request(HitStop.CRIT)
	elif reaction == "SHATTER":
		HitStop.request(HitStop.SHATTER)
	_apply_reaction_extras(reaction, pos, dealt, en)

	# 번개: 근처 적 1명에게 연쇄 (연쇄 피해는 다시 연쇄/트리거하지 않음)
	if allow_chain and elements.has(E.LIGHTNING):
		_chain_ex.clear()
		_chain_ex[en.serial] = true
		var nxt := enemies.nearest(pos, 72.0, _chain_ex)
		if nxt:
			vfx.chain(pos, nxt.pos, CHAIN_COLOR)
			var r2 := enemies.apply_hit(nxt, dmg * 0.5, NO_ELEMENTS, "NONE", (nxt.pos - pos).normalized())
			var r2_killed: bool = r2["killed"]
			popups.spawn(nxt.pos + Vector2(0, -8), r2["damage"], CHAIN_POPUP, false, true)
			counters["chain"] = counters.get("chain", 0) + 1
			if r2_killed:
				_run_triggers(spell, "kill", nxt.pos, dir, depth)

	_run_triggers(spell, "hit", pos, dir, depth)
	if killed:
		_run_triggers(spell, "kill", pos, dir, depth)

static func _second_element(spell: Dictionary) -> int:
	var elements: Array = spell["elements"]
	return elements[1] if elements.size() > 1 else -1

func _apply_reaction_extras(reaction: String, pos: Vector2, dmg: float, en: EnemyManager.Enemy) -> void:
	if reaction == "NONE":
		return
	_count(REACTION_KEYS.get(reaction, "reaction_" + reaction))
	if _reaction_popup_t <= 0.0:
		_reaction_popup_t = 0.12
		var label: String = CardDeck.reaction_name(reaction) + "!"
		popups.spawn_text(pos + Vector2(0, -18), label, Color.WHITE)
	if reaction == "PLASMA" or reaction == "SHATTER":
		_spawn_counter += 1 # 반응 폭발 1회
	match reaction:
		"PLASMA":
			# 프로토타입 임시 반응: 적중 지점 작은 폭발
			_area_damage(pos, PLASMA_RADIUS, dmg * 0.5, en)
		"SHATTER":
			_area_damage(pos, SHATTER_RADIUS, dmg * 0.3, en)

func _area_damage(pos: Vector2, r: float, dmg: float, skip: EnemyManager.Enemy) -> void:
	var targets := _take_buf()
	enemies.query_circle(pos, r, targets)
	for e2 in targets:
		if e2 == skip or not e2.alive:
			continue
		var rr := enemies.apply_hit(e2, dmg, NO_ELEMENTS, "NONE", (e2.pos - pos).normalized())
		popups.spawn(e2.pos + Vector2(0, -8), rr["damage"], Color.WHITE, false, true)
	_give_buf()

# 재귀 안전한 임시 배열 대여 (깊이마다 하나씩 만들어 두고 계속 재사용)
func _take_buf() -> Array:
	if _buf_depth >= _buf_pool.size():
		_buf_pool.append([])
	var b: Array = _buf_pool[_buf_depth]
	_buf_depth += 1
	return b

func _give_buf() -> void:
	_buf_depth -= 1
	_buf_pool[_buf_depth].clear()

func _run_triggers(spell: Dictionary, event: String, pos: Vector2, dir: Vector2, depth: int) -> void:
	if spell.is_empty():
		return
	for sub in spell["triggered_spells"]:
		if sub["trigger_event"] != event:
			continue
		if _trigger_budget <= 0:
			throttled_triggers += 1
			continue
		_trigger_budget -= 1
		_count(TRIGGER_KEYS.get(event, "trigger_" + event))
		var d := dir
		var tgt := enemies.nearest(pos, 160.0)
		if tgt and tgt.pos.distance_squared_to(pos) > 4.0:
			d = (tgt.pos - pos).normalized()
		elif d.length_squared() < 0.01:
			d = Vector2.from_angle(randf() * TAU)
		cast_spell(sub, pos, d, depth + 1, false)

# ---------------------------------------------------------------- 과부하 게이지
# 1초당 생성되는 투사체·폭발(파동·구체 폭발·반응 폭발) 수를 0.1초 버킷 10개 이동창으로 센다.
# (타격 스파크·파편 같은 장식 이펙트는 세지 않는다: 주문이 얼마나 '폭주'하는지만 본다)
#   임계치(150/s) 초과 → 초과분만큼 게이지 상승 / 이하 → 감소
#   70% 경고(HUD 붉은 테두리, SHOW_OVERLOAD일 때만) / 50% 이상 히트스톱 생략 / 100% 상한 → 경량 모드(meltdown)
func _tick_overload(delta: float) -> void:
	_bucket_t += delta
	while _bucket_t >= 0.1:
		_bucket_t -= 0.1
		_buckets[_bucket_i] = _spawn_counter
		_spawn_counter = 0
		_bucket_i = (_bucket_i + 1) % _buckets.size()
		var sum := 0
		for b in _buckets:
			sum += b
		spawned_last_second = sum
		peak_per_second = maxi(peak_per_second, sum)
	var rate := spawned_last_second
	if rate > OVERLOAD_THRESHOLD:
		overload_gauge = minf(100.0, overload_gauge + (rate - OVERLOAD_THRESHOLD) * OVERLOAD_GAIN * delta)
	else:
		overload_gauge = maxf(0.0, overload_gauge - OVERLOAD_DECAY * delta)
	HitStop.suppressed = overload_gauge >= HITSTOP_OFF_AT
	if not meltdown and overload_gauge >= 100.0:
		meltdown = true
		meltdown_count += 1
		_set_lite(true)
		overload_maxed.emit()
	elif meltdown and overload_gauge < MELTDOWN_EXIT:
		meltdown = false
		_set_lite(false)

func _set_lite(on: bool) -> void:
	if vfx:
		vfx.lite = on
	if popups:
		popups.lite = on
