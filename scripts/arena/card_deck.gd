# card_deck.gd
# 레벨업 '미니 조합 작업대'의 순수 로직 (UI·씬과 분리 → 헤드리스 테스트에서 시드 고정으로 검증).
#
#   1) 재료 카드 뽑기: 원소 / 형태 / 변형자 / 트리거 카드 3~5장 (보유 주문과의 시너지 가중치)
#   2) 합성(compose): 대상(기존 슬롯 또는 새 슬롯) + 고른 카드 1~3장 → 새 레시피
#   3) 미리보기: SpellCompiler로 즉시 재계산 → 자동 이름, 피해/횟수, 시전 간격, 반응, 위험 태그
#
# 합성 규칙 (SpellCompiler 규칙 그대로 사용)
#   새 슬롯   : 형태 카드 정확히 1장 + 원소 카드 1~2장 필수, 나머지는 변형자/트리거
#   기존 슬롯 : 형태 카드 → 형태 교체(덮어쓰기)
#               원소 카드 1장 → 단일 원소면 추가(이중 원소·반응), 이중 원소면 보조 원소 교체
#               원소 카드 2장 → 원소를 두 장으로 통째로 교체
#               변형자 → 첫 트리거 '왼쪽'에 끼움 (부모 주문이 받는다)
#               트리거 → 맨 끝에 붙임. 이미 트리거가 있으면 규칙대로 그 하위 주문 안에 중첩(NESTED)
#   결과가 원래 주문과 같으면(효과 없음) 확정 불가.
class_name CardDeck
extends RefCounted

const E := SpellCompiler.Element
const F := SpellCompiler.Form
const K := SpellCompiler.ModKind

const MAX_SLOTS := 4
const MAX_PICKS := 3     # 레벨업당 합성에 쓸 수 있는 카드 수 (1~3장 자유)
const MAX_MODS := 8      # 한 주문(하위 포함)의 변형자 수 상한: 조합·텍스처 키 폭주 방지
const MAX_TRIGGERS := 2
const SLOW_CAST_SEC := 2.0 # 시전 간격이 이보다 길면 합성 화면에 '느린 시전' 경고

# 게임 내 표시 문구 (한글). 웹에서도 보이도록 UiFont가 한글 폰트를 잡아 준다.
const ELEMENT_NAMES := ["화염", "얼음", "번개", "대지", "바람", "그림자"]
const FORM_NAMES := ["화살", "구체", "파동", "장판", "소환수", "오라"]
# 자동 이름용 단어
const ELEMENT_ADJ := ["불타는", "서리", "뇌전", "바위", "질풍", "어둠"]
const REACTION_NAMES := {"STEAM": "증기", "SHATTER": "파쇄", "FIRESTORM": "화염폭풍", "LAVA": "용암",
	"THUNDERCLOUD": "뇌운", "PLASMA": "플라즈마", "EROSION": "침식"}
const FORM_NOUN := ["화살", "구체", "파동", "장판", "정령", "오라"]
const TRIGGER_SUFFIX := {"on_hit": "· 파편", "on_kill": "· 연쇄", "on_expire": "· 잔향", "periodic": "· 맥동"}
const TAG_NAMES := {"OVERLOAD_RISK": "과부하 위험", "SELF_HP_COST": "체력 소모", "SELF_HIT_RISK": "자해 위험",
	"SLOW_CAST": "느린 시전", "DEAD_MODS": "효과 없는 변형자",
	"STAR_UP": "숙련 상승", "EVOLVED": "진화!", "RANK_RESET": "숙련 초기화", "TRIGGER_DEPTH_LIMIT": "트리거 깊이 제한", "NESTED": "중첩 트리거"}

