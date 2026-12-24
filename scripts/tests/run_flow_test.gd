# run_flow_test.gd
# 탑 화면 → 전투 → 쓰러짐/클리어 → 결과 화면 흐름과 별가루·깨달음 지급, 저장 파일을 검증한다.
# 실제 진행 파일은 건드리지 않고 테스트용 파일만 쓴다. 헤드리스 실행 시 실패 개수를 종료 코드로 돌려준다.
extends Node

const PATH := "user://test_progress.cfg"

var arena: Arena
var _fails := 0
var _passes := 0

func _ready() -> void:
	_wipe()
	_case_dust()
	_case_insights()
	_case_file()
	_wipe()
	arena = (load("res://scenes/arena/arena.tscn") as PackedScene).instantiate()
	arena.flow = true
	arena.progress_path = PATH
	arena.spawning = false
	add_child(arena)
	arena.set_mode(DisplayMode.Mode.MOBILE, false)
	await _case_tower()
	await _case_death()
	await _case_boss_saved()
	await _case_clear()
	await _case_no_reward()
	_case_upgrade_shop()
	await _case_upgrade_effects()
	await _case_layout()
	_wipe()
	print("\nRUN FLOW RESULT: %d passed, %d failed" % [_passes, _fails])
	get_tree().paused = false
	if DisplayServer.get_name() == "headless":
		get_tree().quit(_fails)

func _expect(cond: bool, label: String) -> void:
	if cond:
		_passes += 1
		print("  PASS  ", label)
	else:
		_fails += 1
		printerr("  FAIL  ", label)

func _wipe() -> void:
	for suffix: String in ["", ".tmp", ".broken"]:
		if FileAccess.file_exists(PATH + suffix):
			DirAccess.remove_absolute(PATH + suffix)

func _saved() -> Progress:
	var p := Progress.new()
	p.load_file(PATH)
	return p

func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, false, true).timeout

# 오입력 방지 시간이 끝날 때까지
func _armed() -> void:
	while arena.screens.visible and arena.screens._arm_t > 0.0:
		await get_tree().process_frame

func _tap(b: Button) -> void:
	var at := get_viewport().get_final_transform() * b.get_global_rect().get_center()
	for down: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = at
		get_viewport().push_input(ev)
	await get_tree().process_frame

func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.pressed = true
	get_viewport().push_input(ev)
	await get_tree().process_frame

func _kill(rank: int) -> void:
	arena.enemies.spawn(EnemyManager.Type.BRUTE, arena.player.position + Vector2(200, 0), 1.0, rank)
	arena.enemies.kill(arena.enemies.last_spawned, Vector2.RIGHT, [SpellCompiler.Element.FIRE])

# ---------------------------------------------------------------- 계산
func _case_dust() -> void:
	print("\n[별가루 계산]")
	var r := Progress.Run.new()
	r.seconds = 444.0
	r.champions = 13
	r.bosses = 2
	_expect(Progress.dust_for(r) == 74 + 13 + 50, "7분 24초 + 챔피언 13 + 보스 2 = 137")
	r.cleared = true
	_expect(Progress.dust_for(r) == 237, "클리어하면 +100")
	r.difficulty = Progress.Difficulty.HARD
	_expect(Progress.dust_for(r) == 355, "어려움 x1.5 (소수 버림)")
	r.difficulty = Progress.Difficulty.EASY
	_expect(Progress.dust_for(r) == 189, "쉬움 x0.8 (소수 버림)")

func _case_insights() -> void:
	print("\n[깨달음]")
	var p := Progress.new()
	var r := Progress.Run.new()
	r.bosses = 3
	p.settle(r, {"reaction_STEAM": 4, "casts": 10})
	_expect(p.insight_points() == 4, "보스 3마리 + 증기 반응 = 4점")
	var dust := p.stardust
	p.settle(r, {"reaction_STEAM": 9})
	_expect(p.insight_points() == 4 and p.stardust == dust, "같은 판을 다시 정산해도 중복 지급 없음")
	var r2 := Progress.Run.new()
	r2.bosses = Progress.FINAL_BOSS
	r2.cleared = true
	r2.difficulty = Progress.Difficulty.HARD
	r2.evolved = 0b111111
	var all := {}
	for k in Progress.REACTIONS:
		all["reaction_" + k] = 1
	p.settle(r2, all, true)
	_expect(p.insight_points() == Progress.INSIGHT_MAX, "전부 달성 = 24점 (어려움 클리어가 아래 난이도 포함)")
	_expect(r2.new_insights.size() == 20, "이미 얻은 4점은 새 깨달음에 안 나옴")
	for k in Progress.REACTIONS:
		_expect(SpellRuntime.REACTION_KEYS.has(k) and CardDeck.REACTION_NAMES.has(k), "반응 키 일치: " + k)
	_expect(SpellRuntime.REACTION_KEYS.size() == Progress.REACTIONS.size(), "반응 종류 수 일치")

