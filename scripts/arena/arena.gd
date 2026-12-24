# arena.gd
# 아레나 서바이버 전투 루프:
#   플레이어 이동 → 장착 주문 슬롯 자동 시전 → 적 스폰/추적 → 처치(두 동강·파편·팝업)
#   → 경험치 젬 드롭·자석 흡수 → 레벨업(전투 일시정지) → 카드 3~5장 중 1장 → 주문 재컴파일.
#   탑(시작) 화면 → 전투 → 쓰러지거나 8번째 보스를 잡으면 결과 화면 → 별가루·깨달음 저장 (flow, Progress, RunScreens).
# 모든 하위 시스템은 코드로 조립한다 (씬 파일은 루트 노드 하나).
#
# 게임 내 텍스트는 한글. 폰트는 UiFont가 고른다 (웹은 assets/fonts에 한글 폰트 파일이 있어야 보인다).
# 조작: WASD/방향키 이동 · 1/2/3 슬롯 켜기/끄기 · Tab 로드아웃 변경 · R 재시작
# 화면 모드: F2 또는 오른쪽 위 MODE 버튼으로 모바일(세로·터치) ↔ 일반(가로·키보드) 전환
# 테스트용: F1 디버그 HUD · G 무적 · P 일시정지 · F3 적 100마리 소환 · F4 즉시 레벨업
# (모바일은 하단 LOAD/R/DBG 버튼, DBG를 켜면 GOD/II/+100/LV+ 버튼 줄이 열린다)
class_name Arena
extends Node2D

# 아레나 크기는 화면 모드(DisplayMode)마다 다르다: 모바일 720x1280(세로), 일반 1280x720(가로)
var arena_rect := Rect2(0, 0, 720, 1280)
var mode := DisplayMode.Mode.MOBILE

@export var autopilot := false
@export var start_loadout := 0
@export var spawning := true # 테스트에서 자동 스폰을 끄기 위한 스위치
@export var leveling := true # 경험치/레벨업 (조합 시나리오 테스트에서는 끈다)
var auto_pick := false       # 카드를 자동으로 고른다 (autopilot 테스트에서 일시정지로 멈추지 않게)

# 탑·결과 화면과 진행 저장. 게임을 직접 실행했을 때만 켜지고, 테스트처럼 다른 씬 안에 넣거나 자동 조종이면 꺼진다.
var flow := false
var progress_path := Progress.SAVE_PATH # 테스트에서는 다른 파일로 바꾼다
var progress := Progress.new()
var run := Progress.Run.new()
var screens: RunScreens
var _run_over := false   # 이번 판 정산이 끝남 (이후 처치·시간은 세지 않는다)
var _result_t := 0.0     # 결과 화면이 열릴 때까지 남은 시간
const RESULT_DELAY := 0.9

var player: ArenaPlayer
var enemies: EnemyManager
var runtime: SpellRuntime
var vfx: VfxPool
var popups: DamagePopups
var camera: Camera2D
var ground: ArenaFloor
var _mode_button: Button
var _fs_button: Button
var zoom := 1.0
var gems: XpGems
var forge: SpellForgeUI
var hud_bars: HudBars

# ---- 성장
var level := 1
var xp := 0
var xp_next := 5
var forge_count := 0 # 합성 확정 횟수 (테스트/디버그)
var shards := 0      # 분해 조각 (런 동안 유지, 재시작 시 0)
var _next_boss_t := BOSS_EVERY
var _stage := 0      # 난이도 시간표 구간 (MonsterData.STAGE_T)
var _rage_t := 0.0   # 다음 광폭화 시각
var _rage_n := 0
var _bar_boss: EnemyManager.Enemy

# ---- 마법 실험실 (주인공 고정 + 왼쪽 무적 허수아비 + 하단 조합 패널)
const LAB_DUMMY_OFFSET := Vector2(-100, 0)
# 주 허수아비 주변 보조 몬스터 3마리 (위·아래·뒤) → 관통·분열·파동·연쇄 반응 확인용
const LAB_EXTRA_OFFSETS := [Vector2(-40, -45), Vector2(-40, 45), Vector2(-70, 0)]
const LAB_DUMMY_TYPES := [EnemyManager.Type.GRUNT, EnemyManager.Type.BRUTE, EnemyManager.Type.FROST,
	EnemyManager.Type.IMP, EnemyManager.Type.RUNNER]
var lab := false
var lab_ui: SpellLabUI
var lab_dummy: EnemyManager.Enemy
var _lab_dummy_i := 0
var _lab_saved := {}
var _lab_recipe: Dictionary = {}
var _lab_samples := PackedFloat32Array()  # 0.25초마다 누적 피해 기록 → 최근 5초 DPS
var _lab_sample_t := 0.0
var _lab_button: Button
var _cam_base := Vector2.ZERO
var _lab_on_start := false
var last_forged_name := ""
var choosing := false
var _pending_levels := 0
var _rng := RandomNumberGenerator.new()
var _combo := 0
var _combo_t := 0.0
var _real_t := 0.0
var _levelup_on_start := false
var _demo_target := -1
var _demo_picks := ""
var _demo_tray := ""   # 스크린샷용 트레이 (예: el:2,form:1,mod:split)
var _demo_rank := ""   # 스크린샷용 슬롯 1 숙련 (예: 1,1 = 원소★1 형태★1)
var _demo_shards := 0
var _demo_time := 0.0
const GEM_VALUE := {EnemyManager.Type.GRUNT: 1, EnemyManager.Type.RUNNER: 1, EnemyManager.Type.BRUTE: 8,
	EnemyManager.Type.ARCHER: 2, EnemyManager.Type.IMP: 2, EnemyManager.Type.FROST: 3}
const BOSS_EVERY := 150.0       # 보스 등장 주기 (초)
const CHAMPION_AFTER := 60.0    # 챔피언 등장 시작 시점
const BOSS_TYPES: Array[int] = [EnemyManager.Type.BRUTE, EnemyManager.Type.FROST, EnemyManager.Type.IMP]
const COMBO_WINDOW := 1.2

var elapsed := 0.0
var kills := 0
var total_kills := 0 # 재시작해도 누적 (테스트/통계용)
var loadout_index := 0
var _loadouts: Array = []
var _spawn_acc := 0.0
var _shake := 0.0
var _hud_label: Label
var _help_label: Label
var _center_label: Label
var _slot_icons: Array[TextureRect] = []
var _slot_box: HBoxContainer
var touch: TouchControls
var _hud_t := 0.0
var debug_hud := false
var _frame_ms_avg := 0.0
var _frame_ms_worst := 0.0