const ELEMENT_DESC := ["화상 지속 피해", "둔화, 3번 맞으면 빙결", "치명타, 옆 적에 연쇄", "넉백", "강하게 밀쳐냄", "저주, 처치 시 흡혈"]
const FORM_DESC := ["빠른 투사체", "닿으면 폭발", "전방 부채꼴 즉발", "바닥 지속 피해", "주위를 도는 정령", "내 주변 지속 피해"]
const MOD_INFO := {
	"split":      ["분열", "투사체 x3"],
	"echo":       ["메아리", "0.4초 뒤 한 번 더 시전"],
	"power":      ["강화", "피해 +40%"],
	"enlarge":    ["확대", "크기 +40%"],
	"haste":      ["가속", "속도 +40%"],
	"extend":     ["연장", "지속시간 +40%"],
	"pierce":     ["관통", "적 1명 더 관통"],
	"bounce":     ["튕김", "다음 적에게 튕김 +1"],
	"homing":     ["유도", "적을 따라감"],
	"blood_pact": ["피의 계약", "피해 x2, 체력으로 대가"],
}
const TRIGGER_INFO := {
	"on_hit":    ["적중 시", "맞힐 때마다 작은 주문 발동"],
	"on_kill":   ["처치 시", "처치할 때마다 작은 주문 발동"],
	"on_expire": ["소멸 시", "끝날 때 작은 주문 발동"],
	"periodic":  ["매초", "1초마다 작은 주문 발동"],
}

const PATH_MODS := ["haste", "pierce", "bounce", "homing"]
const MAX_STAR := SpellCompiler.MAX_STAR
const EVOLVE_PREFIX := ["", "각성한", "전설의"]
const EVOLVE_DESC := ["", "진화 1단계: 피해 +20%%, 외곽선", "진화 2단계: 처치 시 %s 발동, 금빛 외곽선"]
# 분해 / 다시 뽑기
const SHARD_PER_CARD := 1
const SHARD_SKIP := 1
const REROLL_COST := 2

static func stars_text(star: int) -> String:
	return "★".repeat(star) if star > 0 else ""
static var PROJECTILE_FORMS: Array = [F.ARROW, F.ORB]

# 주문 특성 표시 이름 (SpellCompiler가 도출한 traits)
const TRAIT_NAMES := {"PROJECTILE": "투사체", "AREA": "범위", "INSTANT": "즉발", "DOT": "지속 피해", "SUMMON": "소환",
	"BURN": "화상", "CONTROL": "제어", "CHAIN": "연쇄", "KNOCKBACK": "넉백", "LIFESTEAL": "흡혈",
	"MULTI": "다중", "ECHO": "연속 시전", "PIERCE": "관통", "BOUNCE": "튕김", "HOMING": "유도", "TRIGGER": "트리거"}

static func trait_text(sp: Dictionary) -> String:
	var parts: Array[String] = []
	for t in sp.get("traits", []):
		parts.append(TRAIT_NAMES.get(t, t))
	return "·".join(parts)

static func reaction_name(r: String) -> String:
	return REACTION_NAMES.get(r, r)

static func tag_name(t: String) -> String:
	if t.ends_with("(kept)"):
		return reaction_name(t.trim_suffix("(kept)")) + "(유지)"
	return TAG_NAMES.get(t, reaction_name(t))
const MOD_WEIGHT := {
	"split": 1.0, "echo": 0.7, "power": 1.0, "enlarge": 0.7, "haste": 0.5, "extend": 0.7,
	"pierce": 0.7, "bounce": 0.6, "homing": 0.5, "blood_pact": 0.3,
}
const TRIGGER_WEIGHT := {"on_hit": 0.45, "on_kill": 0.45, "on_expire": 0.3, "periodic": 0.35}

# ---------------------------------------------------------------- 트레이 크기
# 초반(레벨 2) 3장 → 4장, 3레벨마다 5장
static func tray_size_for_level(level: int) -> int:
	if level <= 2:
		return 3
	if level % 3 == 0:
		return 5
	return 4

# ---------------------------------------------------------------- 재료 카드
static func element_card(e: int) -> Dictionary:
	return {"type": "element", "id": "el:%d" % e, "value": e, "title": ELEMENT_NAMES[e], "desc": ELEMENT_DESC[e]}

static func form_card(f: int) -> Dictionary:
	return {"type": "form", "id": "form:%d" % f, "value": f, "title": FORM_NAMES[f], "desc": FORM_DESC[f]}

static func mod_card(id: String) -> Dictionary:
	return {"type": "modifier", "id": "mod:" + id, "value": id, "title": MOD_INFO[id][0], "desc": MOD_INFO[id][1]}

static func trigger_card(id: String) -> Dictionary:
	return {"type": "trigger", "id": "trig:" + id, "value": id, "title": TRIGGER_INFO[id][0], "desc": TRIGGER_INFO[id][1]}