func _case_file() -> void:
	print("\n[저장 파일]")
	var p := _saved()
	_expect(p.stardust == 0 and p.runs == 0, "파일이 없으면 0에서 시작")
	p.stardust = 321
	p.insights = {"boss_1": true, "react_LAVA": true}
	p.best_time = 500.0
	p._cfg.set_value("future", "x", 7)
	p.save_file()
	var q := _saved()
	_expect(q.stardust == 321 and q.insights.has("react_LAVA") and q.insight_points() == 2 and q.best_time == 500.0, "저장 → 불러오기")
	q.save_file()
	_expect(int(_saved()._cfg.get_value("future", "x", 0)) == 7, "모르는 항목은 지우지 않음")
	DirAccess.rename_absolute(PATH, PATH + ".tmp")
	_expect(_saved().stardust == 321, "저장 도중 꺼진 경우: 임시 파일에서 복구")
	_wipe()
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	f.store_string("[wallet\nstardust = = ???")
	f.close()
	_expect(_saved().stardust == 0 and FileAccess.file_exists(PATH + ".broken"), "깨진 파일은 .broken으로 보관하고 0에서 시작")

# ---------------------------------------------------------------- 흐름
func _case_tower() -> void:
	print("\n[탑 화면]")
	var s := arena.screens
	_expect(s.visible and s.page == RunScreens.Page.TOWER and get_tree().paused, "처음에는 탑 화면, 전투 정지 (화면 모드를 바꿔도 유지)")
	await _key(KEY_ENTER)
	_expect(s.visible, "열린 직후 0.5초는 눌러도 시작 안 함")
	await _armed()
	await _key(KEY_F4)
	_expect(not arena.choosing, "탑 화면에서는 전투 단축키 차단")
	await _tap(s._play_btn)
	_expect(not s.visible and not get_tree().paused and not arena.run.assisted, "시작 버튼 → 전투")
	await _wait(0.3)
	_expect(arena.elapsed > 0.0, "시간이 흐름")

func _case_death() -> void:
	print("\n[쓰러짐 → 결과]")
	arena.elapsed = 126.0
	_kill(MonsterData.Rank.CHAMPION)
	arena.runtime._count("reaction_STEAM")
	arena.player.take_damage(9999.0)
	var got := arena.progress.stardust
	_expect(got == 22, "2분 6초 + 챔피언 1 = 22 (%d)" % got)
	_kill(MonsterData.Rank.CHAMPION)
	await _wait(1.2)
	var s := arena.screens
	_expect(s.visible and s.page == RunScreens.Page.RESULT and get_tree().paused, "잠시 뒤 결과 화면")
	_expect(arena.run.champions == 1 and arena.run.new_insights.size() == 1 and arena.run.new_insights[0] == "react_STEAM", "쓰러진 뒤 처치는 안 셈, 새 깨달음 1개")
	_expect(_saved().stardust == 22 and _saved().runs == 1, "파일에 저장됨")
	arena.set_mode(DisplayMode.Mode.DESKTOP, false)
	_expect(s.page == RunScreens.Page.RESULT and s._dust.text.contains("22") and arena.progress.stardust == 22, "결과를 보다 화면 모드를 바꿔도 유지")
	arena.set_mode(DisplayMode.Mode.MOBILE, false)
	await _armed()
	await _tap(s._play_btn)
	_expect(not s.visible and arena.elapsed < 1.0 and arena.kills == 0 and not arena.player.dead, "다시 하기 → 새 판")
	_expect(arena.runtime.counters.get("reaction_STEAM", 0) == 0, "반응 집계도 새로")

func _case_boss_saved() -> void:
	print("\n[보스 처치 시 저장]")
	_kill(MonsterData.Rank.BOSS)
	await get_tree().process_frame
	await get_tree().process_frame
	var p := _saved()
	_expect(p.stardust == 47 and p.insights.has("boss_1") and p.runs == 1, "판이 끝나기 전에도 보스 보상 저장 (%d)" % p.stardust)
	arena.elapsed = 60.0
	arena.restart()
	_expect(arena.progress.stardust == 57 and arena.progress.runs == 2, "도중에 재시작해도 시간 몫 지급, 보스는 중복 없음 (%d)" % arena.progress.stardust)

