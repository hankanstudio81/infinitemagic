# spell_compiler_test.gd
# 빈 씬의 Node에 붙여서 실행하면 콘솔에 조합 결과와 캐시 생성 여부를 출력한다.
# 아래쪽 단언(assert) 케이스는 기획서 규칙과 엣지 케이스를 검증하며,
# 헤드리스 실행 시 실패 개수를 종료 코드로 돌려준다.
extends Node

const E := SpellCompiler.Element
const F := SpellCompiler.Form
const K := SpellCompiler.ModKind

var _fails := 0
var _passes := 0

func _ready() -> void:
	var recipe := {
		"elements": [E.ICE, E.LIGHTNING],
		"form": F.ORB,
		"modifiers": [
			{"id": "split", "kind": K.COUNT, "mult_proj": 3.0, "weight": 3.0},
			{"id": "echo", "kind": K.COUNT, "mult_cast": 2.0, "weight": 3.0},
			{"id": "power", "kind": K.STAT, "add_damage_pct": 0.4, "weight": 3.0},
			{
				"id": "on_hit", "kind": K.TRIGGER, "weight": 3.0,
				"sub_recipe": {
					"elements": [E.LIGHTNING],
					"form": F.ARROW,
					"modifiers": [
						{"id": "split", "kind": K.COUNT, "mult_proj": 3.0, "weight": 3.0}
					]
				}
			}
		]
	}

	var compiled := SpellCompiler.compile(recipe)
	print("=== COMPILED SPELL ===")
	print(JSON.stringify(compiled, "\t"))

	var tex1 := PixelEffectGenerator.get_or_bake(compiled, 16)
	var tex2 := PixelEffectGenerator.get_or_bake(compiled, 16)
	print("Texture baked: ", tex1.get_size(), " | Cache hit (same instance): ", tex1 == tex2)

	print("\n=== RULE / EDGE CASE CHECKS ===")
	_check_main_recipe(compiled)
	_check_stacking()
	_check_trigger_rules()
	_check_elements_and_reactions()
	_check_bad_input()
	_check_generator(compiled)

	print("\nRESULT: %d passed, %d failed" % [_passes, _fails])
	if DisplayServer.get_name() == "headless":
		get_tree().quit(_fails)

func _expect(cond: bool, label: String) -> void:
	if cond:
		_passes += 1
		print("  PASS  ", label)
	else:
		_fails += 1
		printerr("  FAIL  ", label)

func _check_main_recipe(c: Dictionary) -> void:
	# 25 × (1 + 0.4) × 0.6 × 2원소 = 42
	_expect(is_equal_approx(c["damage_per_hit"], 42.0), "이중 원소 60%×2, 강화 +40% → 피해 42")
	_expect(c["proj_count"] == 3 and c["cast_count"] == 2, "분열 ×3, 메아리 ×2")
	_expect(is_equal_approx(c["total_burst_damage"], 252.0), "총 버스트 42 × 6 = 252")
	# (15 + 3×4) × (3×2) = 162
	_expect(is_equal_approx(c["cast_weight"], 162.0), "시전 무게 (15+12)×6 = 162")
	_expect(is_equal_approx(c["cooldown"], 2.7), "쿨다운 162/60 = 2.7초 (기본 1.2초보다 길어짐)")
	_expect(c["reaction"] == "SHATTER", "얼음+번개 = 파쇄")
	_expect(c["triggered_spells"].size() == 1 and c["triggered_spells"][0]["trigger_event"] == "hit", "적중 시 트리거 1개")
	# 6 × (1 + 3) = 24 ≥ 18 → 트리거 연쇄까지 포함한 과부하 경고
	_expect(c["risk_tags"].has("OVERLOAD_RISK"), "트리거 포함 효과 24개 → OVERLOAD_RISK")

