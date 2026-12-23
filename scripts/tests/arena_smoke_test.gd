# arena_smoke_test.gd
# 아레나를 자동 조종(autopilot)으로 돌리며 단계별로 검증한다.
#   phase 0~2: 로드아웃 3종 (2번은 적 300마리 추가 부하)
#   phase 3  : 상한 스트레스. 부서진 주문을 매 물리 프레임 강제 시전해
#              풀 상한/오래된 효과 회수/프레임당 트리거 상한/과부하 게이지가 동작하는지 확인
# 매 프레임 풀 사용량이 상한을 넘지 않는지, 적이 실제로 처치되는지 본다.
# 헤드리스 실행 시 실패 개수를 종료 코드로 돌려준다.
extends Node

const PHASE_SECONDS := 12.0
const PHASES := 4

var arena: Arena
var _phase := -1
var _phase_t := 0.0
var _fails := 0
var _max := {}
var _kills_start := 0
var _worst_frame_ms := 0.0
var _frames := 0
var _sum_frame_ms := 0.0
var _sys := {}
var _stress_spell: Dictionary = {}
var _recycled_before := 0
var _throttled_before := 0
var _burst_done := false

func _ready() -> void:
	Engine.time_scale = 2.0
	arena = (load("res://scenes/arena/arena.tscn") as PackedScene).instantiate()
	arena.autopilot = true
	add_child(arena)
	_next_phase()

func _next_phase() -> void:
	if _phase >= 0:
		_report_phase()
	_phase += 1
	_phase_t = 0.0
	if _phase >= PHASES:
		_finish()
		return
	_max = {"spell_objs": 0, "vfx": 0, "popups": 0, "enemies": 0}
	_worst_frame_ms = 0.0
	_frames = 0
	_sum_frame_ms = 0.0
	_sys = {"enemy_ms": 0.0, "spell_ms": 0.0, "vfx_ms": 0.0, "popup_ms": 0.0}
	_kills_start = arena.total_kills
	if _phase == 3:
		_stress_spell = SpellCompiler.compile(SpellPresets.recipe(
			[SpellCompiler.Element.ICE, SpellCompiler.Element.LIGHTNING], SpellCompiler.Form.ARROW,
			["split", "split", "split", "pierce",
			SpellPresets.mod("on_hit", SpellPresets.recipe([SpellCompiler.Element.LIGHTNING], SpellCompiler.Form.ARROW, ["split"]))]))
		_recycled_before = arena.runtime.recycled_total + arena.vfx.recycled_total + arena.popups.recycled_total
		_throttled_before = arena.runtime.throttled_triggers
		arena.burst_spawn(200)
		print("\n--- phase 3: CAP STRESS (27발 관통 + 적중 시 3발, 매 프레임 시전) ---")
	else:
		arena.set_loadout(_phase + 1) # 0번은 Fresh Run (레벨업으로 키우는 판)
		if _phase == 2:
			arena.burst_spawn(300)
		print("\n--- phase %d: loadout '%s'%s ---" % [_phase, SpellPresets.loadouts()[_phase + 1]["name"],
			" + 적 300 추가" if _phase == 2 else ""])

func _physics_process(_delta: float) -> void:
	if _phase == 3 and _phase_t < 6.0:
		var p := arena.player.global_position
		arena.runtime.cast_spell(_stress_spell, p, Vector2.from_angle(randf() * TAU), 0, false)
		if not _burst_done:
			_burst_done = true
			# 한 프레임에 적중 트리거 80번 → 상한(48) 초과분은 버려져야 한다
			for i in range(80):
				arena.runtime._run_triggers(_stress_spell, "hit", p, Vector2.RIGHT, 0)

