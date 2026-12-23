# combo_scenario_test.gd
# '부서지는 조합' 시나리오 테스트. 적을 정해진 자리에 멈춰 세워 두고 주문을 직접 시전한 뒤,
# 투사체 수 / 메아리 / 트리거 4종 / 관통·튕김 / 원소 반응 / 팝업·이펙트 발동을 카운터로 확인한다.
# 헤드리스 실행 시 실패 개수를 종료 코드로 돌려준다.
extends Node

const E := SpellCompiler.Element
const F := SpellCompiler.Form

var arena: Arena
var rt: SpellRuntime
var _fails := 0
var _passes := 0

func _ready() -> void:
	arena = (load("res://scenes/arena/arena.tscn") as PackedScene).instantiate()
	arena.spawning = false
	arena.leveling = false # 레벨업 일시정지가 시나리오 타이밍을 깨지 않게
	HitStop.enabled = false # 히트스톱이 메아리 0.4초 같은 시간 검증을 흔들지 않게
	add_child(arena)
	await get_tree().physics_frame
	rt = arena.runtime
	arena.player.god = true
	for s in rt.slots:
		s.enabled = false # 슬롯 자동 시전은 끄고 직접 시전만 측정

	await _case_split()
	await _case_split_echo_18()
	await _case_echo_delay()
	await _case_on_hit()
	await _case_on_kill_chain()
	await _case_on_expire()
	await _case_periodic()
	await _case_pierce()
	await _case_bounce()
	await _case_reaction_steam()
	await _case_reaction_shatter()
	await _case_reaction_plasma()
	await _case_shot_fx()
	await _case_reaction_fx()
	await _case_area_thin()
	await _case_zone_cast()
	await _case_no_dead_slot()
	await _case_feedback()

	print("\nCOMBO SCENARIO RESULT: %d passed, %d failed" % [_passes, _fails])
	if DisplayServer.get_name() == "headless":
		get_tree().quit(_fails)

# ---------------------------------------------------------------- 도우미
func _expect(cond: bool, label: String) -> void:
	if cond:
		_passes += 1
		print("  PASS  ", label)
	else:
		_fails += 1
		printerr("  FAIL  ", label)

func _reset() -> void:
	arena.enemies.reset()
	rt.clear_all()
	rt.reset_counters()
	arena.vfx.clear_all()
	arena.popups.clear_all()
	arena.player.position = arena.arena_rect.get_center()
	await _frames(2)

# 움직이지 않는 적 (hp 배수로 단단함 조절)
func _dummy(offset: Vector2, hp_mult := 50.0) -> EnemyManager.Enemy:
	arena.enemies.spawn(EnemyManager.Type.GRUNT, arena.player.position + offset, hp_mult)
	var en := arena.enemies.last_spawned
	en.speed = 0.0
	return en

func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().physics_frame

func _seconds(t: float) -> void:
	await _frames(int(ceil(t * Engine.physics_ticks_per_second)))

func _cast(recipe: Dictionary, dir := Vector2.RIGHT) -> Dictionary:
	var spell := SpellCompiler.compile(recipe)
	rt.cast_spell(spell, arena.player.position, dir, 0, false)
	return spell

func _c(key: String) -> int:
	return int(rt.counters.get(key, 0))

# ---------------------------------------------------------------- 시나리오
func _case_split() -> void:
	print("\n[분열 x3]")
	await _reset()
	_cast(SpellPresets.recipe([E.ICE], F.ARROW, ["split"]))
	_expect(_c("spawned") == 3 and rt.active_count == 3, "화살 3발 생성 (생성 %d, 활성 %d)" % [_c("spawned"), rt.active_count])

