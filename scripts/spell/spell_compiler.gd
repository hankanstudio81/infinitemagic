# spell_compiler.gd
# UI/씬과 완전히 분리된 순수 주문 조합 계산기 (Godot 4.x GDScript)
#
# 계산 순서 (기획서 '조합 규칙'):
#   1) 형태(Form)가 기본 수치(피해/시전 무게/쿨다운/범위/지속)를 정한다.
#   2) 원소(1~2개). 2개면 각각 60% 위력 + 원소 반응.
#   3) 변형자를 왼쪽부터 적용. 수치·궤적·대가 = 덧셈, 횟수 = 곱셈(비용도 곱함).
#   4) 트리거는 "오른쪽 슬롯 전체"를 하위 주문으로 묶어 재귀 컴파일한다.
#   5) 시전 무게 = (형태 기본 + 변형자당 3 + 숙련 ★당 2) × 횟수 변형자 배수.
#      쿨다운 = max(형태 기본, 무게 / 60초당), 무게로 늘어나는 쿨다운은 최대 5초. 마나는 없다.
#   6) 숙련(선택): recipe의 el_rank / form_rank (없으면 0 → 기존 결과·cache_key 그대로).
#      ★ = el_rank + form_rank (최대 5). ★3 진화 1단계(피해 +20%), ★5 진화 2단계(처치 시 원소 고유 주문 발동).
class_name SpellCompiler
extends RefCounted

enum Element { FIRE, ICE, LIGHTNING, EARTH, WIND, SHADOW }
enum Form { ARROW, ORB, WAVE, ZONE, SUMMON, AURA }
enum ModKind { STAT, COUNT, PATH, TRIGGER, COST }

const MAX_ELEMENTS := 2
const OVERLOAD_HIT_THRESHOLD := 18.0
# 기획상 트리거 깊이 제한은 없지만, 순환 참조(레시피가 자기 자신을 품는 경우)로
# 스택이 터지는 것만 막는 기술적 안전장치.
const MAX_TRIGGER_DEPTH := 16

const FORM_BASE := {
	Form.ARROW:  {"damage": 10.0, "weight": 5.0,  "cooldown": 0.3, "radius": 8.0,  "duration": 1.2, "speed": 260.0},
	Form.ORB:    {"damage": 25.0, "weight": 15.0, "cooldown": 1.2, "radius": 24.0, "duration": 2.0, "speed": 120.0},
	Form.WAVE:   {"damage": 18.0, "weight": 10.0, "cooldown": 0.8, "radius": 40.0, "duration": 0.25, "speed": 0.0},
	Form.ZONE:   {"damage": 6.0,  "weight": 20.0, "cooldown": 3.0, "radius": 48.0, "duration": 4.0, "speed": 0.0},
	Form.SUMMON: {"damage": 5.0,  "weight": 30.0, "cooldown": 8.0, "radius": 16.0, "duration": 6.0, "speed": 0.0},
	Form.AURA:   {"damage": 4.0,  "weight": 25.0, "cooldown": 6.0, "radius": 56.0, "duration": 5.0, "speed": 0.0},
}

# 키는 원소 이름 알파벳 정렬 후 "A+B".
const REACTIONS := {
	"FIRE+ICE": "STEAM",
	"ICE+LIGHTNING": "SHATTER",
	"FIRE+WIND": "FIRESTORM",
	"EARTH+FIRE": "LAVA",
	"LIGHTNING+WIND": "THUNDERCLOUD",
	"FIRE+LIGHTNING": "PLASMA", # 프로토타입용 임시 반응 (기획서 '프로토타입 범위')
}

const TRIGGER_EVENTS := {"on_hit": "hit", "on_kill": "kill", "on_expire": "expire", "periodic": "periodic"}