func _case_clear() -> void:
	print("\n[8번째 보스 → 클리어]")
	var before := arena.progress.stardust
	arena.elapsed = 1200.0
	for i in range(Progress.FINAL_BOSS):
		_kill(MonsterData.Rank.BOSS)
	arena.enemies.spawn(EnemyManager.Type.GRUNT, arena.player.position + Vector2(100, 0))
	await _wait(1.2)
	var s := arena.screens
	_expect(arena.run.cleared and s.page == RunScreens.Page.RESULT, "마지막 보스를 잡으면 클리어 결과 화면")
	_expect(arena.enemies.alive_count == 0, "남은 적 정리")
	_expect(arena.progress.stardust - before == 200 + 200 + 100, "20분 + 보스 8 + 클리어 = 500 (%d)" % (arena.progress.stardust - before))
	_expect(arena.progress.insights.has("clear_1") and arena.progress.insights.has("clear_0") and not arena.progress.insights.has("clear_2"), "보통 클리어 = 쉬움·보통 점수")
	_expect(_saved().clears == 1, "클리어 횟수 저장")
	await _armed()
	await _tap(s._tower_btn)
	_expect(s.page == RunScreens.Page.TOWER and get_tree().paused, "탑으로 → 탑 화면")

func _case_no_reward() -> void:
	print("\n[보상 없는 판]")
	var before := arena.progress.stardust
	var runs := arena.progress.runs
	arena.enter_lab()
	_expect(not arena.screens.visible and arena.lab, "탑에서 실험실로")
	arena.set_mode(DisplayMode.Mode.MOBILE, false)
	arena.runtime._count("reaction_LAVA")
	await _wait(0.5)
	arena.exit_lab()
	_expect(arena.screens.page == RunScreens.Page.TOWER, "실험실에서 나오면 탑 화면")
	_expect(arena.progress.stardust == before and arena.progress.runs == runs and not arena.progress.insights.has("react_LAVA"), "실험실에서는 보상 없음")
	arena.restart()
	arena.set_god(true)
	arena.set_god(false)
	arena.elapsed = 300.0
	arena.player.take_damage(9999.0)
	await _wait(1.2)
	_expect(arena.progress.stardust == before and arena.screens._note.visible, "무적을 쓴 판은 보상 없음 + 안내")
	arena.restart()
	_expect(not arena.run.assisted, "다음 판은 다시 정상")

func _case_upgrade_shop() -> void:
	print("\n[업그레이드 사고 내리기]")
	var steps := 0
	var total := 0
	for d in Upgrades.DEFS:
		for c: int in d["costs"]:
			steps += 1
			total += c
	_expect(Upgrades.DEFS.size() == 8 and steps == 27 and total == 5500, "8종 27단계, 합계 5,500 (%d, %d)" % [steps, total])
	_wipe()
	var p := _saved()
	p.stardust = 159
	_expect(p.buy_upgrade("hp") and p.stardust == 99 and p.upgrade_level("hp") == 1, "체력 1단계 = 60")
	_expect(not p.buy_upgrade("hp") and p.stardust == 99, "별가루가 모자라면 못 삼 (다음 100)")
	var q := _saved()
	_expect(q.stardust == 99 and q.upgrade_level("hp") == 1, "사자마자 저장")
	_expect(q.refund_upgrade("hp") and q.stardust == 159 and not q.refund_upgrade("hp"), "내리면 전부 돌려받고 0단계 아래로는 못 내림")
	q.stardust = 5500
	for d in Upgrades.DEFS:
		while q.buy_upgrade(d["id"]):
			pass
	_expect(q.stardust == 0 and not q.can_buy_any(), "5,500으로 전부 구매")
	for d in Upgrades.DEFS:
		while q.refund_upgrade(d["id"]):
			pass
	_expect(q.stardust == 5500, "전부 내리면 5,500 그대로")
	q._cfg.set_value("wallet", "upgrades", {"hp": 99, "gone": 3})
	q._cfg.save(PATH)
	_expect(_saved().upgrade_level("hp") == 5 and _saved().upgrades.size() == 1, "저장값이 범위를 벗어나면 고쳐서 읽음")