func _case_split_echo_18() -> void:
	print("\n[분열 2 + 메아리 = 9발 x 2회 = 18발]")
	await _reset()
	var sp := _cast(SpellPresets.recipe([E.FIRE], F.ARROW, ["split", "split", "echo"]))
	_expect(_c("spawned") == 9, "즉시 9발 (%d)" % _c("spawned"))
	await _seconds(0.5)
	_expect(_c("spawned") == 18 and _c("echo_casts") == 1, "0.4초 뒤 메아리 9발 추가 → 18발 (%d)" % _c("spawned"))
	_expect((sp["risk_tags"] as Array).has("OVERLOAD_RISK"), "OVERLOAD_RISK 표시")

func _case_echo_delay() -> void:
	print("\n[메아리 x2 = 4회, 0.4초 간격]")
	await _reset()
	_cast(SpellPresets.recipe([E.LIGHTNING], F.ORB, ["echo", "echo"]))
	await _seconds(0.3)
	var at_03 := _c("echo_casts")
	await _seconds(1.0)
	_expect(at_03 == 0 and _c("echo_casts") == 3, "0.3초엔 0회, 1.3초엔 재시전 3회 (%d → %d)" % [at_03, _c("echo_casts")])

func _case_on_hit() -> void:
	print("\n[적중 시 하위 주문]")
	await _reset()
	_dummy(Vector2(40, 0))
	await _frames(2)
	_cast(SpellPresets.recipe([E.FIRE], F.ARROW, [SpellPresets.mod("on_hit", SpellPresets.recipe([E.LIGHTNING], F.ARROW, ["split"]))]))
	await _seconds(0.5)
	_expect(_c("trigger_hit") >= 1, "적중 트리거 발동 (%d회)" % _c("trigger_hit"))
	_expect(_c("spawned") >= 4, "부모 1발 + 하위 3발 이상 생성 (%d)" % _c("spawned"))

func _case_on_kill_chain() -> void:
	print("\n[처치 시 연쇄: 연쇄 정화]")
	await _reset()
	for i in range(6):
		_dummy(Vector2(50 + i * 14, (i % 2) * 10 - 5), 0.2) # 약한 적 무리
	await _frames(2)
	_cast(SpellPresets.recipe([E.LIGHTNING], F.ORB, [SpellPresets.mod("on_kill", SpellPresets.recipe([E.LIGHTNING], F.ARROW, ["split"]))]))
	await _seconds(1.5)
	_expect(_c("trigger_kill") >= 2, "처치 트리거가 연쇄로 여러 번 발동 (%d회)" % _c("trigger_kill"))
	_expect(arena.enemies.alive_count <= 2, "무리 대부분 처치 (남은 적 %d)" % arena.enemies.alive_count)

func _case_on_expire() -> void:
	print("\n[소멸 시 하위 주문]")
	await _reset()
	_cast(SpellPresets.recipe([E.FIRE], F.ARROW, [SpellPresets.mod("on_expire", SpellPresets.recipe([E.FIRE], F.ZONE))]), Vector2.UP)
	await _seconds(1.4) # 화살 지속 1.2초
	_expect(_c("trigger_expire") == 1, "화살 소멸 시 1회 발동 (%d)" % _c("trigger_expire"))
	_expect(rt.active_count >= 1, "소멸 지점에 장판 생성 (활성 %d)" % rt.active_count)

func _case_periodic() -> void:
	print("\n[주기마다 하위 주문]")
	await _reset()
	_dummy(Vector2(0, 80))
	await _frames(2)
	_cast(SpellPresets.recipe([E.FIRE], F.SUMMON, [SpellPresets.mod("periodic", SpellPresets.recipe([E.FIRE], F.ARROW, ["split"]))]))
	await _seconds(2.2)
	_expect(_c("trigger_periodic") >= 2, "1초마다 발동 → 2.2초에 2회 이상 (%d)" % _c("trigger_periodic"))

func _case_pierce() -> void:
	print("\n[관통 2: 일렬 적 3명]")
	await _reset()
	for i in range(3):
		_dummy(Vector2(40 + i * 24, 0))
	await _frames(2)
	_cast(SpellPresets.recipe([E.WIND], F.ARROW, ["pierce", "pierce"]))
	await _seconds(0.8)
	_expect(_c("hits") == 3, "한 발이 3명을 모두 맞춤 (%d hit)" % _c("hits"))