func _check_stacking() -> void:
	var power := {"id": "power", "kind": K.STAT, "add_damage_pct": 0.4}
	var c := SpellCompiler.compile({"elements": [E.FIRE], "form": F.ARROW, "modifiers": [power, power]})
	_expect(is_equal_approx(c["damage_per_hit"], 18.0), "강화 2개 = +80% (덧셈) → 18")

	var split := {"id": "split", "kind": K.COUNT, "mult_proj": 3.0}
	var echo := {"id": "echo", "kind": K.COUNT, "mult_cast": 2.0}
	c = SpellCompiler.compile({"elements": [E.FIRE], "form": F.ARROW, "modifiers": [split, split, echo]})
	_expect(c["proj_count"] == 9 and c["cast_count"] == 2, "분열 2 + 메아리 = 9발 × 2회")
	_expect(c["risk_tags"].has("OVERLOAD_RISK"), "18발 → OVERLOAD_RISK")

	var pierce := {"id": "pierce", "kind": K.PATH, "add_pierce": 1}
	c = SpellCompiler.compile({"elements": [E.FIRE], "form": F.ARROW, "modifiers": [pierce, pierce]})
	_expect(c["pierce"] == 2 and c["path_tags"] == ["pierce"], "궤적(관통) 덧셈 → 관통 2")

	var blood := {"id": "blood_pact", "kind": K.COST}
	c = SpellCompiler.compile({"elements": [E.SHADOW], "form": F.AURA, "modifiers": [blood, blood]})
	_expect(is_equal_approx(c["damage_per_hit"], 12.0) and c["risk_tags"].count("SELF_HP_COST") == 1,
		"피의 계약 2개 = +200% 덧셈, 위험 태그 중복 없음")

	var bad_count := {"id": "zero", "kind": K.COUNT, "mult_proj": 0.0}
	c = SpellCompiler.compile({"elements": [E.FIRE], "form": F.ARROW, "modifiers": [bad_count]})
	_expect(c["proj_count"] == 1 and c["cast_weight"] > 0.0, "배수 0인 횟수 변형자는 1로 취급")

func _check_trigger_rules() -> void:
	# 트리거 오른쪽 슬롯은 하위 주문 소속: 부모 투사체 수/비용에 영향 없음
	var c := SpellCompiler.compile({
		"elements": [E.LIGHTNING], "form": F.ORB,
		"modifiers": [
			{"id": "on_kill", "kind": K.TRIGGER},
			{"id": "split", "kind": K.COUNT, "mult_proj": 3.0},
		]
	})
	_expect(c["proj_count"] == 1, "트리거 오른쪽 분열은 부모에 적용 안 됨")
	_expect(is_equal_approx(c["cast_weight"], 18.0), "부모 시전 무게 = 15 + 트리거 슬롯 3")
	_expect(is_equal_approx(c["cooldown"], 1.2), "가벼운 주문은 형태 기본 쿨다운 그대로")
	var sub: Dictionary = c["triggered_spells"][0]
	_expect(sub["proj_count"] == 3 and sub["form"] == F.ORB and sub["trigger_event"] == "kill",
		"sub_recipe 없으면 부모 원소/형태 + 오른쪽 변형자로 하위 주문 생성")

	# 하위 주문 안의 트리거 → 주문 트리
	var c2 := SpellCompiler.compile({
		"elements": [E.FIRE], "form": F.ARROW,
		"modifiers": [{"id": "on_hit", "kind": K.TRIGGER, "sub_recipe": {
			"elements": [E.ICE], "form": F.ORB,
			"modifiers": [{"id": "on_expire", "kind": K.TRIGGER, "sub_recipe": {"elements": [E.WIND], "form": F.WAVE}}]
		}}]
	})
	_expect(c2["triggered_spells"][0]["triggered_spells"][0]["form"] == F.WAVE, "중첩 트리거 2단 컴파일")

	# 하위 레시피가 다르면 cache_key도 달라야 한다
	var a := SpellCompiler.compile({"elements": [E.FIRE], "form": F.ARROW, "modifiers": [
		{"id": "on_hit", "kind": K.TRIGGER, "sub_recipe": {"elements": [E.ICE], "form": F.ORB}}]})
	var b := SpellCompiler.compile({"elements": [E.FIRE], "form": F.ARROW, "modifiers": [
		{"id": "on_hit", "kind": K.TRIGGER, "sub_recipe": {"elements": [E.FIRE], "form": F.ZONE}}]})
	_expect(a["cache_key"] != b["cache_key"], "하위 레시피가 다르면 cache_key 다름")

	# 순환 참조 레시피도 스택 오버플로 없이 종료
	var loop_recipe := {"elements": [E.FIRE], "form": F.ARROW, "modifiers": []}
	loop_recipe["modifiers"].append({"id": "on_hit", "kind": K.TRIGGER, "sub_recipe": loop_recipe})
	var lc := SpellCompiler.compile(loop_recipe)
	var d := 0
	var node := lc
	while not node["triggered_spells"].is_empty():
		node = node["triggered_spells"][0]
		d += 1
	_expect(d == SpellCompiler.MAX_TRIGGER_DEPTH and node["risk_tags"].has("TRIGGER_DEPTH_LIMIT"),
		"순환 트리거 → 깊이 %d에서 안전 정지" % SpellCompiler.MAX_TRIGGER_DEPTH)