func _ready() -> void:
	randomize()
	# 일시정지 중에도 입력/HUD는 살아 있어야 하므로 루트는 ALWAYS, 게임 월드 노드는 PAUSABLE
	process_mode = Node.PROCESS_MODE_ALWAYS
	UiFont.apply() # 한글 표시용 폰트 (하위 노드가 만들어지기 전에)
	_loadouts = SpellPresets.loadouts()
	mode = DisplayMode.initial()
	DisplayMode.apply(get_tree(), mode)
	arena_rect = DisplayMode.SPEC[mode]["arena"]
	_rng.randomize()
	_build_world()
	_build_hud()
	_read_cmdline()
	auto_pick = auto_pick or (autopilot and not _levelup_on_start)
	if debug_hud:
		set_debug_hud(true) # 모바일 DBG 버튼 줄도 함께 열기
	set_loadout(start_loadout)
	player.autopilot = autopilot
	_apply_mode_ui()
	_reset_progress()
	flow = flow or (get_tree().current_scene == self and not autopilot)
	if flow:
		progress.load_file(progress_path)
	_begin_run()
	if _levelup_on_start:
		debug_level_up.call_deferred()
	if _lab_on_start:
		enter_lab.call_deferred()
	if _demo_time > 0.0:
		elapsed = _demo_time
		_next_boss_t = floorf(_demo_time / BOSS_EVERY) * BOSS_EVERY # 바로 보스가 나오도록
		run.bosses = maxi(0, int(_demo_time / BOSS_EVERY) - 1) # 20분부터 시작하면 첫 보스가 마지막 보스
		run.assisted = true
	if flow and not (_levelup_on_start or _lab_on_start or _demo_time > 0.0):
		open_tower()

# 실행 인자 (-- 뒤): --autopilot  --loadout=N  --god  --debug  --shot=경로.png --shot-at=초 (캡처 후 종료)
var _shot_path := ""
var _shot_at := 8.0

func _read_cmdline() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--autopilot":
			autopilot = true
		elif a.begins_with("--loadout="):
			start_loadout = int(a.get_slice("=", 1))
		elif a.begins_with("--shot="):
			_shot_path = a.get_slice("=", 1)
		elif a.begins_with("--shot-at="):
			_shot_at = float(a.get_slice("=", 1))
		elif a == "--god":
			player.god = true
		elif a == "--debug":
			debug_hud = true
		elif a == "--levelup":
			_levelup_on_start = true # 시작하자마자 카드 화면 (스크린샷/수동 확인용)
		elif a.begins_with("--target="):
			_demo_target = int(a.get_slice("=", 1)) # 작업대 스크린샷용: 대상 슬롯
		elif a.begins_with("--tray="):
			_demo_tray = a.get_slice("=", 1)
		elif a.begins_with("--rank="):
			_demo_rank = a.get_slice("=", 1)
		elif a == "--lab":
			_lab_on_start = true
		elif a.begins_with("--time="):
			_demo_time = float(a.get_slice("=", 1))  # 스크린샷/확인용: 경과 시간부터 시작 (몬스터 구성·보스)
		elif a.begins_with("--shards="):
			_demo_shards = int(a.get_slice("=", 1))
		elif a.begins_with("--picks="):
			_demo_picks = a.get_slice("=", 1)       # 작업대 스크린샷용: 미리 올릴 카드 (예: 0,1,2)
		elif a == "--autopick":
			auto_pick = true
		# --mode=mobile|desktop 은 DisplayMode.initial()에서 처리

func _build_world() -> void:
	ground = ArenaFloor.new()
	ground.rect = arena_rect
	ground.z_index = -10
	add_child(ground)

	enemies = EnemyManager.new()
	enemies.arena_rect = arena_rect
	add_child(enemies)

	runtime = SpellRuntime.new()
	runtime.arena_rect = arena_rect
	runtime.z_index = 1
	add_child(runtime)

	player = ArenaPlayer.new()
	player.arena_rect = arena_rect
	player.position = arena_rect.get_center()
	player.z_index = 2
	add_child(player)

	vfx = VfxPool.new()
	vfx.z_index = 3
	add_child(vfx)

	gems = XpGems.new()
	gems.z_index = 0
	add_child(gems)

	popups = DamagePopups.new()
	popups.z_index = 4
	add_child(popups)

	camera = Camera2D.new()
	_set_camera_limits()
	player.add_child(camera)
	camera.make_current()
	set_zoom(DisplayMode.load_zoom(mode), false)

	player.enemies = enemies
	enemies.player = player
	enemies.vfx = vfx
	enemies.popups = popups
	runtime.player = player
	runtime.enemies = enemies
	runtime.vfx = vfx
	runtime.popups = popups
	vfx.set_shake_callback(add_shake)
	gems.player = player
	gems.collected.connect(_gain_xp)
	runtime.overload_maxed.connect(_on_overload_maxed)
	enemies.enemy_killed.connect(_on_enemy_killed)
	player.died.connect(_on_player_died)
	for n in [ground, enemies, runtime, player, vfx, popups, gems]:
		n.process_mode = Node.PROCESS_MODE_PAUSABLE

func _set_camera_limits() -> void:
	camera.limit_left = int(arena_rect.position.x)
	camera.limit_top = int(arena_rect.position.y)
	camera.limit_right = int(arena_rect.end.x)
	camera.limit_bottom = int(arena_rect.end.y)

# ---------------------------------------------------------------- 화면 모드
func toggle_mode() -> void:
	set_mode(DisplayMode.Mode.DESKTOP if mode == DisplayMode.Mode.MOBILE else DisplayMode.Mode.MOBILE)

# save=false는 테스트/실행 인자용 (선택을 저장하지 않음)
func set_mode(m: int, save := true) -> void:
	mode = m
	if save:
		DisplayMode.save(m)
	DisplayMode.apply(get_tree(), m)
	arena_rect = DisplayMode.SPEC[m]["arena"]
	ground.rect = arena_rect
	ground.queue_redraw()
	enemies.set_arena(arena_rect)
	runtime.arena_rect = arena_rect
	player.arena_rect = arena_rect
	_set_camera_limits()
	set_zoom(DisplayMode.load_zoom(m), false)
	_apply_mode_ui()
	var page := screens.page
	restart()
	if page == RunScreens.Page.TOWER:
		open_tower()
	elif page == RunScreens.Page.RESULT: # 결과를 보던 중이면 같은 결과를 새 화면 크기로
		_open_result(_shown_run)