# ---- 숙련 / 진화
const MAX_STAR := 5
const EVOLVE_STARS := [3, 5]
const EL_RANK_DAMAGE := 0.12       # 원소 숙련 1당 피해 +12%, 상태이상 위력 +25%
const EL_RANK_STATUS := 0.25
const EVO1_DAMAGE := 0.2
const STAR_WEIGHT := 2.0
# 카드를 많이 붙인 주문일수록 쿨다운이 길어진다 (조합의 대가)
const WEIGHT_PER_SEC := 60.0
const MAX_WEIGHT_COOLDOWN := 5.0
# 형태 숙련 1당: 피해/크기/속도/지속 증가율, proj_every = 숙련 N마다 투사체·소환 +1
const FORM_MASTERY := {
	Form.ARROW:  {"dmg": 0.05, "size": 0.0,  "speed": 0.10, "dur": 0.0,  "proj_every": 2},
	Form.ORB:    {"dmg": 0.08, "size": 0.15, "speed": 0.0,  "dur": 0.0,  "proj_every": 0},
	Form.WAVE:   {"dmg": 0.08, "size": 0.15, "speed": 0.0,  "dur": 0.0,  "proj_every": 0},
	Form.ZONE:   {"dmg": 0.05, "size": 0.08, "speed": 0.0,  "dur": 0.15, "proj_every": 0},
	Form.SUMMON: {"dmg": 0.05, "size": 0.0,  "speed": 0.0,  "dur": 0.10, "proj_every": 2},
	Form.AURA:   {"dmg": 0.08, "size": 0.12, "speed": 0.0,  "dur": 0.0,  "proj_every": 0},
}
# 진화 2단계: 주 원소별 '처치 시' 고유 주문 (불=불길 장판, 얼음=서리 파동, 번개=번개 화살 3발, 땅=바위 구체, 바람=돌풍 파동, 그림자=유도 화살 3발)
const EVOLVE_SIG := {
	Element.FIRE: Form.ZONE, Element.ICE: Form.WAVE, Element.LIGHTNING: Form.ARROW,
	Element.EARTH: Form.ORB, Element.WIND: Form.WAVE, Element.SHADOW: Form.ARROW,
}

# 주문 특성: 형태·원소·변형자에서 도출 (몬스터 특성과의 상성, UI 표시에 사용. cache_key에는 영향 없음)
const FORM_TRAITS := {
	Form.ARROW: ["PROJECTILE"], Form.ORB: ["PROJECTILE", "AREA"], Form.WAVE: ["AREA", "INSTANT"],
	Form.ZONE: ["AREA", "DOT"], Form.SUMMON: ["SUMMON"], Form.AURA: ["AREA", "DOT"],
}
const ELEMENT_TRAITS := {
	Element.FIRE: "BURN", Element.ICE: "CONTROL", Element.LIGHTNING: "CHAIN",
	Element.EARTH: "KNOCKBACK", Element.WIND: "KNOCKBACK", Element.SHADOW: "LIFESTEAL",
}

static func _traits(form: int, elements: Array, proj: float, casts: float, pierce: int, bounce: int, homing: float, has_trigger: bool) -> Array[String]:
	var out: Array[String] = []
	out.append_array(FORM_TRAITS[form])
	for e in elements:
		var t: String = ELEMENT_TRAITS.get(int(e), "")
		if t != "" and not out.has(t):
			out.append(t)
	if proj > 1.0:
		out.append("MULTI")
	if casts > 1.0:
		out.append("ECHO")
	if pierce > 0:
		out.append("PIERCE")
	if bounce > 0:
		out.append("BOUNCE")
	if homing > 0.0:
		out.append("HOMING")
	if has_trigger:
		out.append("TRIGGER")
	return out

static func star_of(recipe: Dictionary) -> int:
	return mini(int(recipe.get("el_rank", 0)) + int(recipe.get("form_rank", 0)), MAX_STAR)

static func evolution_of(star: int) -> int:
	return 2 if star >= EVOLVE_STARS[1] else (1 if star >= EVOLVE_STARS[0] else 0)

static func evolve_sub_recipe(element: int) -> Dictionary:
	var f: int = EVOLVE_SIG.get(element, Form.ARROW)
	var mods: Array = []
	if f == Form.ARROW:
		mods.append({"id": "split", "kind": ModKind.COUNT, "mult_proj": 3.0, "weight": 3.0})
		if element == Element.SHADOW:
			mods.append({"id": "homing", "kind": ModKind.PATH, "add_homing": 1.0, "weight": 3.0})
	return {"elements": [element], "form": f, "modifiers": mods}

# 레시피 예시(Dictionary):
# {
#   "elements": [Element.FIRE, Element.ICE],
#   "form": Form.ORB,
#   "modifiers": [
#     {"id": "split", "kind": ModKind.COUNT, "mult_proj": 3.0, "weight": 3.0},
#     {"id": "power", "kind": ModKind.STAT, "add_damage_pct": 0.4, "weight": 3.0},
#     {"id": "pierce", "kind": ModKind.PATH, "add_pierce": 1, "weight": 3.0},
#     {"id": "on_hit", "kind": ModKind.TRIGGER, "sub_recipe": {...}, "weight": 3.0}
#   ]
# }
static func compile(recipe: Dictionary) -> Dictionary:
	return _compile(recipe, 0)