func _case_bounce() -> void:
	print("\n[튕김 1: 두 번째 적으로 꺾임]")
	await _reset()
	_dummy(Vector2(40, 0))
	_dummy(Vector2(40, 60)) # 직선 경로 밖
	await _frames(2)
	_cast(SpellPresets.recipe([E.ICE], F.ARROW, ["bounce"]))
	await _seconds(0.8)
	_expect(_c("hits") == 2, "튕겨서 경로 밖 적까지 2회 적중 (%d)" % _c("hits"))

func _case_reaction_steam() -> void:
	print("\n[반응: 불+얼음 = 증기]")
	await _reset()
	var en := _dummy(Vector2(40, 0))
	await _frames(2)
	_cast(SpellPresets.recipe([E.FIRE, E.ICE], F.ARROW))
	await _seconds(0.4)
	_expect(_c("reaction_STEAM") >= 1 and en.vuln_t > 0.0, "증기 발동 + 받는 피해 증가 상태")

func _case_reaction_shatter() -> void:
	print("\n[반응: 빙결된 적 + 번개 = 파쇄 (교차 주문)]")
	await _reset()
	var en := _dummy(Vector2(40, 0), 500.0)
	await _frames(2)
	for i in range(3):
		_cast(SpellPresets.recipe([E.ICE], F.ARROW))
		await _seconds(0.25)
	var frozen := en.frozen_t > 0.0
	var hp_before := en.hp
	_cast(SpellPresets.recipe([E.LIGHTNING], F.ARROW))
	await _seconds(0.3)
	_expect(frozen, "얼음 3회 적중 → 빙결")
	_expect(_c("reaction_SHATTER") >= 1, "번개 적중 시 파쇄 발동 (%d)" % _c("reaction_SHATTER"))
	_expect(hp_before - en.hp >= 29.0, "파쇄 3배 피해 (%.0f)" % (hp_before - en.hp))

func _case_reaction_plasma() -> void:
	print("\n[반응: 불+번개 = 플라즈마 소폭발]")
	await _reset()
	_dummy(Vector2(40, 0))
	var side := _dummy(Vector2(52, 10))
	await _frames(2)
	var side_hp := side.hp
	_cast(SpellPresets.recipe([E.FIRE, E.LIGHTNING], F.ARROW))
	await _seconds(0.4)
	_expect(_c("reaction_PLASMA") >= 1, "플라즈마 발동 (%d)" % _c("reaction_PLASMA"))
	_expect(side.hp < side_hp, "옆 적이 폭발/연쇄 피해를 받음")

func _case_shot_fx() -> void:
	print("\n[발사 빛·소멸 효과]")
	await _reset()
	rt.cast_spell(SpellCompiler.compile(SpellPresets.recipe([E.WIND], F.ARROW)), arena.player.position, Vector2.UP, 0, true)
	_expect(arena.vfx.active_sprites == 1, "직접 시전 → 발사 빛 1개 (%d)" % arena.vfx.active_sprites)
	await _reset()
	_cast(SpellPresets.recipe([E.WIND], F.ARROW, ["split"]), Vector2.UP)
	_expect(arena.vfx.active_sprites == 0, "하위 주문 시전은 발사 빛 없음 (%d)" % arena.vfx.active_sprites)
	await _seconds(1.25) # 화살 지속 1.2초
	_expect(arena.vfx.active_sprites == 3, "빗나간 화살 3발 → 소멸 효과 3개 (%d)" % arena.vfx.active_sprites)
	await _seconds(0.3)
	_expect(arena.vfx.active_sprites == 0, "소멸 효과가 풀로 돌아감 (%d)" % arena.vfx.active_sprites)

func _count_react_fx() -> int:
	var n := 0
	for f in arena.vfx._fx:
		if f.active and f.src.position.y >= arena.vfx.REACT_ORIGIN.y:
			n += 1
	return n