# ---------------------------------------------------------------- 카메라 줌
# PC: 마우스 휠 / + - 키 / 0 기본값, 모바일: 두 손가락 핀치. 모드별로 저장된다.
# PC(canvas_items)에서는 '화면 픽셀 / 월드 픽셀'이 정수가 되도록 맞춘다 → 1080p/1440p 어디서든 픽셀이 고르다.
func set_zoom(z: float, save := true) -> void:
	var s := _screen_scale()
	if s > 0.0:
		var n := clampi(roundi(z * s), ceili(DisplayMode.ZOOM_MIN * s - 0.01), floori(DisplayMode.ZOOM_MAX * s + 0.01))
		zoom = float(n) / s
	else:
		zoom = clampf(snappedf(z, DisplayMode.ZOOM_STEP), DisplayMode.ZOOM_MIN, DisplayMode.ZOOM_MAX)
	camera.zoom = Vector2(zoom, zoom)
	if save:
		DisplayMode.save_zoom(mode, zoom)

func zoom_by(dir: int) -> void:
	var s := _screen_scale()
	if s > 0.0:
		set_zoom((roundf(zoom * s) + dir) / s) # 화면 픽셀 1칸씩
	else:
		set_zoom(zoom + DisplayMode.ZOOM_STEP * dir)

# PC 모드의 창/기준 해상도 배율 (1080p = 3). 모바일·헤드리스는 0 (0.5 단위 줌 사용)
func _screen_scale() -> float:
	if is_mobile() or DisplayServer.get_name() == "headless":
		return 0.0
	var s := get_viewport().get_final_transform().get_scale().y
	return s if s > 0.01 else 0.0

func _on_window_resized() -> void:
	if camera and not is_mobile():
		set_zoom(DisplayMode.load_zoom(mode), false) # 해상도가 바뀌면 정수 픽셀 배율 다시 맞춤

func toggle_fullscreen() -> void:
	if OS.has_feature("mobile"):
		return
	var fs := DisplayServer.window_get_mode() in [DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]
	DisplayMode.save_fullscreen(not fs)
	if fs:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayMode.apply(get_tree(), mode) # 창 크기 1920x1080(화면에 맞춰 축소)로 복귀
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)

func is_mobile() -> bool:
	return mode == DisplayMode.Mode.MOBILE

# 모바일: 터치 버튼/조이스틱 표시, 터치 도움말 / 일반: 터치 UI 숨김, 키보드 도움말
func _apply_mode_ui() -> void:
	if touch:
		touch.set_enabled(is_mobile())
	if _help_label:
		_help_label.text = HELP_TOUCH if is_mobile() else HELP_KEYS
		_layout_help()
	if _mode_button:
		_mode_button.text = "PC" if is_mobile() else "MOB"
	if _fs_button:
		_fs_button.visible = not is_mobile() and not OS.has_feature("mobile")
	if _lab_button:
		var right := -52.0 if not (_fs_button and _fs_button.visible) else -96.0
		_lab_button.offset_right = right
		_lab_button.offset_left = right - 44.0
		_lab_button.text = "전투" if lab else "실험실"
	if lab:
		# 실험실: 조이스틱·하단 버튼·슬롯 아이콘·도움말을 숨기고 조합 패널만
		if touch:
			touch.set_enabled(false)
		if _slot_box:
			_slot_box.visible = false
		if _help_label:
			_help_label.visible = false
		lab_ui.open(is_mobile())
	else:
		if _slot_box:
			_slot_box.visible = true
		if _help_label:
			_help_label.visible = true

func set_loadout(i: int) -> void:
	loadout_index = posmod(i, _loadouts.size())
	if loadout_index != 0: # 완성된 시연용 주문을 든 판
		run.assisted = true
	runtime.clear_all()
	runtime.set_loadout(_loadouts[loadout_index]["slots"])
	_refresh_slot_icons()

func restart() -> void:
	_settle(true) # 도중에 그만둔 판도 그때까지 번 몫은 남는다
	screens.close()
	enemies.reset()
	runtime.clear_all()
	vfx.clear_all()
	popups.clear_all()
	player.hp = ArenaPlayer.MAX_HP
	player.dead = false
	get_tree().paused = false
	player.position = arena_rect.get_center()
	player.queue_redraw()
	elapsed = 0.0
	kills = 0
	_spawn_acc = 0.0
	_center_label.visible = false
	_reset_progress()
	_begin_run()
	set_loadout(loadout_index)
	if lab: # 실험실 중 화면 모드 전환 등으로 재시작되면 실험실 상태로 복구
		spawning = false
		leveling = false
		player.locked = true
		_spawn_lab_dummy()
		if not _lab_recipe.is_empty():
			_on_lab_recipe(_lab_recipe)

# ---------------------------------------------------------------- 판의 시작과 끝
func _begin_run() -> void:
	run = Progress.Run.new()
	run.assisted = player.god or loadout_index != 0
	runtime.reset_counters()
	_run_over = lab # 실험실은 판이 아니다
	_result_t = 0.0

# 아직 안 준 별가루·깨달음을 지급하고 저장한다 (보스 처치, 판 종료, 앱이 뒤로 갈 때)
func _settle(finished := false) -> void:
	if not flow or lab or _run_over or (elapsed <= 0.0 and run.kills == 0):
		return
	run.seconds = elapsed
	run.kills = kills
	progress.settle(run, runtime.counters, finished)

func _end_run(cleared: bool) -> void:
	if _run_over:
		return
	run.cleared = cleared
	_settle(true)
	_run_over = true
	_result_t = RESULT_DELAY
	if cleared:
		enemies.reset.call_deferred() # 처치 처리 중이므로 이번 프레임이 끝난 뒤 남은 적을 치운다

var _shown_run: Progress.Run # 결과 화면에 띄운 판

func _open_result(r: Progress.Run) -> void:
	_shown_run = r
	_pause_for_screen()
	screens.open_result(progress, r)

func open_tower() -> void:
	_pause_for_screen()
	screens.open_tower(progress)

func _pause_for_screen() -> void:
	get_tree().paused = true
	_center_label.visible = false
	touch._release()

# 앱을 뒤로 보내거나 창을 닫아도 그때까지 번 몫은 남긴다
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST \
			or what == NOTIFICATION_WM_GO_BACK_REQUEST or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if screens:
			_settle()

func add_shake(amount: float) -> void:
	_shake = minf(6.0, _shake + amount)