static func _compile(recipe: Dictionary, depth: int) -> Dictionary:
	var form: int = int(recipe.get("form", Form.ARROW))
	if not FORM_BASE.has(form):
		form = Form.ARROW
	var elements := _sanitize_elements(recipe.get("elements", []))
	var modifiers: Array = recipe.get("modifiers", [])

	var base: Dictionary = FORM_BASE[form]
	var damage_mult_add := 0.0
	var size_mult_add := 0.0
	var speed_mult_add := 0.0
	var duration_mult_add := 0.0
	var proj_count := 1.0
	var cast_count := 1.0
	var cost_mult := 1.0
	var flat_weight_add := 0.0
	var pierce := 0
	var bounce := 0
	var homing := 0.0
	var path_tags: Array[String] = []
	var risk_tags: Array[String] = []
	var triggered_spells: Array[Dictionary] = []

	for i in range(modifiers.size()):
		var mod = modifiers[i]
		if typeof(mod) != TYPE_DICTIONARY:
			continue
		var kind: int = int(mod.get("kind", ModKind.STAT))
		flat_weight_add += float(mod.get("weight", 3.0))

		match kind:
			ModKind.STAT:
				damage_mult_add += float(mod.get("add_damage_pct", 0.0))
				size_mult_add += float(mod.get("add_size_pct", 0.0))
				speed_mult_add += float(mod.get("add_speed_pct", 0.0))
				duration_mult_add += float(mod.get("add_duration_pct", 0.0))
			ModKind.COUNT:
				# 0 이하 배수는 주문을 "사라지게" 만들기만 하므로 1로 취급한다.
				var mp := maxf(1.0, float(mod.get("mult_proj", 1.0)))
				var mc := maxf(1.0, float(mod.get("mult_cast", 1.0)))
				proj_count *= mp
				cast_count *= mc
				cost_mult *= (mp * mc)
			ModKind.PATH:
				# 궤적 변형자는 덧셈 (관통 1 + 관통 1 = 관통 2)
				pierce += int(mod.get("add_pierce", 0))
				bounce += int(mod.get("add_bounce", 0))
				homing += float(mod.get("add_homing", 0.0))
				var pid := str(mod.get("id", "path"))
				if not path_tags.has(pid):
					path_tags.append(pid)
			ModKind.TRIGGER:
				# 트리거 = 오른쪽 슬롯 전체를 하위 주문으로 묶는다.
				var trailing := modifiers.slice(i + 1)
				var trig_id := str(mod.get("id", "trigger"))
				if depth >= MAX_TRIGGER_DEPTH:
					if not risk_tags.has("TRIGGER_DEPTH_LIMIT"):
						risk_tags.append("TRIGGER_DEPTH_LIMIT")
				else:
					var sub_src: Dictionary
					if mod.has("sub_recipe") and typeof(mod["sub_recipe"]) == TYPE_DICTIONARY:
						sub_src = (mod["sub_recipe"] as Dictionary).duplicate()
						var sub_mods: Array = (sub_src.get("modifiers", []) as Array).duplicate()
						sub_mods.append_array(trailing)
						sub_src["modifiers"] = sub_mods
					else:
						# sub_recipe가 없으면 부모의 원소/형태 + 오른쪽 변형자로 하위 주문 구성
						sub_src = {"elements": elements, "form": form, "modifiers": trailing}
					var sub := _compile(sub_src, depth + 1)
					sub["trigger_id"] = trig_id
					sub["trigger_event"] = str(mod.get("event", TRIGGER_EVENTS.get(trig_id, "hit")))
					triggered_spells.append(sub)
				break # 오른쪽 슬롯은 모두 하위 주문 소속
			ModKind.COST:
				var cid := str(mod.get("id", ""))
				if cid == "blood_pact":
					damage_mult_add += 1.0 # 피해 ×2 (대가는 덧셈 중첩)
					if not risk_tags.has("SELF_HP_COST"):
						risk_tags.append("SELF_HP_COST")
				elif cid == "reverse":
					if not risk_tags.has("SELF_HIT_RISK"):
						risk_tags.append("SELF_HIT_RISK")

	# 숙련 (형태 기본값 위에 덧셈, 투사체 수는 기본 1발에 더해 횟수 배수와 곱)
	var el_rank := clampi(int(recipe.get("el_rank", 0)), 0, MAX_STAR)
	var form_rank := clampi(int(recipe.get("form_rank", 0)), 0, MAX_STAR)
	var star := mini(el_rank + form_rank, MAX_STAR)
	var evolution := evolution_of(star)
	if star > 0:
		var fm: Dictionary = FORM_MASTERY[form]
		damage_mult_add += EL_RANK_DAMAGE * el_rank + float(fm["dmg"]) * form_rank + (EVO1_DAMAGE if evolution >= 1 else 0.0)
		size_mult_add += float(fm["size"]) * form_rank
		speed_mult_add += float(fm["speed"]) * form_rank
		duration_mult_add += float(fm["dur"]) * form_rank
		if int(fm["proj_every"]) > 0:
			proj_count *= 1.0 + float(form_rank / int(fm["proj_every"]))
		flat_weight_add += STAR_WEIGHT * star
		if evolution >= 2 and depth < MAX_TRIGGER_DEPTH:
			var evo := _compile(evolve_sub_recipe(int(elements[0])), depth + 1)
			evo["trigger_id"] = "evolve"
			evo["trigger_event"] = "kill"
			triggered_spells.append(evo)

	var element_weight := 0.6 if elements.size() >= 2 else 1.0
	var final_damage := float(base["damage"]) * maxf(0.0, 1.0 + damage_mult_add) * element_weight * float(elements.size())
	var final_radius := float(base["radius"]) * maxf(0.1, 1.0 + size_mult_add)
	var final_weight := (float(base["weight"]) + flat_weight_add) * cost_mult
	var total_hits := proj_count * cast_count

	# 트리거 하위 주문까지 포함한 1회 시전당 예상 효과 수 (과부하 판정용)
	var sub_effects := 0.0
	for s in triggered_spells:
		sub_effects += float(s["effects_per_cast"])
	var effects_per_cast := total_hits * (1.0 + sub_effects)

	if effects_per_cast >= OVERLOAD_HIT_THRESHOLD:
		risk_tags.append("OVERLOAD_RISK")

	var reaction := _detect_reaction(elements)
	var cache_key := _make_cache_key(form, elements, modifiers)
	if el_rank > 0 or form_rank > 0:
		cache_key += "|R%d,%d" % [el_rank, form_rank]

	return {
		"cache_key": cache_key,
		"form": form,
		"elements": elements,
		"reaction": reaction,
		"damage_per_hit": snapped(final_damage, 0.1),
		"proj_count": int(proj_count),
		"cast_count": int(cast_count),
		"total_burst_damage": snapped(final_damage * total_hits, 0.1),
		"effects_per_cast": snapped(effects_per_cast, 0.1),
		"radius": snapped(final_radius, 0.1),
		"speed": snapped(float(base["speed"]) * maxf(0.1, 1.0 + speed_mult_add), 0.1),
		"speed_mult": snapped(1.0 + speed_mult_add, 0.01),
		"duration": snapped(float(base["duration"]) * maxf(0.1, 1.0 + duration_mult_add), 0.01),
		"cooldown": snapped(maxf(float(base["cooldown"]), minf(final_weight / WEIGHT_PER_SEC, MAX_WEIGHT_COOLDOWN)), 0.01),
		"cast_weight": snapped(final_weight, 0.1),
		"pierce": pierce,
		"bounce": bounce,
		"homing": snapped(homing, 0.01),
		"path_tags": path_tags,
		"risk_tags": risk_tags,
		"triggered_spells": triggered_spells,
		"el_rank": el_rank,
		"form_rank": form_rank,
		"star": star,
		"evolution": evolution,
		"status_power": snapped(1.0 + EL_RANK_STATUS * el_rank, 0.01),
		"traits": _traits(form, elements, proj_count, cast_count, pierce, bounce, homing, not triggered_spells.is_empty()),
	}