# 재료 후보 + 시너지 가중치
static func material_pool(recipes: Array) -> Array:
	var owned_el := {}
	var proj := false
	var long_lived := false
	var owned_forms := {}
	for r in recipes:
		for e in r["elements"]:
			owned_el[int(e)] = true
		var f := int(r["form"])
		owned_forms[f] = true
		proj = proj or f == F.ARROW or f == F.ORB
		long_lived = long_lived or f == F.ZONE or f == F.AURA or f == F.SUMMON
	var can_new := recipes.size() < MAX_SLOTS
	var out: Array = []
	for e in range(E.size()):
		var w := 1.0
		for oe in owned_el:
			if oe != e and SpellCompiler._detect_reaction([oe, e]) not in ["NONE", "EROSION"]:
				w = 2.0 # 보유 원소와 반응하는 원소
				break
		var c := element_card(e)
		c["weight"] = w
		out.append(c)
	for f in range(F.size()):
		var c := form_card(f)
		c["weight"] = (0.9 if not owned_forms.has(f) else 0.45) if can_new else 0.25
		out.append(c)
	for id in MOD_WEIGHT:
		var w: float = MOD_WEIGHT[id]
		if id in ["pierce", "bounce", "homing", "haste"] and not proj:
			w *= 0.3
		if id in ["enlarge", "extend"] and long_lived:
			w *= 1.5
		var c := mod_card(id)
		c["weight"] = w
		out.append(c)
	for id in TRIGGER_WEIGHT:
		var w: float = TRIGGER_WEIGHT[id]
		if id == "periodic" and not long_lived:
			w *= 0.4
		var c := trigger_card(id)
		c["weight"] = w
		out.append(c)
	return out

# 트레이 뽑기: 서로 다른 카드 count장. 원소 1장은 항상, 새 슬롯이 남아 있으면 형태 1장도 보장한다
# (새 주문 제작 동선이 항상 가능하도록).
static func draw_tray(recipes: Array, count: int, rng: RandomNumberGenerator) -> Array:
	var pool := material_pool(recipes)
	var out: Array = []
	var need: Array[String] = ["element"]
	if recipes.size() < MAX_SLOTS:
		need.append("form")
	for t in need:
		var sub: Array = pool.filter(func(c): return c["type"] == t)
		var pick := _weighted(sub, rng)
		out.append(pick)
		pool.erase(pick)
	while out.size() < count and not pool.is_empty():
		var pick := _weighted(pool, rng)
		out.append(pick)
		pool.erase(pick)
		# 같은 종류만 잔뜩 나오지 않게
		for c in pool:
			if c["type"] == pick["type"]:
				c["weight"] = float(c["weight"]) * 0.7
	# 보기 좋게 정렬: 형태 → 원소 → 변형자 → 트리거
	var order := {"form": 0, "element": 1, "modifier": 2, "trigger": 3}
	out.sort_custom(func(a, b): return order[a["type"]] < order[b["type"]])
	return out

static func _weighted(pool: Array, rng: RandomNumberGenerator) -> Dictionary:
	var total := 0.0
	for c in pool:
		total += float(c["weight"])
	var roll := rng.randf() * total
	for c in pool:
		roll -= float(c["weight"])
		if roll <= 0.0:
			return c
	return pool[pool.size() - 1]