func _on_enemy_killed(pos: Vector2, type: int, rank: int = 0) -> void:
	kills += 1
	total_kills += 1
	add_shake(0.6)
	_combo += 1
	_combo_t = COMBO_WINDOW
	if rank > 0 and not _run_over:
		_count_rank_kill(rank)
	if MonsterData.is_large(type) or rank > 0:
		HitStop.request(HitStop.BIG_KILL) # 큰 적을 썰었을 때만 확실하게 멈춘다
	if rank == MonsterData.Rank.BOSS:
		add_shake(6.0)
		popups.spawn_text(pos + Vector2(0, -30), "보스 처치!", Color(1.0, 0.85, 0.3))
	player.heal(MonsterData.KILL_HEAL[rank])
	if leveling:
		gems.drop(pos, int(GEM_VALUE.get(type, MonsterData.TYPES[type].get("xp", 1))) * int(MonsterData.RANK_DATA[rank]["xp"]))

func _count_rank_kill(rank: int) -> void:
	if rank == MonsterData.Rank.CHAMPION:
		run.champions += 1
	elif rank == MonsterData.Rank.BOSS:
		run.bosses += 1
		if flow and run.bosses >= Progress.FINAL_BOSS:
			_end_run(true)
		else:
			_settle.call_deferred() # 앱이 꺼져도 마지막 보스까지의 보상은 남게

func _on_overload_maxed() -> void:
	if not SpellRuntime.SHOW_OVERLOAD:
		return
	add_shake(4.0)
	popups.spawn_text(player.position + Vector2(0, -26), "과부하 최대!", Color(1.0, 0.35, 0.35))

# ---------------------------------------------------------------- 경험치 / 레벨업
static func xp_for(lv: int) -> int:
	return 5 + (lv - 1) * 3 + int(pow(lv - 1, 1.8))

func _reset_progress() -> void:
	level = 1
	xp = 0
	shards = 0
	_next_boss_t = BOSS_EVERY
	xp_next = xp_for(1)
	_pending_levels = 0
	_combo = 0
	choosing = false
	if gems:
		gems.clear_all()
	if forge:
		forge.close()
	HitStop.reset()

func _gain_xp(v: int) -> void:
	if not leveling or _run_over:
		return
	xp += v
	while xp >= xp_next:
		xp -= xp_next
		level += 1
		xp_next = xp_for(level)
		_pending_levels += 1
	if _pending_levels > 0 and not choosing:
		_open_level_up()

# 테스트용 즉시 레벨업 (F4 / 모바일 DBG의 LV+)
func debug_level_up() -> void:
	if choosing or _run_over:
		return
	run.assisted = true
	level += 1
	xp_next = xp_for(level)
	_pending_levels += 1
	_open_level_up()

func _open_level_up() -> void:
	while _pending_levels > 0:
		var shown_level := level - _pending_levels + 1
		var recipes := runtime.recipes()
		var tray := CardDeck.draw_tray(recipes, CardDeck.tray_size_for_level(shown_level), _rng)
		if auto_pick:
			var res := CardDeck.auto_forge(recipes, tray, _rng)
			if not res.is_empty():
				apply_forge(int(res["target"]), res["recipe"])
			_pending_levels -= 1
			continue
		# 전투(이동·자동 시전·적 추적·이펙트) 일시정지 후 조합 작업대
		choosing = true
		get_tree().paused = true
		touch._release()
		var tray_n := CardDeck.tray_size_for_level(shown_level)
		if _demo_rank != "" and not runtime.slots.is_empty():
			var r0: Dictionary = CardDeck._copy(recipes[0])
			r0["el_rank"] = int(_demo_rank.get_slice(",", 0))
			r0["form_rank"] = int(_demo_rank.get_slice(",", 1))
			runtime.set_slot_recipe(0, r0)
			_refresh_slot_icons()
			recipes = runtime.recipes()
			_demo_rank = ""
		if _demo_tray != "":
			tray = []
			for id in _demo_tray.split(",", false):
				var kv := id.split(":")
				match kv[0]:
					"el": tray.append(CardDeck.element_card(int(kv[1])))
					"form": tray.append(CardDeck.form_card(int(kv[1])))
					"mod": tray.append(CardDeck.mod_card(kv[1]))
					"trig": tray.append(CardDeck.trigger_card(kv[1]))
			_demo_tray = ""
		if _demo_shards > 0:
			shards = _demo_shards
			_demo_shards = 0
		forge.open(shown_level, recipes, tray, is_mobile(), shards,
			func() -> Array: return CardDeck.draw_tray(runtime.recipes(), tray_n, _rng))
		if _demo_target >= 0:
			forge.set_target(_demo_target)
		for p in _demo_picks.split(",", false):
			forge.toggle_pick(int(p))
		_demo_target = -1
		_demo_picks = ""
		return
	_finish_level_up()

func _on_forged(target: int, recipe: Dictionary) -> void:
	if not choosing:
		return
	apply_forge(target, recipe)
	_close_forge()

func _on_forge_skipped() -> void:
	if choosing:
		_close_forge()

func _close_forge() -> void:
	shards = forge.shards
	_pending_levels -= 1
	choosing = false
	forge.close()
	if _pending_levels > 0:
		_open_level_up() # 한 번에 여러 레벨이 올랐으면 다음 작업대
		return
	get_tree().paused = false
	_finish_level_up()

func _finish_level_up() -> void:
	vfx.kill_burst(player.position, PixelEffectGenerator.palette_for([SpellCompiler.Element.LIGHTNING], 0), Vector2.UP, 1.4)

# 합성 확정: 새 슬롯 추가 또는 기존 슬롯 교체 → SpellCompiler 재계산 + 텍스처 베이크(cache_key 1회).
# 다음 물리 프레임부터 자동 시전에 바로 쓰인다.
func apply_forge(target: int, recipe: Dictionary) -> void:
	if target >= runtime.slots.size():
		if runtime.slots.size() >= CardDeck.MAX_SLOTS:
			return
		runtime.add_slot(recipe)
	else:
		runtime.set_slot_recipe(target, recipe)
	forge_count += 1
	var sp := runtime.slots[mini(target, runtime.slots.size() - 1)].spell
	if int(sp["star"]) >= SpellCompiler.MAX_STAR:
		run.evolved |= 1 << int(sp["elements"][0])
	last_forged_name = CardDeck.auto_name(sp)
	_refresh_slot_icons()
	popups.spawn_text(player.position + Vector2(0, -22), last_forged_name, Color(1.0, 0.85, 0.3))

func _on_player_died() -> void:
	if flow:
		_end_run(false)
	elif autopilot:
		restart() # 자동 테스트 중에는 바로 재시작

func set_god(on: bool) -> void:
	player.god = on
	if on and not lab:
		run.assisted = true