func _check_elements_and_reactions() -> void:
	var cases := [
		[[E.FIRE, E.ICE], "STEAM"], [[E.ICE, E.FIRE], "STEAM"],
		[[E.FIRE, E.WIND], "FIRESTORM"], [[E.EARTH, E.FIRE], "LAVA"],
		[[E.LIGHTNING, E.WIND], "THUNDERCLOUD"], [[E.FIRE, E.LIGHTNING], "PLASMA"],
		[[E.SHADOW, E.ICE], "EROSION"], [[E.ICE, E.WIND], "NONE"],
		[[E.FIRE, E.FIRE], "NONE"],
	]
	for cs in cases:
		var c := SpellCompiler.compile({"elements": cs[0], "form": F.ARROW})
		_expect(c["reaction"] == cs[1], "반응 %s → %s" % [str(cs[0]), cs[1]])
	var dup := SpellCompiler.compile({"elements": [E.FIRE, E.FIRE], "form": F.ARROW})
	_expect(dup["elements"].size() == 1 and is_equal_approx(dup["damage_per_hit"], 10.0),
		"중복 원소는 1개로 합침 (60% 감쇠 없음)")
	var three := SpellCompiler.compile({"elements": [E.FIRE, E.ICE, E.WIND], "form": F.ARROW})
	_expect(three["elements"].size() == 2, "원소 3개 이상은 앞 2개만 사용")

func _check_bad_input() -> void:
	var c := SpellCompiler.compile({})
	_expect(c["form"] == F.ARROW and c["elements"] == [E.SHADOW], "빈 레시피 → 그림자 화살")
	c = SpellCompiler.compile({"elements": [], "form": 99, "modifiers": ["junk", 3]})
	_expect(c["form"] == F.ARROW and c["elements"] == [E.SHADOW] and is_equal_approx(c["cast_weight"], 5.0),
		"잘못된 형태/빈 원소/비정상 변형자 무시")
	var src := [E.FIRE]
	c = SpellCompiler.compile({"elements": src, "form": F.ARROW})
	c["elements"].append(E.ICE)
	_expect(src.size() == 1, "결과의 elements를 수정해도 원본 레시피 불변")

func _check_generator(compiled: Dictionary) -> void:
	PixelEffectGenerator.clear_cache()
	var t16 := PixelEffectGenerator.get_or_bake(compiled, 16)
	var t32 := PixelEffectGenerator.get_or_bake(compiled, 32)
	_expect(t16.get_size() == Vector2(16, 16) and t32.get_size() == Vector2(32, 32), "16/32 크기별 별도 베이크")
	_expect(PixelEffectGenerator.cache_size() == 2, "캐시 엔트리 2개")
	_expect(PixelEffectGenerator.get_or_bake(compiled, 32) == t32, "같은 키 재요청 시 캐시 적중")

	for form in SpellCompiler.Form.values():
		var c := SpellCompiler.compile({"elements": [E.FIRE], "form": form})
		var img := PixelEffectGenerator.get_or_bake(c, 16).get_image()
		var opaque := 0
		for y in 16:
			for x in 16:
				if img.get_pixel(x, y).a > 0.0:
					opaque += 1
		_expect(opaque > 8, "형태 %s 텍스처에 픽셀 존재 (%d px)" % [SpellCompiler.Form.keys()[form], opaque])

	# 공식으로 그리는 형태는 32px이 16px의 약 4배 면적 (화살·구체는 시트를 쓰므로 파동으로 확인)
	var wave := SpellCompiler.compile({"elements": [E.ICE], "form": F.WAVE})
	var a16 := _count_opaque(PixelEffectGenerator.get_or_bake(wave, 16).get_image())
	var a32 := _count_opaque(PixelEffectGenerator.get_or_bake(wave, 32).get_image())
	_expect(a32 > a16 * 3, "32px 파동이 크기에 비례해 확대 (%d → %d px)" % [a16, a32])
	_check_shots()
	_check_areas()

	# cache_key 없는 딕셔너리 두 개가 같은 텍스처를 공유하지 않아야 함
	var ka := PixelEffectGenerator.get_or_bake({"form": F.ARROW, "elements": [E.FIRE]})
	var kb := PixelEffectGenerator.get_or_bake({"form": F.ORB, "elements": [E.ICE]})
	_expect(ka != kb, "cache_key 없는 입력끼리 텍스처 충돌 없음")
	var kc := PixelEffectGenerator.get_or_bake({"form": F.ORB, "elements": [], "cache_key": "empty"})
	_expect(kc != null, "빈 원소 배열도 그림자 팔레트로 베이크")
	var kd := PixelEffectGenerator.get_or_bake(compiled, 1000)
	_expect(kd.get_size() == Vector2(PixelEffectGenerator.MAX_SIZE, PixelEffectGenerator.MAX_SIZE), "크기 상한 클램프")

