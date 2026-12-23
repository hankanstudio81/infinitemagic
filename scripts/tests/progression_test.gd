# progression_test.gd
# 경험치 젬 → 레벨업 → 조합 작업대(재료 3~5장 중 1~3장 합성) → 재컴파일/텍스처 캐시, 그리고
# 히트스톱·두 동강 연출·과부하 게이지(경고/상한 경량 모드)를 검증한다.
# 헤드리스 실행 시 실패 개수를 종료 코드로 돌려준다.
extends Node

const E := SpellCompiler.Element
const F := SpellCompiler.Form

var arena: Arena
var _fails := 0
var _passes := 0

func _ready() -> void:
	arena = (load("res://scenes/arena/arena.tscn") as PackedScene).instantiate()
	arena.spawning = false
	add_child(arena)
	await get_tree().physics_frame
	arena.set_mode(DisplayMode.Mode.MOBILE, false)
	arena.set_loadout(0) # Fresh Run: 그림자 화살 1슬롯
	arena.player.god = true

	await _case_gems()
	await _case_gem_cap()
	_case_draw_rules()
	_case_card_merge_rules()
	_case_mastery()
	await _case_monsters()
	await _case_scrap_reroll()
	await _case_level_up_flow()
	await _case_tap_card_mobile()
	await _case_desktop_layout()
	await _case_hitstop_and_slice()
	await _case_overload()

	print("\nPROGRESSION RESULT: %d passed, %d failed" % [_passes, _fails])
	if DisplayServer.get_name() == "headless":
		get_tree().quit(_fails)

func _expect(cond: bool, label: String) -> void:
	if cond:
		_passes += 1
		print("  PASS  ", label)
	else:
		_fails += 1
		printerr("  FAIL  ", label)

func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().physics_frame

func _fresh() -> void:
	arena.restart()
	for s in arena.runtime.slots:
		s.enabled = false
	arena.player.position = arena.arena_rect.get_center()
	await _frames(2)

# ---------------------------------------------------------------- 젬
func _case_gems() -> void:
	print("\n[경험치 젬: 드롭 / 자석 / 흡수]")
	await _fresh()
	var p := arena.player.position
	arena.enemies.spawn(EnemyManager.Type.BRUTE, p + Vector2(200, 0), 0.01)
	var en := arena.enemies.last_spawned
	en.speed = 0.0
	arena.enemies.kill(en, Vector2.RIGHT, [E.FIRE])
	_expect(arena.gems.active_count == 1, "처치 시 젬 1개 드롭")
	await _frames(20)
	_expect(arena.gems.active_count == 1 and arena.xp == 0, "자석 범위(44px) 밖 젬은 그대로")
	arena.player.position = p + Vector2(170, 0) # 30px 거리
	await _frames(40)
	_expect(arena.gems.active_count == 0, "범위 안 젬이 끌려와 흡수됨")
	_expect(arena.level == 2 and arena.xp == 3, "큰 적 젬 = 경험치 8 → 레벨 2, 남은 xp 3 (레벨 %d, xp %d)" % [arena.level, arena.xp])
	arena.auto_pick = true # 이 케이스에서 오른 레벨은 자동 처리
	if arena.choosing:
		arena._on_forge_skipped()
	arena.auto_pick = false

func _case_gem_cap() -> void:
	print("\n[젬 상한: 넘치면 합쳐서 개수 고정, 경험치 보존]")
	await _fresh()
	var far := arena.player.position + Vector2(250, 250)
	for i in range(XpGems.MAX_GEMS + 30):
		arena.gems.drop(far + Vector2(i % 20, i / 20) * 4.0, 1)
	var total := 0
	for i in range(XpGems.MAX_GEMS):
		if arena.gems._alive[i] == 1:
			total += arena.gems._val[i]
	_expect(arena.gems.active_count == XpGems.MAX_GEMS, "젬 개수 상한 %d 유지" % XpGems.MAX_GEMS)
	_expect(arena.gems.merged_total == 30 and total == XpGems.MAX_GEMS + 30, "넘친 30개는 합쳐짐 (값 합계 %d)" % total)