func toggle_pause() -> void:
	if choosing or screens.page != RunScreens.Page.NONE:
		return # 카드 고르는 중이나 탑·결과 화면에서는 일시정지 토글 금지
	get_tree().paused = not get_tree().paused
	_center_label.text = "일시정지"
	_center_label.visible = get_tree().paused

func set_debug_hud(on: bool) -> void:
	debug_hud = on
	if touch and touch.debug_on != on:
		touch.set_debug(on)
	_layout_help()

func _process(delta: float) -> void:
	var frame_ms := (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
	_frame_ms_avg = lerpf(_frame_ms_avg, frame_ms, 0.05)
	_frame_ms_worst = maxf(_frame_ms_worst * 0.995, frame_ms) # 천천히 내려가는 최악값
	_real_t += delta
	_hud_t -= delta
	if _hud_t <= 0.0:
		_hud_t = 0.1
		_update_hud()
	_update_bars()
	_check_screenshot()
	if get_tree().paused:
		return
	HitStop.tick(delta)
	_combo_t -= delta
	if _combo_t <= 0.0:
		_combo = 0
	if _run_over:
		if _result_t > 0.0:
			_result_t -= delta
			if _result_t <= 0.0:
				_open_result(run)
	elif not player.dead:
		elapsed += delta
		if spawning:
			_spawn_enemies(delta)
	# 화면 흔들림 (처치/대형 처치)
	_shake = maxf(0.0, _shake - 20.0 * delta)
	if lab:
		# 하단 패널에 가리지 않도록 화면 위쪽 가운데에 주인공·허수아비가 오게 카메라를 내린다
		_cam_base = Vector2(0.0, lab_ui.panel_height() * 0.5 / zoom)
		_tick_lab(delta)
	camera.offset = (_cam_base + Vector2(randf_range(-_shake, _shake), randf_range(-_shake, _shake))).round()


# 실제 경과 시간 기준 (레벨업 일시정지 중 화면도 찍을 수 있게)
func _check_screenshot() -> void:
	if _shot_path != "" and _real_t >= _shot_at:
		get_viewport().get_texture().get_image().save_png(_shot_path)
		print("screenshot saved: ", ProjectSettings.globalize_path(_shot_path))
		_shot_path = ""
		get_tree().quit()

func _update_bars() -> void:
	hud_bars.level = level
	hud_bars.xp_ratio = float(xp) / float(xp_next)
	hud_bars.overload = runtime.overload_gauge
	hud_bars.fx_rate = runtime.spawned_last_second
	hud_bars.threshold = SpellRuntime.OVERLOAD_THRESHOLD
	hud_bars.meltdown = runtime.meltdown
	hud_bars.bump_combo(_combo)
	var b := enemies.boss
	hud_bars.boss_ratio = b.hp / b.max_hp if b else -1.0
	if b != _bar_boss: # 이름 문자열은 보스가 바뀔 때만 만든다
		_bar_boss = b
		hud_bars.boss_name = ("보스 " + str(MonsterData.TYPES[b.type]["name"])) if b else ""

# 난이도 시간표(MonsterData.STAGE_*)와 물결에 따라 적을 내보낸다
func _spawn_enemies(delta: float) -> void:
	_stage = MonsterData.stage_index(elapsed, _stage)
	var hp_mult := MonsterData.stage_value(MonsterData.STAGE_HP, _stage, elapsed)
	var cap := MonsterData.stage_value(MonsterData.STAGE_CAP, _stage, elapsed)
	enemies.dmg_mult = MonsterData.stage_value(MonsterData.STAGE_DMG, _stage, elapsed)
	var c := fmod(elapsed, BOSS_EVERY)
	var wave := MonsterData.WAVE_BUILD
	if c >= MonsterData.WAVE_REST_AT:
		wave = MonsterData.WAVE_REST
	elif c >= MonsterData.WAVE_SURGE_AT:
		wave = MonsterData.WAVE_SURGE
		cap *= MonsterData.WAVE_SURGE_CAP
	if enemies.boss:
		wave = minf(wave, MonsterData.WAVE_BOSS)
	_spawn_acc += MonsterData.stage_value(MonsterData.STAGE_RATE, _stage, elapsed) * wave * delta
	while _spawn_acc >= 1.0:
		_spawn_acc -= 1.0
		if enemies.alive_count >= cap:
			_spawn_acc = 0.0
			break
		var t := _roll_new_type()
		if t < 0:
			t = _roll_type()
		# 원거리·마법 적이 이미 많으면 근접 적으로 바꿔 탄이 화면을 덮지 않게 한다
		if MonsterData.is_ranged(t) and enemies.ranged_count >= MonsterData.RANGED_BASE + elapsed / MonsterData.RANGED_EVERY:
			t = EnemyManager.Type.RUNNER if randf() < 0.5 else EnemyManager.Type.GRUNT
		var rank := MonsterData.Rank.NORMAL
		if elapsed > CHAMPION_AFTER and randf() < MonsterData.champion_chance(elapsed):
			rank = MonsterData.Rank.CHAMPION
		enemies.spawn(t, _spawn_point(), hp_mult, rank)
	_tick_boss(hp_mult)

# 보스: BOSS_EVERY초마다 1마리. 앞 보스가 살아 있으면 잡은 뒤에 나온다. 오래 못 잡으면 광폭화
func _tick_boss(hp_mult: float) -> void:
	var b := enemies.boss
	if b:
		if elapsed >= _rage_t and _rage_n < MonsterData.RAGE_MAX:
			if _rage_n == 0:
				popups.spawn_text(player.position + Vector2(0, -34), "보스 광폭화!", Color(1.0, 0.4, 0.5))
			_rage_n += 1
			_rage_t = elapsed + MonsterData.RAGE_EVERY
			enemies.rage(b)
		return
	if elapsed < _next_boss_t:
		return
	_next_boss_t += BOSS_EVERY
	var bt: int = BOSS_TYPES[int(elapsed / BOSS_EVERY) % BOSS_TYPES.size()]
	var type_hp: float = float(MonsterData.TYPES[bt]["hp"]) * float(MonsterData.RANK_DATA[MonsterData.Rank.BOSS]["hp"])
	if enemies.spawn(bt, _spawn_point(), MonsterData.BOSS_HP * hp_mult / type_hp, MonsterData.Rank.BOSS):
		_rage_n = 0
		_rage_t = elapsed + MonsterData.RAGE_AFTER
		popups.spawn_text(player.position + Vector2(0, -34), ("마지막 보스: " if run.bosses == Progress.FINAL_BOSS - 1 else "보스 등장: ") + str(MonsterData.TYPES[bt]["name"]), Color(1.0, 0.4, 0.5))

# 시간에 따라 등장 몬스터가 늘어난다: 좀비 → 들개(20초) → 궁수(1분) → 임프(1분 40초) → 골렘(2분 30초) → 서리 정령(3분)
func _roll_type() -> int:
	var roll := randf()
	if elapsed > 180.0 and roll < 0.06:
		return EnemyManager.Type.FROST
	if elapsed > 150.0 and roll < 0.11:
		return EnemyManager.Type.BRUTE
	if elapsed > 100.0 and roll < 0.20:
		return EnemyManager.Type.IMP
	if elapsed > 60.0 and roll < 0.30:
		return EnemyManager.Type.ARCHER
	if elapsed > 20.0 and roll < 0.55:
		return EnemyManager.Type.RUNNER
	return EnemyManager.Type.GRUNT

# 새 몬스터 (TYPES의 "spawn": [등장 시각(초), 확률]): 기존 6종 굴림 전에 먼저 굴린다.
# 등장한 종만 확률을 더해 구간을 나누므로, 새 종을 늘려도 기존 6종 비율 구조는 그대로다.
func _roll_new_type() -> int:
	var roll := randf()
	var acc := 0.0
	for i in range(MonsterData.SPAWN_TYPES.size()):
		if elapsed < MonsterData.SPAWN_AT[i]:
			continue
		acc += MonsterData.SPAWN_CHANCE[i]
		if roll < acc:
			return MonsterData.SPAWN_TYPES[i]
	return -1

func _spawn_point() -> Vector2:
	# 화면 바깥 타원(모드별 반지름의 1~1.15배)에서 등장, 아레나 안으로 클램프
	var a := randf() * TAU
	var r := randf_range(1.0, 1.15)
	var rad: Vector2 = DisplayMode.SPEC[mode]["spawn_radius"] / zoom # 확대하면 화면이 좁아지므로 바로 바깥에서
	var p := player.position + Vector2(cos(a) * rad.x, sin(a) * rad.y) * r
	return p.clamp(arena_rect.position + Vector2(4, 4), arena_rect.end - Vector2(4, 4))

func burst_spawn(n: int) -> void:
	run.assisted = true
	for i in range(n):
		enemies.spawn(EnemyManager.Type.GRUNT, _spawn_point())

func _unhandled_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and not choosing and screens.page == RunScreens.Page.NONE:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(1)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(-1)
		return
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.physical_keycode == KEY_F6:
		toggle_lab()
		return
	if lab and k.physical_keycode in [KEY_TAB, KEY_F3, KEY_F4, KEY_P]:
		return # 실험실에서는 로드아웃·스폰·레벨업·일시정지 단축키를 막는다
	if lab and k.physical_keycode == KEY_R:
		_reset_lab_dummy()
		return
	match k.physical_keycode:
		KEY_1, KEY_2, KEY_3, KEY_4:
			runtime.toggle_slot(k.physical_keycode - KEY_1)
			_refresh_slot_icons()
		KEY_TAB:
			set_loadout(loadout_index + 1)
		KEY_R:
			restart()
		KEY_F3:
			burst_spawn(100)
		KEY_F4:
			debug_level_up()
		KEY_F11:
			toggle_fullscreen()
		KEY_ENTER:
			if k.alt_pressed:
				toggle_fullscreen()
		KEY_EQUAL, KEY_KP_ADD:
			zoom_by(1)
		KEY_MINUS, KEY_KP_SUBTRACT:
			zoom_by(-1)
		KEY_0:
			set_zoom(DisplayMode.SPEC[mode]["zoom"])
		KEY_F1:
			set_debug_hud(not debug_hud)
		KEY_F2:
			toggle_mode()
		KEY_G:
			set_god(not player.god)
		KEY_P:
			toggle_pause()

# ---------------------------------------------------------------- HUD
func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	# 화면비가 달라져도(16:9~20:9, 모바일) 잘리지 않도록 전부 앵커로 배치
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)

	hud_bars = HudBars.new()
	root.add_child(hud_bars)

	_hud_label = _make_label(8, Color("e0e0ff"))
	_hud_label.position = Vector2(6, 26) # 위쪽은 경험치 바 / 레벨 / 과부하 게이지
	root.add_child(_hud_label)

	_help_label = _make_label(7, Color(1, 1, 1, 0.6))
	_help_label.text = HELP_KEYS
	root.add_child(_help_label)

	_center_label = _make_label(14, Color("ffd6e0"))
	_center_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_center_label.visible = false
	root.add_child(_center_label)
	_center_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_slot_box = HBoxContainer.new()
	_slot_box.add_theme_constant_override("separation", 6)
	root.add_child(_slot_box)
	_slot_box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 6)
	_slot_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_slot_box.grow_vertical = Control.GROW_DIRECTION_BEGIN

	touch = TouchControls.new()
	root.add_child(touch)
	touch.loadout_pressed.connect(func(): set_loadout(loadout_index + 1))
	touch.restart_pressed.connect(restart)
	touch.debug_toggled.connect(set_debug_hud)
	touch.god_pressed.connect(func(): set_god(not player.god))
	touch.pause_pressed.connect(toggle_pause)
	touch.spawn_pressed.connect(func(): burst_spawn(100))
	touch.levelup_pressed.connect(debug_level_up)
	touch.zoom_step.connect(zoom_by)
	player.touch = touch

	# 탑·결과 화면: 전투 HUD는 덮고, 오른쪽 위 버튼(화면 모드·전체화면·실험실)은 그 위에 남긴다
	screens = RunScreens.new()
	root.add_child(screens)
	screens.play_pressed.connect(restart)
	screens.tower_pressed.connect(func():
		restart()
		open_tower())

	# 화면 모드 전환 버튼 (두 모드 모두 오른쪽 위에 표시)
	_mode_button = Button.new()
	_mode_button.custom_minimum_size = Vector2(40, 40)
	_mode_button.focus_mode = Control.FOCUS_NONE
	_mode_button.add_theme_font_size_override("font_size", 10)
	_mode_button.modulate = Color(1, 1, 1, 0.75)
	_mode_button.tooltip_text = "모바일 / PC 화면 전환 (F2)"
	_mode_button.pressed.connect(toggle_mode)
	root.add_child(_mode_button)
	_mode_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_mode_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 6)
	_mode_button.offset_top = 14 # 경험치 바 아래

	# PC 전체화면 버튼 (모드 버튼 왼쪽, PC 모드에서만)
	_fs_button = Button.new()
	_fs_button.text = "전체"
	_fs_button.custom_minimum_size = Vector2(40, 40)
	_fs_button.focus_mode = Control.FOCUS_NONE
	_fs_button.add_theme_font_size_override("font_size", 10)
	_fs_button.modulate = Color(1, 1, 1, 0.75)
	_fs_button.tooltip_text = "전체화면 (F11 / Alt+Enter)"
	_fs_button.pressed.connect(toggle_fullscreen)
	root.add_child(_fs_button)
	_fs_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_fs_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 6)
	_fs_button.offset_top = 14
	_fs_button.offset_right = -52
	_fs_button.offset_left = -92
	get_viewport().size_changed.connect(_on_window_resized)

	# 마법 실험실 진입 버튼 (오른쪽 위, 모드 버튼 왼쪽)
	_lab_button = Button.new()
	_lab_button.text = "실험실"
	_lab_button.custom_minimum_size = Vector2(44, 40)
	_lab_button.focus_mode = Control.FOCUS_NONE
	_lab_button.add_theme_font_size_override("font_size", 10)
	_lab_button.modulate = Color(1, 1, 1, 0.75)
	_lab_button.tooltip_text = "마법 조합 실험실 (F6)"
	_lab_button.pressed.connect(toggle_lab)
	root.add_child(_lab_button)
	_lab_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_lab_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 6)
	_lab_button.offset_top = 14

	lab_ui = SpellLabUI.new()
	root.add_child(lab_ui)
	lab_ui.recipe_changed.connect(_on_lab_recipe)
	lab_ui.dummy_next.connect(_next_lab_dummy)
	lab_ui.exit_pressed.connect(exit_lab)

	# 레벨업 카드 화면은 맨 위에 (일시정지 중에도 동작)
	forge = SpellForgeUI.new()
	root.add_child(forge)
	forge.forged.connect(_on_forged)
	forge.skipped.connect(_on_forge_skipped)
	_layout_help.call_deferred()