# 유효한 원소만, 중복 제거, 최대 2개. 비어 있으면 그림자(주인공 상징 원소).
static func _sanitize_elements(raw) -> Array:
	var out: Array = []
	if typeof(raw) == TYPE_ARRAY:
		for e in raw:
			var v := int(e)
			if v >= 0 and v < Element.size() and not out.has(v):
				out.append(v)
			if out.size() >= MAX_ELEMENTS:
				break
	if out.is_empty():
		out.append(Element.SHADOW)
	return out

static func _detect_reaction(elements: Array) -> String:
	if elements.size() < 2:
		return "NONE"
	if elements.has(Element.SHADOW):
		return "EROSION"
	var names: Array[String] = []
	for e in elements:
		names.append(Element.keys()[e])
	names.sort()
	var key := "%s+%s" % [names[0], names[1]]
	return REACTIONS.get(key, "NONE")

# 원소 순서는 유지(주/보조 팔레트가 다르므로), 트리거 하위 레시피도 키에 포함한다.
static func _make_cache_key(form: int, elements: Array, modifiers: Array) -> String:
	var e_str := ""
	for e in elements:
		e_str += str(e) + ","
	return "F%d|E%s|M%s" % [form, e_str, _mods_key(modifiers, 0)]

static func _mods_key(modifiers: Array, depth: int) -> String:
	var m_str := ""
	for m in modifiers:
		if typeof(m) != TYPE_DICTIONARY:
			continue
		m_str += str(m.get("id", "x"))
		if depth < MAX_TRIGGER_DEPTH and m.has("sub_recipe") and typeof(m["sub_recipe"]) == TYPE_DICTIONARY:
			var sr: Dictionary = m["sub_recipe"]
			var se := ""
			for e in sr.get("elements", []):
				se += str(e) + ","
			m_str += "{F%s|E%s|M%s}" % [str(sr.get("form", Form.ARROW)), se, _mods_key(sr.get("modifiers", []), depth + 1)]
		m_str += ","
	return m_str