# ---------------------------------------------------------------- 합성
# base: 기존 슬롯 레시피, 새 슬롯이면 {} / cards: 고른 재료 카드 (고른 순서)
# 반환: {valid, reason, recipe, after, before, name, lines, tags}
static func compose(base: Dictionary, cards: Array) -> Dictionary:
	var res := {"valid": false, "reason": "", "recipe": {}, "after": {}, "before": {}, "name": "", "lines": [], "tags": []}
	if cards.is_empty():
		res["reason"] = "카드를 1~3장 고르세요"
		return res
	if cards.size() > MAX_PICKS:
		res["reason"] = "최대 %d장까지" % MAX_PICKS
		return res
	var forms: Array = cards.filter(func(c): return c["type"] == "form")
	var els: Array = cards.filter(func(c): return c["type"] == "element")
	var mods: Array = cards.filter(func(c): return c["type"] == "modifier")
	var trigs: Array = cards.filter(func(c): return c["type"] == "trigger")
	if forms.size() > 1:
		res["reason"] = "형태 카드는 1장만 쓸 수 있어요"
		return res
	if els.size() > 2:
		res["reason"] = "원소 카드는 2장까지 쓸 수 있어요"
		return res
	var is_new := base.is_empty()
	var r: Dictionary
	if is_new:
		if forms.is_empty():
			res["reason"] = "새 주문에는 형태 카드가 필요해요"
			return res
		if els.is_empty():
			res["reason"] = "새 주문에는 원소 카드가 필요해요"
			return res
		var e_list: Array = []
		for c in els:
			e_list.append(int(c["value"]))
		r = {"elements": e_list, "form": int(forms[0]["value"]), "modifiers": []}
	else:
		r = _copy(base)
		var cur: Array = r["elements"]
		# 숙련: 이미 가진 형태/원소 카드 = ★ +1 (예전엔 '변화 없음'으로 버려지던 카드)
		if not forms.is_empty():
			var nf := int(forms[0]["value"])
			if nf == int(r["form"]):
				r["form_rank"] = int(r["form_rank"]) + 1
			else:
				r["form"] = nf
				r["form_rank"] = 0          # 형태가 바뀌면 형태 숙련 초기화
		if els.size() == 2:
			var a := int(els[0]["value"])
			var b := int(els[1]["value"])
			if cur.has(a) and cur.has(b):
				r["el_rank"] = int(r["el_rank"]) + 2
			else:
				if a != int(cur[0]):
					r["el_rank"] = 0        # 주 원소가 바뀌면 원소 숙련 초기화
				r["elements"] = [a, b]      # 원소 통째로 교체
		elif els.size() == 1:
			var e := int(els[0]["value"])
			if cur.has(e):
				r["el_rank"] = int(r["el_rank"]) + 1
			elif cur.size() == 1:
				cur.append(e)            # 이중 원소 → 반응
			else:
				cur[1] = e               # 보조 원소 덮어쓰기
		if int(r["el_rank"]) + int(r["form_rank"]) > MAX_STAR:
			res["reason"] = "숙련도는 ★%d이 최대예요 (분해해서 조각으로 바꾸세요)" % MAX_STAR
			return res
	# 이동 관련 변형자는 화살·구체(투사체)에만 효과가 있다 → 효과 없는 카드는 막는다
	if not PROJECTILE_FORMS.has(int(r["form"])):
		for c in mods:
			if PATH_MODS.has(str(c["value"])):
				res["reason"] = "%s 카드는 화살·구체에만 효과가 있어요" % c["title"]
				return res
	for c in mods:
		r = insert_modifier(r, SpellPresets.mod(str(c["value"])))
	for c in trigs:
		var tid := str(c["value"])
		r = append_trigger(r, SpellPresets.mod(tid, _sub_recipe(tid, r["elements"])))
	if count_mods(r["modifiers"]) > MAX_MODS:
		res["reason"] = "변형자가 너무 많아요 (최대 %d개)" % MAX_MODS
		return res
	if count_triggers(r["modifiers"]) > MAX_TRIGGERS:
		res["reason"] = "주문당 트리거는 최대 %d개" % MAX_TRIGGERS
		return res
	var after := SpellCompiler.compile(r)
	var before: Dictionary = {} if is_new else SpellCompiler.compile(base)
	if not is_new and after["cache_key"] == before["cache_key"]:
		res["reason"] = "변화 없음"
		return res
	res["valid"] = true
	res["recipe"] = r
	res["after"] = after
	res["before"] = before
	res["name"] = auto_name(after)
	res["lines"] = preview_lines(before, after)
	res["tags"] = preview_tags(before, after, r)
	return res

# 하위 주문: 부모 첫 원소로 만든 작은 주문 (연쇄가 잘 보이게 화살 3발 / 불·얼음·땅 처치·소멸은 장판)
static func _sub_recipe(tid: String, els: Array) -> Dictionary:
	var e := int(els[0]) if not els.is_empty() else E.SHADOW
	match tid:
		"on_expire", "on_kill":
			if e == E.FIRE or e == E.ICE or e == E.EARTH:
				return SpellPresets.recipe([e], F.ZONE)
	return SpellPresets.recipe([e], F.ARROW, ["split"])