func _case_reaction_fx() -> void:
	print("\n[원소 반응·이중 원소 효과, 적 탄 순서]")
	for pair: Array in [[E.FIRE, E.ICE], [E.ICE, E.LIGHTNING], [E.FIRE, E.WIND], [E.FIRE, E.EARTH],
			[E.LIGHTNING, E.WIND], [E.FIRE, E.LIGHTNING], [E.FIRE, E.SHADOW]]:
		await _reset()
		await _seconds(0.1) # 반응 그림 최소 간격이 지나게
		for i in range(6):
			_dummy(Vector2(20 + i * 2, -6 + i * 2))
		await _frames(2)
		_cast(SpellPresets.recipe(pair, F.WAVE))
		_expect(_count_react_fx() == 1, "%s: 6명 동시 적중에도 반응 그림 1개 (%d)" % [SpellCompiler.compile(SpellPresets.recipe(pair, F.WAVE))["reaction"], _count_react_fx()])
	await _reset()
	arena.vfx.boom(Vector2.ZERO, E.FIRE, 30.0, E.ICE)
	_expect(arena.vfx.active_sprites == 1, "이중 원소 폭발도 자리 1개만 사용")
	await _reset()
	var z: int = arena.enemies.z_index + arena.enemies._shot_layer.z_index
	_expect(z > arena.runtime.z_index and z > arena.vfx.z_index, "적 탄이 내 마법·이펙트보다 위 (z %d)" % z)

func _shown_zones() -> int:
	var n := 0
	for o in rt._objs:
		if o.active and o.sprite.visible:
			n += 1
	return n

func _case_area_thin() -> void:
	print("\n[겹친 장판 솎기]")
	await _reset()
	var c := SpellCompiler.compile(SpellPresets.recipe([E.ICE], F.ZONE))
	var at: Vector2 = arena.player.position
	for i in range(20):
		rt.cast_spell(c, at + Vector2(i % 5, i / 5), Vector2.RIGHT, 0, false)
	rt.cast_spell(c, at + Vector2(float(c["radius"]) * 1.5, 0), Vector2.RIGHT, 0, false)
	await _frames(1)
	var total := rt.active_count
	_expect(total == 21 and _shown_zones() == 2, "장판 %d개 중 떨어진 자리 2개만 그림 (%d)" % [total, _shown_zones()])
	for o in rt._objs: # 그려지던 장판이 먼저 끝나면
		if o.active and o.sprite.visible:
			rt._release(o)
	await _seconds(0.35)
	_expect(_shown_zones() == 1, "남은 장판이 이어받아 그려짐 (%d)" % _shown_zones())

func _case_zone_cast() -> void:
	print("\n[장판이 화면 안에 깔리고, 마나를 뺏기지 않음]")
	await _reset()
	_dummy(Vector2(0, 220))
	await _frames(2)
	var zone := SpellPresets.recipe([E.LIGHTNING], F.ZONE)
	rt.cast_spell(SpellCompiler.compile(zone), arena.player.cast_origin(), Vector2.DOWN, 0, true)
	var d := -1.0
	for o in rt._objs:
		if o.active and o.kind == SpellRuntime.Kind.ZONE:
			d = o.pos.distance_to(arena.player.cast_origin())
	_expect(d > 0.0 and d <= SpellRuntime.ZONE_CAST_RANGE + 1.0, "적이 220 떨어져도 장판은 화면 안 (거리 %.0f)" % d)

	# 앞의 싼 주문들이 마나를 계속 써도 뒤 슬롯의 비싼 장판이 나온다
	await _reset()
	_dummy(Vector2(40, 0), 100000.0)
	var had_god: bool = arena.player.god
	arena.player.god = false
	var hog := SpellPresets.recipe([E.SHADOW], F.ARROW, ["split", "split", "pierce"])
	rt.set_loadout([hog, hog, zone])
	for i in range(2):
		rt.slots[i].spell["mana_cost"] = 30.0
		rt.slots[i].spell["cooldown"] = 0.2
	rt.slots[2].spell["mana_cost"] = 84.0
	arena.player.mana = 0.0
	var zones := 0
	var last := -1
	for i in range(int(6.0 * Engine.physics_ticks_per_second)):
		await get_tree().physics_frame
		arena.player.hp = ArenaPlayer.MAX_HP
		for o in rt._objs:
			if o.active and o.kind == SpellRuntime.Kind.ZONE and o.order > last:
				last = o.order
				zones += 1
	arena.player.god = had_god
	rt.set_loadout([])
	_expect(zones >= 1, "싼 주문이 마나를 계속 써도 비싼 장판이 6초 안에 나옴 (%d번)" % zones)

