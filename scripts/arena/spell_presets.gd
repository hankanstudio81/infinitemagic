# spell_presets.gd
# 프로토타입용 변형자 정의 + 시연용 주문 슬롯 구성(로드아웃).
# 레벨업 카드(다음 단계)가 붙으면 이 레시피 배열에 원소/형태/변형자를 더하는 식으로 연결된다.
class_name SpellPresets
extends RefCounted

const E := SpellCompiler.Element
const F := SpellCompiler.Form
const K := SpellCompiler.ModKind

const MODS := {
	"split":      {"kind": K.COUNT, "mult_proj": 3.0, "weight": 3.0},  # 분열 ×3
	"echo":       {"kind": K.COUNT, "mult_cast": 2.0, "weight": 3.0},  # 메아리: 0.4초 뒤 재시전
	"power":      {"kind": K.STAT, "add_damage_pct": 0.4, "weight": 3.0},
	"enlarge":    {"kind": K.STAT, "add_size_pct": 0.4, "weight": 3.0},
	"haste":      {"kind": K.STAT, "add_speed_pct": 0.4, "weight": 3.0},
	"extend":     {"kind": K.STAT, "add_duration_pct": 0.4, "weight": 3.0},
	"pierce":     {"kind": K.PATH, "add_pierce": 1, "weight": 3.0},
	"bounce":     {"kind": K.PATH, "add_bounce": 1, "weight": 3.0},
	"homing":     {"kind": K.PATH, "add_homing": 1.0, "weight": 3.0},
	"on_hit":     {"kind": K.TRIGGER, "weight": 3.0},
	"on_kill":    {"kind": K.TRIGGER, "weight": 3.0},
	"on_expire":  {"kind": K.TRIGGER, "weight": 3.0},
	"periodic":   {"kind": K.TRIGGER, "weight": 3.0},
	"blood_pact": {"kind": K.COST, "weight": 3.0},
}

static func mod(id: String, sub_recipe: Dictionary = {}) -> Dictionary:
	var m: Dictionary = (MODS[id] as Dictionary).duplicate()
	m["id"] = id
	if not sub_recipe.is_empty():
		m["sub_recipe"] = sub_recipe
	return m

static func recipe(elements: Array, form: int, mods: Array = []) -> Dictionary:
	var out: Array = []
	for m in mods:
		out.append(mod(m) if m is String else m)
	return {"elements": elements, "form": form, "modifiers": out}

static func loadouts() -> Array:
	return [
		{
			# 실제 플레이: 그림자 화살 하나로 시작해 레벨업 카드로 조합을 키운다
			"name": "Fresh Run",
			"slots": [recipe([E.SHADOW], F.ARROW)],
		},
		{
			"name": "Basics",
			"slots": [
				recipe([E.SHADOW], F.ARROW),                                  # 시작 주문: 그림자 화살
				recipe([E.ICE], F.ARROW, ["split", "bounce"]),                # 서리 산탄
				recipe([E.FIRE, E.ICE], F.ZONE, ["extend", "enlarge"]),       # 증기 감옥
			],
		},
		{
			"name": "Broken Combos",
			"slots": [
				# 연쇄 정화: 번개 구체 + 메아리 ×2 + 처치 시 [번개 화살 + 분열]
				recipe([E.LIGHTNING], F.ORB, ["echo", "echo",
					mod("on_kill", recipe([E.LIGHTNING], F.ARROW, ["split"]))]),
				# 굶주린 그림자: 그림자 오라 + 피의 계약 + 강화 ×2
				recipe([E.SHADOW], F.AURA, ["blood_pact", "power", "power"]),
				# 플라즈마 파동: 불+번개 파동 + 분열
				recipe([E.FIRE, E.LIGHTNING], F.WAVE, ["split"]),
			],
		},
		{
			"name": "Overload Lab",
			"slots": [
				# 테스트 레시피 그대로: 얼음+번개 구체 분열·메아리·강화 + 적중 시 [번개 화살 분열]
				recipe([E.ICE, E.LIGHTNING], F.ORB, ["split", "echo", "power",
					mod("on_hit", recipe([E.LIGHTNING], F.ARROW, ["split"]))]),
				recipe([E.WIND], F.ARROW, ["split", "split", "pierce", "homing"]),
				# 소환 정령 + 주기마다 [불 화살 분열]
				recipe([E.FIRE], F.SUMMON, ["extend", mod("periodic", recipe([E.FIRE], F.ARROW, ["split"]))]),
			],
		},
		{
			# 가드레일 시험용: 투사체·이펙트 상한과 경량 모드를 일부러 넘긴다
			"name": "Stress Test",
			"slots": [
				# 27발 관통 + 적중마다 [번개 화살 3발] → 풀 상한/트리거 상한을 바로 친다
				recipe([E.ICE, E.LIGHTNING], F.ARROW, ["split", "split", "split", "pierce",
					mod("on_hit", recipe([E.LIGHTNING], F.ARROW, ["split"]))]),
				# 메아리 ×3 = 8회 재시전 구체 + 처치 시 [화염 장판]
				recipe([E.FIRE, E.LIGHTNING], F.ORB, ["echo", "echo", "echo",
					mod("on_kill", recipe([E.FIRE], F.ZONE))]),
				# 불+얼음 파동 분열 → 증기 반응 대량 발생
				recipe([E.FIRE, E.ICE], F.WAVE, ["split", "split"]),
			],
		},
	]