# ---------------------------------------------------------------- 재료 트레이 / 합성 규칙 (순수 로직)
func _case_draw_rules() -> void:
	print("\n[재료 트레이: 3~5장, 중복 없음, 원소·형태 보장, 시드 재현]")
	_expect(CardDeck.tray_size_for_level(2) == 3 and CardDeck.tray_size_for_level(4) == 4
		and CardDeck.tray_size_for_level(6) == 5, "레벨 2=3장, 4=4장, 6=5장")
	var recipes := [SpellPresets.recipe([E.FIRE], F.ARROW)]
	var r1 := RandomNumberGenerator.new()
	r1.seed = 7
	var r2 := RandomNumberGenerator.new()
	r2.seed = 7
	var a := CardDeck.draw_tray(recipes, 5, r1)
	var b := CardDeck.draw_tray(recipes, 5, r2)
	var ids := {}
	var same := a.size() == b.size()
	var has_el := false
	var has_form := false
	for i in range(a.size()):
		ids[a[i]["id"]] = true
		same = same and a[i]["id"] == b[i]["id"]
		has_el = has_el or a[i]["type"] == "element"
		has_form = has_form or a[i]["type"] == "form"
	_expect(a.size() == 5 and ids.size() == 5, "5장 모두 서로 다른 카드")
	_expect(has_el and has_form, "원소·형태 카드 보장 (새 주문 제작 가능)")
	_expect(same, "같은 시드 → 같은 트레이")
	var w_ice := 0.0
	var w_earth := 0.0
	for c in CardDeck.material_pool(recipes):
		if c["id"] == "el:%d" % E.ICE:
			w_ice = c["weight"]
		if c["id"] == "el:%d" % E.EARTH:
			w_earth = c["weight"]
	_expect(w_ice > 1.5 and w_earth > w_ice * 0.4, "보유 불 원소와 반응하는 얼음 가중치↑ (%.1f)" % w_ice)