# 도움말은 하단 버튼 줄(디버그 줄 포함) 바로 위에 둔다
func _layout_help() -> void:
	var reserved := touch.bottom_reserved() if (touch and is_mobile()) else 50.0 # 일반 모드: 슬롯 아이콘 줄 위
	_help_label.anchor_left = 0.0
	_help_label.anchor_right = 0.0
	_help_label.anchor_top = 1.0
	_help_label.anchor_bottom = 1.0
	_help_label.offset_left = 6.0
	_help_label.offset_top = -reserved - 12.0
	_help_label.offset_bottom = -reserved

const HELP_KEYS := "WASD 이동 | 1~4 슬롯 끄기/켜기 | Tab 로드아웃 | R 재시작 | 휠/+- 줌 | F11 전체화면 | F1 디버그 | F2 모바일/PC | F6 실험실"
const HELP_TOUCH := "드래그 이동 | 두 손가락 줌 | 주문 아이콘 탭: 끄기/켜기"

func _make_label(size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 3)
	return l

func _refresh_slot_icons() -> void:
	if _slot_box == null:
		return
	for c in _slot_box.get_children():
		c.queue_free()
	_slot_icons.clear()
	for s in runtime.slots:
		var tr := TextureRect.new()
		tr.texture = PixelEffectGenerator.get_or_bake(s.spell, 32)
		tr.custom_minimum_size = Vector2(40, 40) # 모바일 최소 터치 크기
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.mouse_filter = Control.MOUSE_FILTER_STOP
		var idx := _slot_icons.size()
		tr.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
				runtime.toggle_slot(idx)
				_refresh_slot_icons())
		var star := int(s.spell.get("star", 0))
		if star > 0:
			var st := Label.new()
			st.text = "★%d" % star
			st.add_theme_font_size_override("font_size", 10)
			st.add_theme_color_override("font_color", Color("ffd23f"))
			st.add_theme_color_override("font_outline_color", Color.BLACK)
			st.add_theme_constant_override("outline_size", 3)
			st.mouse_filter = Control.MOUSE_FILTER_IGNORE
			tr.add_child(st)
			st.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE)
		_slot_box.add_child(tr)
		_slot_icons.append(tr)