func _process(delta: float) -> void:
	if _phase >= PHASES:
		return
	_phase_t += delta
	var s := arena.stats()
	for k in _max:
		_max[k] = maxi(_max[k], int(s[k]))
	var ms := (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
	_worst_frame_ms = maxf(_worst_frame_ms, ms)
	_sum_frame_ms += ms
	for key in _sys:
		_sys[key] += float(s[key])
	_frames += 1
	if _phase_t >= PHASE_SECONDS:
		_next_phase()

func _expect(cond: bool, label: String) -> void:
	if cond:
		print("  PASS  ", label)
	else:
		_fails += 1
		printerr("  FAIL  ", label)

func _report_phase() -> void:
	var s := arena.stats()
	var k: int = arena.total_kills - _kills_start
	print("  stats: ", JSON.stringify(s))
	print("  peak: ", JSON.stringify(_max), "  frame(ms) avg %.2f worst %.2f" % [_sum_frame_ms / maxi(1, _frames), _worst_frame_ms])
	var parts: Array[String] = []
	for key in _sys:
		parts.append("%s %.2f" % [key, _sys[key] / maxi(1, _frames)])
	print("  system avg(ms): ", ", ".join(parts))
	_expect(k > 0, "처치 발생 (%d)" % k)
	_expect(_max["spell_objs"] <= SpellRuntime.MAX_OBJECTS, "주문 오브젝트 <= %d (최대 %d)" % [SpellRuntime.MAX_OBJECTS, _max["spell_objs"]])
	_expect(_max["vfx"] <= VfxPool.MAX_SPRITES, "이펙트 <= %d (최대 %d)" % [VfxPool.MAX_SPRITES, _max["vfx"]])
	_expect(_max["popups"] <= DamagePopups.MAX_POPUPS, "팝업 <= %d (최대 %d)" % [DamagePopups.MAX_POPUPS, _max["popups"]])
	_expect(_max["enemies"] <= EnemyManager.MAX_ENEMIES, "적 <= %d (최대 %d)" % [EnemyManager.MAX_ENEMIES, _max["enemies"]])
	var shown := _count_visible(arena.runtime)
	var thinned := _count_thinned(arena.runtime)
	_expect(arena.runtime.active_count == shown + thinned, "주문 풀 카운터 = 표시 수 + 솎은 장판 수 (%d = %d + %d)" % [arena.runtime.active_count, shown, thinned])
	_expect(arena.vfx.active_sprites == _count_fx(arena.vfx), "이펙트 풀 카운터 = 실제 활성 수")
	if _phase == 3:
		var rec := arena.runtime.recycled_total + arena.vfx.recycled_total + arena.popups.recycled_total - _recycled_before
		var thr := arena.runtime.throttled_triggers - _throttled_before
		_expect(_max["spell_objs"] == SpellRuntime.MAX_OBJECTS, "주문 풀이 상한(%d)까지 참" % SpellRuntime.MAX_OBJECTS)
		_expect(rec > 0, "상한 초과 시 오래된 효과부터 회수 (%d회)" % rec)
		_expect(thr > 0, "프레임당 트리거 상한 작동 (%d건 제한)" % thr)
		_expect(arena.runtime.peak_per_second > SpellRuntime.OVERLOAD_THRESHOLD, "초당 효과가 과부하 임계치 초과 (최대 %d/s)" % arena.runtime.peak_per_second)

# 화면 모드 전환: 기준 해상도/아레나/터치 UI/적 격자가 모드에 맞게 바뀌는지
func _check_modes() -> void:
	print("
--- display mode switch ---")
	arena.player.autopilot = false
	arena.set_mode(DisplayMode.Mode.DESKTOP, false)
	await get_tree().process_frame
	_expect(get_tree().root.content_scale_size == Vector2i(640, 360), "일반 모드: 기준 해상도 640x360 가로")
	_expect(arena.arena_rect.size == Vector2(1280, 720) and not arena.touch.visible, "일반 모드: 가로 아레나 + 터치 UI 숨김")
	# 세로 아레나 밖이던 오른쪽 끝에서도 격자 판정이 되는지
	arena.enemies.spawn(EnemyManager.Type.GRUNT, Vector2(1250, 360))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var near := arena.enemies.nearest(Vector2(1250, 360), 40.0)
	_expect(near != null, "일반 모드: 아레나 오른쪽 끝 적도 격자에서 찾음")
	# 카메라 줌 (PC 기본 1.5배, 0.5 단위, 확대하면 적은 화면 바로 바깥에서 등장)
	arena.set_zoom(DisplayMode.SPEC[DisplayMode.Mode.DESKTOP]["zoom"], false)
	_expect(is_equal_approx(arena.camera.zoom.x, 1.5), "일반 모드 기본 줌 4/3 → 헤드리스 0.5 단위 1.5")
	arena.set_zoom(2.2, false)
	_expect(arena.zoom == 2.0, "줌은 0.5 단위로 맞춤 (2.2 → %.1f)" % arena.zoom)
	var far := 0.0
	for i in range(50):
		far = maxf(far, arena._spawn_point().distance_to(arena.player.position))
	_expect(far < 360.0 / 2.0 * 1.2, "줌 2배면 등장 거리도 절반 (최대 %.0f)" % far)
	arena.set_mode(DisplayMode.Mode.MOBILE, false)
	await get_tree().process_frame
	_expect(get_tree().root.content_scale_size == Vector2i(360, 640), "모바일 모드: 기준 해상도 360x640 세로")
	_expect(arena.arena_rect.size == Vector2(720, 1280) and arena.touch.visible, "모바일 모드: 세로 아레나 + 터치 UI 표시")
	_expect(arena.enemies.alive_count == 0 and arena.kills == 0, "전환 시 판 초기화")

# 모바일: 왼쪽 화면 터치 후 오른쪽으로 드래그하면 플레이어가 오른쪽으로 움직여야 한다
func _check_touch() -> void:
	print("\n--- touch controls ---")
	arena.set_mode(DisplayMode.Mode.MOBILE, false) # 터치 UI는 모바일 모드에서만 켜진다
	arena.enemies.reset()
	arena.player.autopilot = false
	var start_x := arena.player.position.x
	var down := InputEventScreenTouch.new()
	down.index = 0
	down.pressed = true
	down.position = _to_window(Vector2(150, 360))
	get_viewport().push_input(down)
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = _to_window(Vector2(190, 360))
	get_viewport().push_input(drag)
	for i in range(20):
		await get_tree().process_frame
	_expect(arena.touch.direction.x > 0.9, "가상 조이스틱 방향 (%.2f, %.2f)" % [arena.touch.direction.x, arena.touch.direction.y])
	_expect(arena.player.position.x > start_x + 5.0, "터치 드래그로 플레이어 이동 (%.1f px)" % (arena.player.position.x - start_x))
	var up := InputEventScreenTouch.new()
	up.index = 0
	up.pressed = false
	up.position = _to_window(Vector2(190, 360))
	get_viewport().push_input(up)
	await get_tree().process_frame
	await get_tree().process_frame
	_expect(arena.touch.direction == Vector2.ZERO, "손 떼면 정지")

# push_input은 창 좌표를 받아 화면 스트레치 역변환을 적용하므로 뷰포트 좌표를 창 좌표로 바꿔 넣는다
# 모바일: 두 손가락 핀치로 줌
func _check_pinch() -> void:
	var before := arena.zoom
	arena.set_zoom(1.0, false)
	for i in [0, 1]:
		var t := InputEventScreenTouch.new()
		t.index = i
		t.pressed = true
		t.position = _to_window(Vector2(180, 300 + i * 40))
		get_viewport().push_input(t)
	var d := InputEventScreenDrag.new()
	d.index = 1
	d.position = _to_window(Vector2(180, 300 + 90))
	get_viewport().push_input(d)
	await get_tree().process_frame
	_expect(arena.zoom == 1.5 and arena.touch.direction == Vector2.ZERO, "핀치 벌리기 → 줌 1.0 → %.1f (이동 없음)" % arena.zoom)
	for i in [0, 1]:
		var u := InputEventScreenTouch.new()
		u.index = i
		u.pressed = false
		u.position = _to_window(Vector2(180, 300))
		get_viewport().push_input(u)
	arena.set_zoom(before) # 사용자 저장값 복구

# 마법 실험실: 주인공 고정 + 왼쪽 무적 허수아비, 직접 조합, 넉백 후 제자리 복귀
func _check_lab() -> void:
	arena.enter_lab()
	await get_tree().process_frame
	_expect(arena.lab and arena.lab_ui.visible and not arena.spawning and arena.player.locked, "실험실 진입: 패널 표시, 스폰 끔, 주인공 고정")
	var d := arena.lab_dummy
	_expect(d != null and d.invincible and d.pos.x < arena.player.position.x and arena.enemies.alive_count == 4, "왼쪽에 무적 몬스터 + 주변 3마리 (%d)" % arena.enemies.alive_count)
	var home := d.pos
	var ppos := arena.player.position
	arena.lab_ui.toggle_element(SpellCompiler.Element.ICE) # 화염+얼음
	arena.lab_ui.set_form(SpellCompiler.Form.ORB)
	arena.lab_ui.add_mod("split")
	arena.lab_ui.add_mod("on_hit")
	var r: Dictionary = arena.lab_ui.build_recipe()
	_expect(r["elements"].size() == 2 and r["form"] == SpellCompiler.Form.ORB and r["modifiers"].size() == 2, "직접 조합 → 레시피 (원소2·구체·분열·적중시)")
	_expect(arena.runtime.slots.size() == 1, "조합한 주문 1개만 장착")
	for i in range(240):
		await get_tree().physics_frame
	_expect(arena.enemies.dummy_damage > 0.0 and d.hp == d.max_hp and d.alive, "허수아비는 피해만 기록되고 죽지 않음 (누적 %d)" % int(arena.enemies.dummy_damage))
	_expect(arena.player.position == ppos and arena.enemies.alive_count == 4, "주인공은 제자리, 몬스터 4마리 그대로")
	d.frozen_t = 0.0
	d.push = Vector2(-400, 0) # 강제 넉백
	for i in range(6):
		await get_tree().physics_frame
	var pushed := home.distance_to(d.pos)
	arena.runtime.clear_all()
	arena.runtime.set_loadout([])
	for i in range(240):
		await get_tree().physics_frame
	_expect(pushed > 5.0 and home.distance_to(d.pos) < 1.5, "넉백 %.0fpx 밀린 뒤 제자리 복귀 (남은 거리 %.1f)" % [pushed, home.distance_to(d.pos)])
	arena.exit_lab()
	await get_tree().process_frame
	_expect(not arena.lab and not arena.lab_ui.visible and not arena.player.locked, "실험실 나가기 → 원래 모드")

func _to_window(p: Vector2) -> Vector2:
	return get_viewport().get_final_transform() * p

func _count_visible(node: Node) -> int:
	var n := 0
	for c in node.get_children():
		if c is Sprite2D and c.visible:
			n += 1
	return n

# 겹쳐서 일부러 숨긴 장판·오라만 센다. 투사체·정령이 숨어 있으면 세지 않아 검사가 실패한다.
func _count_thinned(rt: SpellRuntime) -> int:
	var n := 0
	for o in rt._objs:
		if o.active and not o.sprite.visible and (o.kind == SpellRuntime.Kind.ZONE or o.kind == SpellRuntime.Kind.AURA):
			n += 1
	return n

# 이펙트는 노드 없이 한 노드가 그리므로 풀에서 직접 센다
func _count_fx(vfx: VfxPool) -> int:
	var n := 0
	for f in vfx._fx:
		if f.active:
			n += 1
	return n

func _finish() -> void:
	Engine.time_scale = 1.0
	await _check_modes()
	await _check_touch()
	await _check_pinch()
	await _check_lab()
	print("\nARENA SMOKE RESULT: %d failed" % _fails)
	if DisplayServer.get_name() == "headless":
		get_tree().quit(_fails)