func _case_card_merge_rules() -> void:
	print("\n[합성: 새 주문 / 기존 강화 / 1~3장 / 무효 조합]")
	var fire_arrow := SpellPresets.recipe([E.FIRE], F.ARROW)
	var orb := CardDeck.form_card(F.ORB)
	var ice := CardDeck.element_card(E.ICE)
	var bolt := CardDeck.element_card(E.LIGHTNING)
	var split := CardDeck.mod_card("split")
	var echo := CardDeck.mod_card("echo")
	var power := CardDeck.mod_card("power")
	var on_hit := CardDeck.trigger_card("on_hit")
	var on_kill := CardDeck.trigger_card("on_kill")
	var r := CardDeck.compose({}, [ice])
	_expect(not r["valid"] and str(r["reason"]).contains("형태"), "새 주문: 원소만 → 형태 필요 안내")
	r = CardDeck.compose({}, [orb])
	_expect(not r["valid"] and str(r["reason"]).contains("원소"), "새 주문: 형태만 → 원소 필요 안내")
	r = CardDeck.compose({}, [orb, ice])
	_expect(r["valid"] and r["after"]["form"] == F.ORB and r["name"] == "서리 구체", "2장으로 새 주문: %s" % r["name"])
	r = CardDeck.compose({}, [orb, ice, bolt])
	_expect(r["valid"] and r["after"]["reaction"] == "SHATTER" and (r["tags"] as Array).has("SHATTER"),
		"3장 형태+원소2 → 반응 SHATTER (%s)" % r["name"])
	r = CardDeck.compose({}, [orb, CardDeck.form_card(F.WAVE), ice])
	_expect(not r["valid"], "형태 카드 2장은 무효")
	r = CardDeck.compose(fire_arrow, [split])
	_expect(r["valid"] and int(r["after"]["proj_count"]) == 3 and str(r["lines"][0]).contains("x1 > x3"),
		"1장으로 강화: 분열 x1 > x3 (%s)" % r["name"])
	r = CardDeck.compose(fire_arrow, [ice])
	_expect(r["valid"] and r["after"]["reaction"] == "STEAM", "단일 원소 + 원소 → 이중 원소 STEAM")
	r = CardDeck.compose(fire_arrow, [CardDeck.element_card(E.ICE), CardDeck.element_card(E.LIGHTNING), CardDeck.element_card(E.EARTH)])
	_expect(not r["valid"] and str(r["reason"]).contains("2장"), "원소 카드 3장 → 불가 (원소는 2장까지)")
	r = CardDeck.compose(SpellPresets.recipe([E.FIRE], F.AURA), [CardDeck.mod_card("haste")])
	_expect(not r["valid"] and str(r["reason"]).contains("화살·구체"), "오라 + 가속 → 불가 (투사체 전용)")
	r = CardDeck.compose({}, [CardDeck.form_card(F.ARROW), CardDeck.element_card(E.FIRE), CardDeck.mod_card("pierce")])
	_expect(r["valid"], "새 화살 + 관통 → 가능")
	r = CardDeck.compose(SpellPresets.recipe([E.FIRE], F.ARROW, ["pierce"]), [CardDeck.form_card(F.ZONE)])
	_expect(r["valid"] and (r["tags"] as Array).has("DEAD_MODS"), "관통 화살 → 장판 변경: 가능하지만 '효과 없는 변형자' 경고")
	r = CardDeck.compose(SpellPresets.recipe([E.FIRE, E.ICE], F.ARROW), [bolt])
	_expect(r["valid"] and r["after"]["elements"] == [E.FIRE, E.LIGHTNING] and r["after"]["reaction"] == "PLASMA",
		"이중 원소 + 원소 → 보조 원소 덮어쓰기 (PLASMA)")
	r = CardDeck.compose(fire_arrow, [CardDeck.element_card(E.FIRE)])
	_expect(r["valid"] and int(r["recipe"]["el_rank"]) == 1, "예전 '변화 없음'(같은 원소) → 이제 숙련 ★+1")
	r = CardDeck.compose(fire_arrow, [on_hit, power])
	var sub: Dictionary = r["after"]["triggered_spells"][0]
	_expect(r["valid"] and float(r["after"]["damage_per_hit"]) > 10.0 and float(sub["damage_per_hit"]) == 10.0,
		"트리거 + 강화: 강화는 부모가 받음, 하위는 그대로")
	r = CardDeck.compose(r["recipe"], [on_kill])
	_expect(r["valid"] and (r["tags"] as Array).has("NESTED"), "두 번째 트리거 → 하위 안 중첩 (NESTED)")
	r = CardDeck.compose(SpellPresets.recipe([E.FIRE], F.ARROW, ["split"]), [split, echo])
	_expect((r["tags"] as Array).has("OVERLOAD_RISK") and (r["tags"] as Array).has("MANA_HEAVY"),
		"분열+메아리 과적 → OVERLOAD_RISK / MANA_HEAVY 경고 (%s)" % r["name"])
	_expect(not CardDeck.compose(fire_arrow, [split, echo, power, ice])["valid"], "4장은 무효 (최대 3장)")