# 어떤 비용 조합이어도 여섯 형태 모두 언젠가는 나가고, 싼 주문은 비싼 주문을 기다리느라 멈추지 않는다
func _case_no_dead_slot() -> void:
	print("\n[마나가 모자라도 죽는 슬롯 없음]")
	var had_god: bool = arena.player.god
	var shots := [0, 0, 0, 0]
	var gap := [0.0, 0.0, 0.0, 0.0]
	var worst := [0.0, 0.0, 0.0, 0.0]
	var on_cast := func(i: int) -> void:
		shots[i] += 1
		gap[i] = 0.0
	rt.cast_fired.connect(on_cast)
	for forms: Array in [[F.ARROW, F.ORB, F.WAVE, F.ARROW], [F.ZONE, F.SUMMON, F.AURA, F.ARROW]]:
		await _reset()
		arena.player.god = false
		_dummy(Vector2(60, 0), 1000000.0)
		rt.set_loadout(forms.map(func(f: int) -> Dictionary: return SpellPresets.recipe([E.SHADOW], f)))
		for i in range(4):
			rt.slots[i].spell["mana_cost"] = 8.0 if i == 3 else 675.0
			rt.slots[i].spell["cooldown"] = 0.3
			shots[i] = 0
			gap[i] = 0.0
			worst[i] = 0.0
		arena.player.mana = 0.0
		for k in range(int(20.0 * Engine.physics_ticks_per_second)):
			await get_tree().physics_frame
			arena.player.hp = ArenaPlayer.MAX_HP
			for i in range(4):
				gap[i] += 1.0 / Engine.physics_ticks_per_second
				worst[i] = maxf(worst[i], gap[i])
		_expect(shots.min() >= 1, "비용 675 주문 셋도 20초 안에 모두 시전 %s" % [shots])
		_expect(worst[3] < 1.0, "그동안 비용 8 화살은 1초 넘게 멈추지 않음 (최장 %.2f초)" % worst[3])
	rt.cast_fired.disconnect(on_cast)
	arena.player.god = had_god
	rt.set_loadout([])

func _case_feedback() -> void:
	print("\n[타격 피드백: 팝업/이펙트/처치]")
	await _reset()
	for i in range(8):
		_dummy(Vector2(18 + (i % 4) * 6, -10 + (i / 4) * 20), 0.3) # 파동 사거리(40) 안
	await _frames(2)
	var kills_before := arena.total_kills
	_cast(SpellPresets.recipe([E.FIRE], F.WAVE, ["split"]))
	await _frames(3)
	_expect(arena.popups.active_count >= 4, "데미지 팝업 표시 (%d개)" % arena.popups.active_count)
	_expect(arena.vfx.active_sprites >= 8, "타격/처치 이펙트 표시 (%d개)" % arena.vfx.active_sprites)
	_expect(arena.total_kills > kills_before, "처치 집계 (%d)" % (arena.total_kills - kills_before))
	await _seconds(1.0)
	_expect(arena.popups.active_count == 0 and arena.vfx.active_sprites == 0, "1초 후 팝업/이펙트 전부 풀로 반환")