static func insert_modifier(r: Dictionary, m: Dictionary) -> Dictionary:
	var out := _copy(r)
	var mods: Array = out["modifiers"]
	var at := mods.size()
	for k in range(mods.size()):
		if int(mods[k].get("kind", -1)) == K.TRIGGER:
			at = k
			break
	mods.insert(at, m)
	return out

static func append_trigger(r: Dictionary, m: Dictionary) -> Dictionary:
	var out := _copy(r)
	(out["modifiers"] as Array).append(m)
	return out

static func _copy(r: Dictionary) -> Dictionary:
	return {"elements": (r["elements"] as Array).duplicate(), "form": int(r["form"]),
		"modifiers": (r["modifiers"] as Array).duplicate(true),
		"el_rank": int(r.get("el_rank", 0)), "form_rank": int(r.get("form_rank", 0))}

static func count_mods(mods: Array) -> int:
	var n := 0
	for m in mods:
		n += 1
		if m.has("sub_recipe"):
			n += count_mods(m["sub_recipe"]["modifiers"])
	return n

static func count_triggers(mods: Array) -> int:
	var n := 0
	for m in mods:
		if int(m.get("kind", -1)) == K.TRIGGER:
			n += 1
			if m.has("sub_recipe"):
				n += count_triggers(m["sub_recipe"]["modifiers"])
	return n

static func count_mod(mods: Array, id: String) -> int:
	var n := 0
	for m in mods:
		if str(m.get("id", "")) == id:
			n += 1
	return n

# ---------------------------------------------------------------- 이름 / 미리보기
static func spell_name(sp: Dictionary) -> String:
	var els: Array[String] = []
	for e in sp["elements"]:
		els.append(ELEMENT_NAMES[e])
	return "+".join(els) + " " + FORM_NAMES[sp["form"]]

# 자동 생성 이름: [메아리치는] [반응 or 원소] [형태] [연사/난사] [· 트리거]
# 예) 메아리치는 플라즈마 구체 연사 · 연쇄
static func auto_name(sp: Dictionary) -> String:
	var parts: Array[String] = []
	var evo := int(sp.get("evolution", 0))
	if evo > 0:
		parts.append(EVOLVE_PREFIX[evo])
	if int(sp["cast_count"]) > 1:
		parts.append("메아리치는")
	var reaction := str(sp["reaction"])
	if REACTION_NAMES.has(reaction):
		parts.append(REACTION_NAMES[reaction])
	else:
		parts.append(ELEMENT_ADJ[int((sp["elements"] as Array)[0])])
	parts.append(FORM_NOUN[int(sp["form"])])
	if int(sp["proj_count"]) >= 9:
		parts.append("난사")
	elif int(sp["proj_count"]) > 1:
		parts.append("연사")
	for s in sp["triggered_spells"]:
		if TRIGGER_SUFFIX.has(str(s["trigger_id"])):
			parts.append(TRIGGER_SUFFIX[str(s["trigger_id"])])
			break
	return " ".join(parts)

static func trigger_label(id: String) -> String:
	if id == "evolve":
		return "진화·처치 시"
	return TRIGGER_INFO.get(id, ["?"])[0]

static func damage_per_sec(sp: Dictionary) -> float:
	return float(sp["total_burst_damage"]) / maxf(0.05, float(sp["cooldown"]))