# ---------------------------------------------------------------- 레벨업 → 작업대 흐름
func _case_mastery() -> void:
	print("
[숙련도 ★ / 진화]")
	var fire_arrow := SpellPresets.recipe([E.FIRE], F.ARROW)
	var base_sp := SpellCompiler.compile(fire_arrow)
	_expect(not base_sp["cache_key"].contains("|R") and int(base_sp["star"]) == 0, "숙련 없는 레시피 → cache_key 그대로, ★0")
	var r := CardDeck.compose(fire_arrow, [CardDeck.element_card(E.FIRE)])
	_expect(r["valid"] and int(r["recipe"]["el_rank"]) == 1 and r["after"]["damage_per_hit"] > base_sp["damage_per_hit"]
		and float(r["after"]["status_power"]) > 1.0 and (r["tags"] as Array).has("STAR_UP"),
		"이미 가진 원소 카드 → 원소 숙련 ★1 (피해·상태이상 위력 증가)")
	r = CardDeck.compose(fire_arrow, [CardDeck.form_card(F.ARROW), CardDeck.form_card(F.ARROW)])
	_expect(not r["valid"], "형태 카드 2장은 여전히 불가")
	var rec := fire_arrow
	for i in 2:
		rec = CardDeck.compose(rec, [CardDeck.form_card(F.ARROW)])["recipe"]
	var sp2 := SpellCompiler.compile(rec)
	_expect(int(sp2["form_rank"]) == 2 and int(sp2["proj_count"]) == 2, "화살 형태 숙련 ★2 → 화살 2발")
	r = CardDeck.compose(rec, [CardDeck.element_card(E.FIRE)])
	_expect(r["valid"] and int(r["after"]["evolution"]) == 1 and r["name"].begins_with("각성한")
		and (r["tags"] as Array).has("EVOLVED") and r["after"]["cache_key"] != sp2["cache_key"],
		"★3 → 진화 1단계 ('%s')" % r["name"])
	var tex3 := PixelEffectGenerator.get_or_bake(r["after"], 32)
	rec = r["recipe"]
	r = CardDeck.compose(rec, [CardDeck.element_card(E.FIRE), CardDeck.form_card(F.ARROW)])
	var subs: Array = r["after"]["triggered_spells"]
	_expect(r["valid"] and int(r["after"]["evolution"]) == 2 and not subs.is_empty() and subs[-1]["trigger_id"] == "evolve"
		and int(subs[-1]["form"]) == F.ZONE and str(subs[-1]["trigger_event"]) == "kill",
		"★5 → 진화 2단계: 처치 시 화염 장판 발동")
	_expect(PixelEffectGenerator.get_or_bake(r["after"], 32) != tex3, "진화 단계마다 텍스처 새로 베이크")
	r = CardDeck.compose(r["recipe"], [CardDeck.element_card(E.FIRE)])
	_expect(not r["valid"] and str(r["reason"]).contains("★5"), "★5 초과 → 불가 (분해 안내)")
	var evolved: Dictionary = CardDeck.compose(rec, [CardDeck.element_card(E.FIRE)])["recipe"]
	r = CardDeck.compose(evolved, [CardDeck.form_card(F.ORB)])
	_expect(r["valid"] and int(r["recipe"]["form_rank"]) == 0 and (r["tags"] as Array).has("RANK_RESET"),
		"다른 형태로 바꾸면 형태 숙련 초기화 + 경고")
	var en_mgr := EnemyManager.new()
	var en := EnemyManager.Enemy.new()
	en.hp = 9999.0
	en.alive = true
	en_mgr.apply_hit(en, 1.0, [E.ICE], "NONE", Vector2.RIGHT, 1.5)
	en_mgr.apply_hit(en, 1.0, [E.ICE], "NONE", Vector2.RIGHT, 1.5)
	_expect(en.frozen_t > 0.0, "얼음 숙련 ★2(위력 1.5) → 2타 빙결")
	en_mgr.free()

func _case_monsters() -> void:
	print("
[몬스터 속성·특성·공격 타입·크기·등급 / 주문 특성]")
	var MD := MonsterData
	_expect(MD.element_mult(E.FIRE, [E.ICE]) == MD.WEAK_MULT and MD.element_mult(E.FIRE, [E.FIRE]) == MD.RESIST_MULT
		and MD.element_mult(E.FIRE, [E.FIRE, E.ICE]) == MD.WEAK_MULT and MD.element_mult(MD.NO_ELEMENT, [E.FIRE]) == 1.0,
		"속성 상성: 약점 150% / 같은 속성 50% / 무속성 100%")
	_expect(MD.describe(EnemyManager.Type.BRUTE, MD.Rank.CHAMPION).contains("갑각") and MD.describe(EnemyManager.Type.BRUTE, MD.Rank.CHAMPION).contains("재생"),
		"설명: %s" % MD.describe(EnemyManager.Type.BRUTE, MD.Rank.CHAMPION))
	var sp := SpellCompiler.compile(SpellPresets.recipe([E.FIRE], F.ARROW, ["split", "pierce"]))
	_expect((sp["traits"] as Array).has("PROJECTILE") and (sp["traits"] as Array).has("MULTI") and (sp["traits"] as Array).has("BURN")
		and (sp["traits"] as Array).has("PIERCE"), "주문 특성 도출: %s" % CardDeck.trait_text(sp))
	await _fresh()
	var em := arena.enemies
	var p := arena.player.position
	em.spawn(EnemyManager.Type.BRUTE, p + Vector2(200, 0))
	var golem: EnemyManager.Enemy = em.last_spawned
	var hp0 := golem.hp
	em.apply_hit(golem, 10.0, [], "NONE", Vector2.RIGHT, 1.0, true)
	_expect(is_equal_approx(hp0 - golem.hp, 7.0), "골렘 갑각: 투사체 피해 -30%% (10 → %s)" % str(snappedf(hp0 - golem.hp, 0.1)))
	golem.push = Vector2.ZERO
	em.apply_hit(golem, 1.0, [E.WIND], "NONE", Vector2.RIGHT)
	_expect(golem.push == Vector2.ZERO, "골렘 굳건함: 넉백 면역")
	em.spawn(EnemyManager.Type.FROST, p + Vector2(-200, 0))
	var frost: EnemyManager.Enemy = em.last_spawned
	hp0 = frost.hp
	em.apply_hit(frost, 10.0, [E.FIRE], "NONE", Vector2.RIGHT)
	_expect(is_equal_approx(hp0 - frost.hp, 15.0), "서리 정령(얼음) ← 화염: 약점 150%")
	em.spawn(EnemyManager.Type.GRUNT, p + Vector2(0, 200), 1.0, MD.Rank.BOSS)
	var boss: EnemyManager.Enemy = em.last_spawned
	_expect(em.boss == boss and boss.radius > 10.0 and boss.max_hp >= 30.0 * 40.0 and boss.sprite.scale.x > 2.0, "보스: 체력 x40, 크기 2.2배, HUD 체력바 대상")
	for i in 3:
		em.apply_hit(boss, 1.0, [E.ICE], "NONE", Vector2.RIGHT)
	_expect(boss.frozen_t == 0.0 and boss.slow_t > 0.0, "보스 저지 불가: 빙결 대신 둔화만")
	await _frames(1) # 격자는 물리 프레임에 갱신된다
	var q: Array = []
	em.query_circle(boss.pos + Vector2(boss.radius + 2.0, 0), 4.0, q)
	_expect(q.has(boss), "큰 적도 공간 질의에서 가장자리로 잡힘")
	# 원거리: 사거리 안에서 멈춰 쏘고, 탄이 플레이어에 닿으면 피해
	arena.set_god(false)
	em.spawn(EnemyManager.Type.ARCHER, p + Vector2(100, 0))
	var archer: EnemyManager.Enemy = em.last_spawned
	archer.atk_t = 0.0
	var hp_before := arena.player.hp
	await _frames(90)
	_expect(archer.pos.distance_to(arena.player.position) > 60.0, "궁수: 거리 유지 (%.0f)" % archer.pos.distance_to(arena.player.position))
	_expect(arena.player.hp < hp_before, "궁수 화살 적중 → 플레이어 피해 (%.0f → %.0f)" % [hp_before, arena.player.hp])
	arena.set_god(true)

func _case_scrap_reroll() -> void:
	print("
[분해 / 다시 뽑기]")
	await _fresh()
	arena._gain_xp(arena.xp_next)
	var fg := arena.forge
	await _frames(25) # 오입력 방지 잠금 해제
	_expect(fg.shards == 0 and fg._reroll_btn.disabled and fg._scrap_btn.disabled, "조각 0 → 다시 뽑기·분해 비활성")
	var n := fg.tray.size()
	fg.toggle_pick(0)
	fg.toggle_pick(1)
	fg.scrap_picks()
	_expect(fg.shards == 2 and fg.tray.size() == n - 2 and fg.picks.is_empty(), "카드 2장 분해 → 조각 2, 트레이에서 제거")
	fg.reroll()
	_expect(fg.shards == 0 and fg.tray.size() == n, "조각 2로 다시 뽑기 → 트레이 새로 %d장" % n)
	fg.skip()
	_expect(arena.shards == 1 and not arena.choosing, "건너뛰기 → 조각 +1, 런 동안 유지")

func _case_level_up_flow() -> void:
	print("\n[작업대: 일시정지 → 카드 올리기 → 실시간 미리보기 → 합성 확정 → 재개]")
	await _fresh()
	arena.enemies.spawn(EnemyManager.Type.GRUNT, arena.player.position + Vector2(120, 0))
	var en := arena.enemies.last_spawned
	arena._gain_xp(arena.xp_next)
	var fg := arena.forge
	_expect(get_tree().paused and arena.choosing and fg.visible, "경험치가 차면 일시정지 + 작업대")
	_expect(fg.tray.size() == 3 and fg._counter.text == "선택한 카드: 0 / 3", "트레이 3장, 카운터 0/3")
	var at := en.pos
	await _frames(15)
	_expect(en.pos == at, "작업대가 열린 동안 적 추적 멈춤")
	# 새 주문 제작: 트레이를 원하는 카드로 바꿔서 확인 (NEW 대상 → 형태 + 원소 + 변형자)
	fg.tray = [CardDeck.form_card(F.ORB), CardDeck.element_card(E.FIRE), CardDeck.element_card(E.LIGHTNING),
		CardDeck.mod_card("split"), CardDeck.mod_card("power")]
	fg._layout()
	fg.set_target(1)
	_expect(fg.is_new_target() and fg._forge_btn.disabled, "NEW 대상 + 카드 없음 → FORGE 비활성")
	fg.toggle_pick(0)
	_expect(fg._forge_btn.disabled and fg._stats.text.contains("원소"), "형태만 → 원소 필요 안내, 비활성")
	fg.toggle_pick(1)
	_expect(not fg._forge_btn.disabled and fg._name.text == "불타는 구체", "형태+원소 2장 → 활성, 이름 '%s'" % fg._name.text)
	var tex1 := fg._new_icon.texture
	fg.toggle_pick(2)
	_expect(fg._name.text.contains("플라즈마") and fg._tags.text.contains("플라즈마") and fg._new_icon.texture != tex1,
		"3장째 원소 → 이름/반응 태그/텍스처 즉시 갱신 (%s)" % fg._name.text)
	_expect(fg._counter.text == "선택한 카드: 3 / 3", "카운터 3/3")
	fg.toggle_pick(3)
	_expect(fg.picks.size() == 3 and fg._hint.text.contains("최대 3장"), "꽉 찬 상태에서 4번째 → 안내, 선택 유지")
	fg.toggle_pick(2)
	fg.toggle_pick(3)
	_expect(fg.picks == [0, 1, 3] and fg._name.text.contains("연사"), "고른 카드를 빼고 교체 (%s)" % fg._name.text)
	var key: String = fg.result["after"]["cache_key"]
	fg._arm_t = 0.0
	fg.confirm()
	await _frames(2)
	_expect(not get_tree().paused and not arena.choosing and not fg.visible, "합성 확정 → 전투 재개")
	_expect(arena.runtime.slots.size() == 2 and arena.runtime.slots[1].spell["cache_key"] == key, "새 슬롯 2에 합성 주문 장착")
	_expect(PixelEffectGenerator._texture_cache.has(key + "|SHOT"), "자동 시전용 텍스처가 cache_key로 준비됨")
	arena.runtime.slots[1].enabled = true
	arena.runtime.slots[1].cd = 0.0
	var casts: int = arena.runtime.counters["casts"]
	await _frames(10)
	_expect(arena.runtime.counters["casts"] > casts and en.pos != at, "확정 직후 새 주문 자동 시전 + 적 다시 움직임")
	arena.runtime.slots[1].enabled = false
	# 기존 슬롯 강화 (카드 1장만으로도 확정 가능)
	arena.debug_level_up()
	fg.tray = [CardDeck.mod_card("split"), CardDeck.element_card(E.ICE), CardDeck.form_card(F.WAVE)]
	fg._layout()
	fg.set_target(0)
	fg.toggle_pick(0)
	fg._arm_t = 0.0
	_expect(not fg._forge_btn.disabled, "카드 1장만 올려도 FORGE 활성")
	fg.confirm()
	_expect(int(arena.runtime.slots[0].spell["proj_count"]) == 3, "슬롯 1 강화: 분열 3발")
	# 건너뛰기 + 여러 레벨 연속
	arena._gain_xp(arena.xp_next + Arena.xp_for(arena.level + 1))
	_expect(arena.choosing and arena._pending_levels == 2, "2레벨 동시 상승 → 작업대 2번")
	fg._arm_t = 0.0
	fg.skip()
	_expect(arena.choosing and fg.visible and fg.picks.is_empty(), "SKIP → 다음 작업대 (선택 초기화)")
	fg._arm_t = 0.0
	fg.skip()
	_expect(not arena.choosing and not get_tree().paused, "두 번째 SKIP 후 재개")

func _case_tap_card_mobile() -> void:
	print("\n[모바일: 탭으로 대상 선택·카드 올리기·확정, 등장 직후 오입력 방지]")
	await _fresh()
	arena.debug_level_up()
	var fg := arena.forge
	fg.tray = [CardDeck.form_card(F.ZONE), CardDeck.element_card(E.ICE), CardDeck.mod_card("enlarge")]
	fg._layout()
	fg._refresh()
	await get_tree().process_frame
	await get_tree().process_frame
	var vp := arena.get_viewport().get_visible_rect().size
	var whole := Rect2(Vector2.ZERO, vp)
	var card0 := fg._views[0].panel.get_global_rect()
	_expect(card0.size.y >= 40.0 and card0.size.x >= 90.0, "카드 터치 크기 %dx%d" % [card0.size.x, card0.size.y])
	_expect(whole.encloses(fg._forge_btn.get_global_rect()) and fg._forge_btn.get_global_rect().size.y >= 40.0,
		"FORGE 버튼 화면 안, 높이 40 이상")
	_tap(card0.get_center())
	await get_tree().process_frame
	_expect(fg.picks.is_empty(), "등장 직후 탭은 무시")
	while fg._arm_t > 0.0:
		await get_tree().process_frame
	_tap(fg._chips[1].panel.get_global_rect().get_center()) # + NEW
	await get_tree().process_frame
	_tap(card0.get_center())
	await get_tree().process_frame
	_tap(fg._views[1].panel.get_global_rect().get_center())
	await get_tree().process_frame
	_expect(fg.is_new_target() and fg.picks == [0, 1] and not fg._forge_btn.disabled, "탭: NEW 선택 + 카드 2장")
	_tap(fg._forge_btn.get_global_rect().get_center())
	for i in range(3):
		await get_tree().process_frame
	_expect(not arena.choosing and arena.runtime.slots.size() == 2 and arena.runtime.slots[1].spell["form"] == F.ZONE,
		"탭으로 합성 확정 → 새 서리 장판")

func _tap(p: Vector2) -> void:
	var w := get_viewport().get_final_transform() * p
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = w
		ev.global_position = w
		get_viewport().push_input(ev)

func _case_desktop_layout() -> void:
	print("\n[일반(가로) 모드: 5장 한 줄, 숫자키·Enter]")
	arena.set_mode(DisplayMode.Mode.DESKTOP, false)
	for s in arena.runtime.slots:
		s.enabled = false
	arena.level = 5 # 다음 6레벨 → 5장
	arena.debug_level_up()
	var fg := arena.forge
	await get_tree().process_frame
	await get_tree().process_frame
	var vp := arena.get_viewport().get_visible_rect().size
	var all_in := true
	for i in range(fg.tray.size()):
		all_in = all_in and Rect2(Vector2.ZERO, vp).encloses(fg._views[i].panel.get_global_rect())
	all_in = all_in and Rect2(Vector2.ZERO, vp).encloses(fg._forge_btn.get_global_rect())
	_expect(fg.tray.size() == 5 and fg._grid.columns == 5, "트레이 5장 한 줄")
	_expect(all_in, "카드·버튼 모두 640x360 화면 안")
	fg._arm_t = 0.0
	fg.tray = [CardDeck.mod_card("power"), CardDeck.mod_card("split"), CardDeck.element_card(E.WIND),
		CardDeck.form_card(F.ORB), CardDeck.mod_card("pierce")]
	fg._refresh()
	for key in [KEY_1, KEY_ENTER]:
		var ev := InputEventKey.new()
		ev.physical_keycode = key
		ev.pressed = true
		get_viewport().push_input(ev)
		await get_tree().process_frame
	_expect(not arena.choosing, "숫자키 1 + Enter로 합성 확정")
	arena.set_mode(DisplayMode.Mode.MOBILE, false)

# ---------------------------------------------------------------- 타격감
func _case_hitstop_and_slice() -> void:
	print("\n[히트스톱 / 두 동강 / 처치 팝업]")
	await _fresh()
	HitStop.reset()
	_expect(HitStop.request(HitStop.CRIT) and HitStop.scale < 1.0, "치명타 히트스톱 시작")
	_expect(not HitStop.request(HitStop.CRIT), "최소 간격 안의 연속 요청은 무시")
	HitStop.tick(0.05)
	_expect(HitStop.scale == 1.0, "짧게 멈췄다가 복귀")
	HitStop.tick(0.3)
	HitStop.suppressed = true
	_expect(not HitStop.request(HitStop.CRIT), "과부하 중에는 히트스톱 생략")
	HitStop.suppressed = false
	var slices := arena.vfx.slices
	arena.enemies.spawn(EnemyManager.Type.BRUTE, arena.player.position + Vector2(30, 0), 0.01)
	var en := arena.enemies.last_spawned
	var hs := HitStop.count
	HitStop.tick(1.0)
	arena.runtime._hit(SpellCompiler.compile(SpellPresets.recipe([E.FIRE], F.ARROW)), en, 999.0, Vector2.RIGHT, 0, false, null)
	_expect(arena.vfx.slices == slices + 1, "처치 → 몸통 두 동강 연출")
	_expect(HitStop.count > hs, "큰 적 처치 → 히트스톱")
	var big := false
	for p in arena.popups._pool:
		if p.active and p.pop > 0.5:
			big = true
	_expect(big, "마무리 일격 팝업 강조")

func _case_overload() -> void:
	print("\n[과부하 게이지: 임계치 → 경고 → 상한(경량 모드) → 회복]")
	await _fresh()
	var rt := arena.runtime
	var maxed := [false]
	rt.overload_maxed.connect(func(): maxed[0] = true, CONNECT_ONE_SHOT)
	# 초당 600개 생성 상황을 흉내: 매 물리 프레임 10개
	var t := 0
	while not rt.meltdown and t < 600:
		rt._spawn_counter += 10
		await get_tree().physics_frame
		t += 1
	_expect(rt.spawned_last_second > SpellRuntime.OVERLOAD_THRESHOLD, "초당 생성 수 집계 %d > 임계치 150" % rt.spawned_last_second)
	_expect(rt.meltdown and maxed[0] and rt.overload_gauge >= 100.0, "게이지 상한 도달 → 신호 + 경량 모드 (%.1f초)" % (t / 60.0))
	_expect(arena.vfx.lite and arena.popups.lite and HitStop.suppressed, "경량 모드: 파편/작은 숫자/히트스톱 생략")
	if not SpellRuntime.SHOW_OVERLOAD:
		_expect(not SpellForgeUI._tags_bbcode(["OVERLOAD_RISK", "MANA_HEAVY"]).contains("과부하"), "합성 화면에 과부하 위험 표시 없음")
		_expect(arena._risk_text(["OVERLOAD_RISK"]) == "" and arena._risk_text(["OVERLOAD_RISK", "SELF_HP_COST"]) == "  !SELF_HP_COST",
			"주문 목록에 과부하 위험 표시 없음 (다른 경고는 유지)")
	var dropped := arena.popups.dropped_small
	arena.popups.spawn(arena.player.position, 5, Color.WHITE)
	_expect(arena.popups.dropped_small == dropped + 1, "상한 중 일반 숫자 팝업은 생략")
	for i in range(60 * 8):
		await get_tree().physics_frame
		if not rt.meltdown:
			break
	_expect(not rt.meltdown and not arena.vfx.lite, "생성이 줄면 게이지가 내려가 경량 모드 해제")