# 시트 투사체: 원소 6종 모두 두 장이 비어 있지 않고 서로 다르며, 화살 촉은 오른쪽(진행 방향)을 향한다
func _check_shots() -> void:
	for form in [F.ARROW, F.ORB]:
		for e in E.values():
			var img := PixelEffectGenerator.get_shot(SpellCompiler.compile({"elements": [e], "form": form})).get_image()
			var w := img.get_width() / PixelEffectGenerator.SHOT_FRAMES
			var f0 := img.get_region(Rect2i(0, 0, w, img.get_height()))
			var f1 := img.get_region(Rect2i(w, 0, w, img.get_height()))
			_expect(_count_opaque(f0) > 30 and _count_opaque(f1) > 30 and f0.get_data() != f1.get_data(),
				"투사체 시트 %s/%s 두 장" % [E.keys()[e], F.keys()[form]])
	var ice := PixelEffectGenerator.get_shot(SpellCompiler.compile({"elements": [E.ICE], "form": F.ARROW})).get_image()
	var cell := ice.get_region(Rect2i(0, 0, ice.get_width() / 2, ice.get_height())).get_used_rect()
	var tip := _count_opaque(ice.get_region(Rect2i(cell.end.x - 3, 0, 3, ice.get_height())))
	_expect(tip <= 3, "화살 촉이 오른쪽에서 뾰족함 (끝 3칸 %d px)" % tip)
	var mono := PixelEffectGenerator.get_shot(SpellCompiler.compile({"elements": [E.FIRE], "form": F.ARROW}))
	var dual := PixelEffectGenerator.get_shot(SpellCompiler.compile({"elements": [E.FIRE, E.ICE], "form": F.ARROW}))
	_expect(mono.get_image().get_data() != dual.get_image().get_data(), "이중 원소는 꼬리 색이 다름")
	for form in [F.ARROW, F.ORB, F.SUMMON, F.ZONE, F.WAVE]:
		var looks := {}
		for rank: int in [0, SpellCompiler.EVOLVE_STARS[0], SpellCompiler.EVOLVE_STARS[1]]:
			var c := SpellCompiler.compile({"elements": [E.FIRE], "form": form, "el_rank": rank})
			looks[hash(PixelEffectGenerator.get_or_bake(c, 32).get_image().get_data())] = true
		_expect(looks.size() == 3, "진화 0·1·2단계 외곽선이 서로 다름 (%s)" % F.keys()[form])
	var wave1 := PixelEffectGenerator.get_or_bake(SpellCompiler.compile({"elements": [E.FIRE], "form": F.WAVE}), 32)
	var wave2 := PixelEffectGenerator.get_or_bake(SpellCompiler.compile({"elements": [E.FIRE, E.ICE], "form": F.WAVE}), 32)
	_expect(wave1.get_image().get_data() != wave2.get_image().get_data(), "이중 원소 파동 아이콘은 둘째 원소가 보임")

# 장판·오라는 실제 반경 크기로 굽고, 오라는 안쪽이 거의 비어 있다. 정령은 원소마다 두 장.
func _check_areas() -> void:
	var fills: Array[float] = []
	for form in [F.ZONE, F.AURA]:
		var c := SpellCompiler.compile({"elements": [E.FIRE], "form": form})
		var img := PixelEffectGenerator.get_area(c).get_image()
		var want := (PixelEffectGenerator.area_radius(c["radius"]) + PixelEffectGenerator.AREA_PAD) * 2
		_expect(img.get_height() == want and img.get_width() == want * 2, "%s 그림이 판정 반경 크기 (%d px)" % [F.keys()[form], want])
		var solid := 0
		for y in range(want / 2 - 20, want / 2 + 20):
			for x in range(want / 2 - 20, want / 2 + 20):
				if img.get_pixel(x, y).a > 0.5:
					solid += 1
		fills.append(solid / 1600.0)
	_expect(fills[1] < 0.02 and fills[0] > fills[1], "오라 가운데가 비어 캐릭터를 가리지 않음 (장판 %.2f, 오라 %.2f)" % [fills[0], fills[1]])
	var big := PixelEffectGenerator.get_area({"form": F.ZONE, "elements": [E.ICE], "radius": 400.0})
	_expect(big.get_height() == (PixelEffectGenerator.AREA_MAX_R + PixelEffectGenerator.AREA_PAD) * 2, "아주 큰 장판은 상한 크기로 굽는다")
	for e in E.values():
		var sp := PixelEffectGenerator.get_spirit({"form": F.SUMMON, "elements": [e]}).get_image()
		var w := sp.get_width() / 2
		_expect(_count_opaque(sp) > 120 and sp.get_region(Rect2i(0, 0, w, w)).get_data() != sp.get_region(Rect2i(w, 0, w, w)).get_data(), "정령 %s 두 장" % E.keys()[e])

func _count_opaque(img: Image) -> int:
	var n := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.0:
				n += 1
	return n