static func preview_lines(before: Dictionary, after: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	var a_hits := int(after["proj_count"]) * int(after["cast_count"])
	var a_star := int(after.get("star", 0))
	var b_star := int(before.get("star", 0))
	if not before.is_empty() and a_star != b_star:
		lines.append("숙련 %s > %s" % [_star_short(b_star), _star_short(a_star)])
	elif a_star > 0:
		lines.append("숙련 %s" % _star_short(a_star))
	var a_evo := int(after.get("evolution", 0))
	if a_evo > int(before.get("evolution", 0)):
		lines.append(EVOLVE_DESC[a_evo] % ([] if a_evo < 2 else [spell_name(after["triggered_spells"][-1])]))
	if before.is_empty():
		lines.append("피해 %s x%d타" % [_num(after["damage_per_hit"]), a_hits])
		lines.append("%s초마다 시전" % _sec(after["cooldown"]))
	else:
		var b_hits := int(before["proj_count"]) * int(before["cast_count"])
		lines.append("피해 %s > %s   타수 x%d > x%d" % [_num(before["damage_per_hit"]), _num(after["damage_per_hit"]), b_hits, a_hits])
		if after["cooldown"] != before["cooldown"]:
			lines.append("%s초마다 > %s초마다 시전" % [_sec(before["cooldown"]), _sec(after["cooldown"])])
		else:
			lines.append("%s초마다 시전" % _sec(after["cooldown"]))
		if after["radius"] != before["radius"]:
			lines.append("크기 %s > %s" % [_num(before["radius"]), _num(after["radius"])])
		if after["speed"] != before["speed"] and float(after["speed"]) > 0.0:
			lines.append("속도 %s > %s" % [_num(before["speed"]), _num(after["speed"])])
		if after["duration"] != before["duration"]:
			lines.append("지속 %s초 > %s초" % [_num(before["duration"]), _num(after["duration"])])
	if int(after["pierce"]) > 0 or int(after["bounce"]) > 0 or float(after["homing"]) > 0.0:
		lines.append("관통 %d  튕김 %d%s" % [after["pierce"], after["bounce"], "  유도" if float(after["homing"]) > 0.0 else ""])
	for s in after["triggered_spells"]:
		lines.append("%s > %s x%d" % [trigger_label(str(s["trigger_id"])), spell_name(s), int(s["proj_count"]) * int(s["cast_count"])])
	var dps := _num(snappedf(damage_per_sec(after), 1.0))
	if not before.is_empty():
		dps = "%s > %s" % [_num(snappedf(damage_per_sec(before), 1.0)), dps]
	lines.append("시전당 효과 %s  초당 피해 %s" % [_num(after["effects_per_cast"]), dps])
	return lines

static func preview_tags(before: Dictionary, after: Dictionary, recipe: Dictionary) -> Array[String]:
	var tags: Array[String] = []
	var reaction := str(after["reaction"])
	if reaction != "NONE":
		tags.append(reaction if (before.is_empty() or str(before["reaction"]) != reaction) else reaction + "(kept)")
	for t in after["risk_tags"]:
		tags.append(str(t))
	if count_triggers(recipe["modifiers"]) > 1:
		tags.append("NESTED")
	# 카드가 많이 붙어 형태 기본보다 눈에 띄게 느려진 주문
	if float(after["cooldown"]) >= maxf(SLOW_CAST_SEC, float(SpellCompiler.FORM_BASE[int(after["form"])]["cooldown"]) * 1.5):
		tags.append("SLOW_CAST")
	if not before.is_empty():
		if int(after.get("evolution", 0)) > int(before.get("evolution", 0)):
			tags.append("EVOLVED")
		elif int(after.get("star", 0)) > int(before.get("star", 0)):
			tags.append("STAR_UP")
		if int(after.get("el_rank", 0)) < int(before.get("el_rank", 0)) or int(after.get("form_rank", 0)) < int(before.get("form_rank", 0)):
			tags.append("RANK_RESET")
	# 형태를 장판·오라 등으로 바꿔 기존 가속/관통/튕김/유도가 놀게 되면 경고
	if not PROJECTILE_FORMS.has(int(recipe["form"])):
		for m in recipe["modifiers"]:
			if PATH_MODS.has(str(m.get("id", ""))):
				tags.append("DEAD_MODS")
				break
	return tags

static func _star_short(star: int) -> String:
	return "★%d" % star

static func _sec(v) -> String:
	return "%.1f" % float(v)

static func _num(v) -> String:
	var f := float(v)
	return str(int(f)) if is_equal_approx(f, roundf(f)) else "%.1f" % f

# ---------------------------------------------------------------- 자동 선택 (autopilot 테스트용)
# 대상과 카드 조합을 몇 번 무작위로 시도해 유효한 합성을 돌려준다. 없으면 {}.
static func auto_forge(recipes: Array, tray: Array, rng: RandomNumberGenerator) -> Dictionary:
	for attempt in range(40):
		var target := rng.randi_range(0, recipes.size() if recipes.size() < MAX_SLOTS else recipes.size() - 1)
		var base: Dictionary = recipes[target] if target < recipes.size() else {}
		var picks: Array = tray.duplicate()
		picks.shuffle()
		picks = picks.slice(0, rng.randi_range(1, mini(MAX_PICKS, picks.size())))
		var res := compose(base, picks)
		if res["valid"]:
			res["target"] = target
			return res
	return {}