func _update_hud() -> void:
	var lines: Array[String] = []
	lines.append("HP %d/%d" % [int(player.hp), int(ArenaPlayer.MAX_HP)])
	lines.append("%02d:%02d   kills %d   enemies %d   FPS %d" % [floori(elapsed / 60.0), int(elapsed) % 60, kills, enemies.alive_count, Engine.get_frames_per_second()])
	lines.append("FX  spells %d/%d | vfx %d/%d | popups %d/%d" % [runtime.active_count, SpellRuntime.MAX_OBJECTS,
		vfx.active_sprites, VfxPool.MAX_SPRITES, popups.active_count, DamagePopups.MAX_POPUPS])
	lines.append("XP %d/%d   forged %d   shards %d" % [xp, xp_next, forge_count, shards])
	if player.god:
		lines.append("GOD MODE (no damage)")
	if debug_hud:
		_debug_lines(lines)
	lines.append("LOADOUT [%s]   %s" % [_loadouts[loadout_index]["name"], DisplayMode.mode_name(mode)])
	for i in range(runtime.slots.size()):
		var s := runtime.slots[i]
		var sp := s.spell
		lines.append(" %d %s %s  dmg %sx%d  cd %ss%s" % [i + 1, "*" if s.enabled else "-", _spell_name(sp),
			str(sp["damage_per_hit"]), int(sp["proj_count"]) * int(sp["cast_count"]), CardDeck._sec(sp["cooldown"]),
			_risk_text(sp["risk_tags"])])
	_hud_label.text = "\n".join(lines)
	for i in range(mini(_slot_icons.size(), runtime.slots.size())):
		var s := runtime.slots[i]
		var ready_t := 1.0 - clampf(s.cd / maxf(0.01, float(s.spell["cooldown"])), 0.0, 1.0)
		_slot_icons[i].modulate = Color(1, 1, 1, 0.4 + 0.6 * ready_t) if s.enabled else Color(0.3, 0.3, 0.3, 0.6)

func _risk_text(tags: Array) -> String:
	var out := ""
	for t: String in tags:
		if t != "OVERLOAD_RISK" or SpellRuntime.SHOW_OVERLOAD:
			out += ("  !" if out == "" else ",") + t
	return out