func _case_upgrade_effects() -> void:
	print("\n[업그레이드 화면과 전투 적용]")
	var s := arena.screens
	arena.progress.stardust = 10000
	arena.progress.upgrades.clear()
	arena.restart()
	arena.open_tower()
	await _armed()
	await _tap(s._upgrade_btn)
	_expect(s.page == RunScreens.Page.UPGRADES and s.upgrade_screen.visible, "탑 → 업그레이드 화면")
	arena.set_mode(DisplayMode.Mode.MOBILE, false)
	_expect(s.page == RunScreens.Page.UPGRADES, "화면 모드를 바꿔도 유지")
	await _armed()
	await _tap(s.upgrade_screen._cells[1].button)
	await _tap(s.upgrade_screen._up)
	_expect(arena.progress.upgrade_level("power") == 1 and arena.progress.stardust == 9920, "칸을 눌러 고르고 올리기")
	await _tap(s.upgrade_screen._down)
	_expect(arena.progress.upgrade_level("power") == 0 and arena.progress.stardust == 10000, "내리기")
	for d in Upgrades.DEFS:
		while arena.progress.buy_upgrade(d["id"]):
			pass
	await _tap(s._tower_btn)
	_expect(s.page == RunScreens.Page.TOWER, "뒤로 → 탑")
	await _armed()
	await _tap(s._play_btn)
	var pl := arena.player
	_expect(pl.max_hp == 150.0 and pl.hp == 150.0 and is_equal_approx(pl.speed, ArenaPlayer.SPEED * 1.09), "체력 150, 이동 +9%")
	_expect(is_equal_approx(arena.gems.magnet_radius, XpGems.BASE_MAGNET * 1.6) and arena.shards == 3, "자석 +60%, 조각 3개로 시작")
	arena.runtime.set_loadout([])
	arena.enemies.spawn(EnemyManager.Type.BRUTE, pl.position + Vector2(150, 0), 100.0)
	var en := arena.enemies.last_spawned
	var hp := en.hp
	var spell := SpellCompiler.compile(SpellPresets.recipe([SpellCompiler.Element.SHADOW], SpellCompiler.Form.ARROW, []))
	arena.runtime._hit(spell, en, 100.0, Vector2.RIGHT, 0, false, null)
	_expect(is_equal_approx(hp - en.hp, 115.0), "피해 +15%% (100 → %.1f)" % (hp - en.hp))
	arena.level = 50 # 레벨업으로 멈추지 않게
	arena.xp_next = 100000
	arena.xp = 0
	for i in range(100):
		arena._gain_xp(1)
	_expect(arena.xp == 112, "경험치 +12%% (100 → %d)" % arena.xp)
	pl.hp = 50.0
	_kill(MonsterData.Rank.CHAMPION)
	_expect(is_equal_approx(pl.hp, 50.0 + MonsterData.KILL_HEAL[1] * 1.6), "챔피언 처치 회복 +60%")
	pl._iframe = 0.0
	pl.take_damage(9999.0)
	_expect(not pl.dead and pl.hp == 45.0, "두 번째 숨: 체력 30%로 부활")
	pl._iframe = 0.0
	pl.take_damage(9999.0)
	_expect(pl.dead, "부활은 한 판에 한 번")
	arena.restart()
	_expect(pl.revives == 1, "다음 판에는 다시 1번")
	arena.enter_lab()
	_expect(pl.max_hp == 100.0 and arena.runtime.power_mult == 1.0, "실험실에서는 업그레이드 없음")
	arena.exit_lab()

# 가장 긴 결과(깨달음 20개)도 두 화면 모드에서 잘리지 않고 버튼이 40px 이상인지
func _case_layout() -> void:
	print("\n[배치]")
	var p := Progress.new()
	var r := Progress.Run.new()
	r.seconds = 1290.0
	r.kills = 6000
	r.champions = 120
	r.bosses = 8
	r.cleared = true
	r.evolved = 0b111111
	var all := {}
	for k in Progress.REACTIONS:
		all["reaction_" + k] = 1
	p.settle(r, all, true)
	for m: int in [DisplayMode.Mode.MOBILE, DisplayMode.Mode.DESKTOP]:
		get_tree().root.size = DisplayMode.SPEC[m]["base"]
		arena.set_mode(m, false)
		arena.screens.open_result(p, r)
		await get_tree().process_frame
		await get_tree().process_frame
		var s := arena.screens
		var view := Rect2(Vector2.ZERO, s.get_viewport_rect().size)
		_expect(view.encloses(s._title.get_global_rect()) and view.encloses(s._play_btn.get_global_rect()) and view.encloses(s._tower_btn.get_global_rect()),
			"%s: 제목과 버튼이 화면 안 (%s)" % [DisplayMode.mode_name(m), view.size])
		s.close()
		arena.open_tower()
		s.open_upgrades()
		await get_tree().process_frame
		await get_tree().process_frame
		var inside := view.encloses(s._play_btn.get_global_rect()) and view.encloses(s.upgrade_screen.get_global_rect())
		var overlap := s.upgrade_screen.get_global_rect().intersects(s._play_btn.get_global_rect())
		for c in s.upgrade_screen._cells:
			inside = inside and view.encloses(c.button.get_global_rect()) and c.button.size.y >= 40.0
			overlap = overlap or c.button.get_global_rect().intersects(arena._mode_button.get_global_rect())
		_expect(inside and not overlap, "%s: 업그레이드 칸·버튼이 화면 안, 겹침 없음" % DisplayMode.mode_name(m))
		_expect(s._play_btn.size.y >= 40.0 and s._tower_btn.size.y >= 40.0, "%s: 버튼 높이 40px 이상" % DisplayMode.mode_name(m))