# F1/DBG: 병목 확인용 상세 정보
func _debug_lines(lines: Array[String]) -> void:
	lines.append("frame %.1fms (worst %.1f) | enemy %.1f spell %.1f vfx %.1f pop %.1f" % [_frame_ms_avg, _frame_ms_worst,
		enemies.last_us / 1000.0, runtime.last_us / 1000.0, vfx.last_us / 1000.0, (popups.last_us + popups.draw_us) / 1000.0])
	lines.append("overload %.0f%% %s | hitstop %d%s | gems %d merged %d | slices %d" % [runtime.overload_gauge,
		_bar(runtime.overload_gauge / 100.0), HitStop.count, " (off)" if HitStop.suppressed else "",
		gems.active_count, gems.merged_total, vfx.slices])
	lines.append("recycled obj %d vfx %d pop %d | skip pop %d trig %d echo %d" % [runtime.recycled_total,
		vfx.recycled_total, popups.recycled_total, popups.dropped_small, runtime.throttled_triggers, runtime.dropped_echoes])
	var c := runtime.counters
	var reactions: Array[String] = []
	for k in c:
		if str(k).begins_with("reaction_"):
			reactions.append("%s %d" % [str(k).substr(9), c[k]])
	lines.append("casts %d echo %d | trig hit %d kill %d exp %d per %d | chain %d" % [c.get("casts", 0), c.get("echo_casts", 0),
		c.get("trigger_hit", 0), c.get("trigger_kill", 0), c.get("trigger_expire", 0), c.get("trigger_periodic", 0), c.get("chain", 0)])
	if not reactions.is_empty():
		lines.append("reactions " + ", ".join(reactions))

static func _bar(t: float) -> String:
	var n := int(round(clampf(t, 0.0, 1.0) * 10.0))
	return "[" + "|".repeat(n) + ".".repeat(10 - n) + "]"

static func _spell_name(sp: Dictionary) -> String:
	var n := CardDeck.auto_name(sp)
	if not (sp["triggered_spells"] as Array).is_empty():
		n += " >" + str((sp["triggered_spells"] as Array).size())
	return n

func stats() -> Dictionary:
	return {
		"elapsed": elapsed, "kills": kills, "enemies": enemies.alive_count,
		"spell_objs": runtime.active_count, "vfx": vfx.active_sprites, "lines": vfx.active_lines,
		"popups": popups.active_count, "recycled_objs": runtime.recycled_total,
		"recycled_vfx": vfx.recycled_total, "recycled_popups": popups.recycled_total,
		"throttled_triggers": runtime.throttled_triggers, "peak_per_second": runtime.peak_per_second,
		"overload": runtime.overload_gauge, "player_hp": player.hp,
		"enemy_ms": enemies.last_us / 1000.0, "spell_ms": runtime.last_us / 1000.0, "vfx_ms": vfx.last_us / 1000.0, "popup_ms": (popups.last_us + popups.draw_us) / 1000.0,
		"dropped_small_popups": popups.dropped_small, "dropped_echoes": runtime.dropped_echoes,
		"level": level, "cards": forge_count, "gems": gems.active_count, "slots": runtime.slots.size(),
		"hitstops": HitStop.count, "meltdowns": runtime.meltdown_count,
	}

# ---------------------------------------------------------------- 마법 실험실
func toggle_lab() -> void:
	if lab:
		exit_lab()
	else:
		enter_lab()

func enter_lab() -> void:
	if lab or choosing:
		return
	_settle(true) # 진행 중이던 판은 여기서 끝난다
	_run_over = true
	_result_t = 0.0
	screens.close()
	lab = true
	_lab_saved = {"spawning": spawning, "leveling": leveling, "god": player.god, "autopilot": player.autopilot}
	spawning = false
	leveling = false
	get_tree().paused = false
	_center_label.visible = false
	enemies.reset()
	runtime.clear_all()
	vfx.clear_all()
	popups.clear_all()
	gems.clear_all()
	player.dead = false
	player.hp = ArenaPlayer.MAX_HP
	player.position = arena_rect.get_center()
	player.locked = true
	player.autopilot = false
	set_god(true) # 무적: 조합만 시험
	_spawn_lab_dummy()
	_apply_mode_ui() # 패널 열기 → recipe_changed로 첫 레시피 장착

func exit_lab() -> void:
	if not lab:
		return
	lab = false
	lab_ui.close()
	_cam_base = Vector2.ZERO
	player.locked = false
	spawning = _lab_saved.get("spawning", true)
	leveling = _lab_saved.get("leveling", true)
	player.autopilot = _lab_saved.get("autopilot", false)
	set_god(_lab_saved.get("god", false))
	lab_dummy = null
	_apply_mode_ui()
	restart()
	if flow:
		open_tower()

func _on_lab_recipe(recipe: Dictionary) -> void:
	if not lab:
		return
	_lab_recipe = recipe
	runtime.clear_all()
	runtime.set_loadout([recipe])
	_refresh_slot_icons()
	_reset_lab_meter()

func _spawn_lab_dummy() -> void:
	enemies.reset()
	var t: int = LAB_DUMMY_TYPES[_lab_dummy_i % LAB_DUMMY_TYPES.size()]
	var at := player.position + LAB_DUMMY_OFFSET
	lab_dummy = _spawn_lab_enemy(t, at)
	for i in range(LAB_EXTRA_OFFSETS.size()):
		var et: int = LAB_DUMMY_TYPES[(_lab_dummy_i + 1 + i) % LAB_DUMMY_TYPES.size()]
		_spawn_lab_enemy(et, at + LAB_EXTRA_OFFSETS[i])
	lab_ui.set_dummy_name(str(MonsterData.TYPES[t]["name"]))
	_reset_lab_meter()

func _spawn_lab_enemy(t: int, at: Vector2) -> EnemyManager.Enemy:
	enemies.spawn(t, at)
	var en := enemies.last_spawned
	en.invincible = true
	en.anchored = true
	en.home = at
	return en

func _next_lab_dummy() -> void:
	_lab_dummy_i += 1
	runtime.clear_all()
	_spawn_lab_dummy()

func _reset_lab_dummy() -> void:
	runtime.clear_all()
	_spawn_lab_dummy()

func _reset_lab_meter() -> void:
	enemies.dummy_damage = 0.0
	_lab_samples.clear()
	_lab_sample_t = 0.0
	lab_ui.set_dps(0.0, 0.0)

# 0.25초마다 누적 피해를 기록해 최근 5초(20칸) 평균 DPS를 낸다 (매 프레임 문자열 갱신 없음)
func _tick_lab(delta: float) -> void:
	_lab_sample_t += delta
	if _lab_sample_t < 0.25:
		return
	_lab_sample_t -= 0.25
	_lab_samples.append(enemies.dummy_damage)
	if _lab_samples.size() > 21:
		_lab_samples.remove_at(0)
	var span := (_lab_samples.size() - 1) * 0.25
	var dps := (_lab_samples[-1] - _lab_samples[0]) / span if span > 0.0 else 0.0
	lab_ui.set_dps(dps, enemies.dummy_damage)
