# monster_data.gd
# 몬스터 정의 (순수 데이터 + 상성 계산). 씬/노드와 분리되어 있어 테스트에서 바로 쓸 수 있다.
#
#   속성(element) : 원소 하나 또는 없음(-1). 같은 원소 피해 50% 저항, 약점 원소 150%.
#   특성(traits)  : 비트 플래그 (판정이 매 적중마다 일어나므로 배열 대신 정수 비트로 검사)
#   종족(race)    : 야수 / 언데드 / 악마 / 정령 / 골렘
#   공격 타입     : 근거리(접촉) / 원거리(화살) / 마법(느린 마법탄)
#   크기          : 소형 / 중형 / 대형 (반지름·스프라이트 크기)
#   등급          : 일반 / 챔피언(체력 x5, 1.4배, 재생 추가) / 보스(체력 x40, 2.2배, 저지 불가)
class_name MonsterData
extends RefCounted

const E := SpellCompiler.Element
const NO_ELEMENT := -1

enum Race { BEAST, UNDEAD, DEMON, ELEMENTAL, CONSTRUCT }
enum Attack { MELEE, RANGED, MAGIC }
enum Size { SMALL, MEDIUM, LARGE }
enum Rank { NORMAL, CHAMPION, BOSS }

# 특성 비트
const T_SWIFT := 1         # 빠름 (데이터의 속도로 표현, 표시용)
const T_ARMORED := 2       # 투사체(화살·구체 직격) 피해 -30%
const T_STEADY := 4        # 넉백 면역
const T_REGEN := 8         # 초당 최대 체력 2% 회복
const T_UNSTOPPABLE := 16  # 빙결 대신 둔화만, 밀림 80% 감소 (보스)

const ARMOR_MULT := 0.7
const REGEN_PER_SEC := 0.02
const RESIST_MULT := 0.5
const WEAK_MULT := 1.5

const RACE_NAMES := ["야수", "언데드", "악마", "정령", "골렘"]
const ATTACK_NAMES := ["근거리", "원거리", "마법"]
const SIZE_NAMES := ["소형", "중형", "대형"]
const RANK_NAMES := ["일반", "챔피언", "보스"]
const TRAIT_NAMES := {T_SWIFT: "신속", T_ARMORED: "갑각", T_STEADY: "굳건함", T_REGEN: "재생", T_UNSTOPPABLE: "저지 불가"}

const SIZE_RADIUS := [5.0, 6.5, 10.0]
const SIZE_SPRITE := [10, 12, 20]

# 약점: 이 속성의 몬스터는 키 원소로 맞으면 150%
const WEAKNESS := {
	E.FIRE: E.ICE, E.ICE: E.FIRE, E.EARTH: E.WIND, E.WIND: E.LIGHTNING,
	E.LIGHTNING: E.EARTH, E.SHADOW: E.LIGHTNING,
}

# 등급 배수: hp, 크기(반지름·스프라이트), 접촉 피해, 경험치, 추가 특성
const RANK_DATA := [
	{"hp": 1.0,  "scale": 1.0, "contact": 1.0, "xp": 1,  "traits": 0},
	{"hp": 5.0,  "scale": 1.4, "contact": 1.5, "xp": 10, "traits": T_REGEN},
	{"hp": 40.0, "scale": 2.2, "contact": 2.5, "xp": 60, "traits": T_STEADY | T_UNSTOPPABLE},
]

# 몬스터 종류. EnemyManager.Type 순서와 같다.
#  shot: 원거리/마법 공격 {range 유지 거리, cd 재사용, dmg, speed, radius}
const TYPES := [
	{"name": "좀비",      "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 30.0,  "speed": 42.0, "contact": 8.0,  "traits": 0, "body": Color("8c2f39")},
	{"name": "들개",      "race": Race.BEAST,     "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.SMALL,
	 "hp": 14.0,  "speed": 78.0, "contact": 5.0,  "traits": T_SWIFT, "body": Color("4f772d")},
	{"name": "바위 골렘", "race": Race.CONSTRUCT, "element": E.EARTH,     "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 180.0, "speed": 26.0, "contact": 18.0, "traits": T_ARMORED | T_STEADY, "body": Color("5c5470")},
	{"name": "해골 궁수", "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.RANGED, "size": Size.MEDIUM,
	 "hp": 22.0,  "speed": 38.0, "contact": 4.0,  "traits": 0, "body": Color("cfc7b0"),
	 "shot": {"range": 120.0, "cd": 2.2, "dmg": 6.0, "speed": 150.0, "radius": 3.0}},
	{"name": "화염 임프", "race": Race.DEMON,     "element": E.FIRE,      "attack": Attack.MAGIC,  "size": Size.SMALL,
	 "hp": 18.0,  "speed": 46.0, "contact": 4.0,  "traits": 0, "body": Color("e85d04"),
	 "shot": {"range": 150.0, "cd": 3.2, "dmg": 11.0, "speed": 80.0, "radius": 5.0}},
	{"name": "서리 정령", "race": Race.ELEMENTAL, "element": E.ICE,       "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 40.0,  "speed": 34.0, "contact": 10.0, "traits": T_STEADY, "body": Color("5ce1e6")},
]

static func radius_of(type: int, rank: int) -> float:
	return SIZE_RADIUS[int(TYPES[type]["size"])] * float(RANK_DATA[rank]["scale"])

static func traits_of(type: int, rank: int) -> int:
	return int(TYPES[type]["traits"]) | int(RANK_DATA[rank]["traits"])

# 원소 상성 배수. 이중 원소 주문은 약점이 하나라도 있으면 약점, 모두 저항일 때만 저항.
static func element_mult(monster_element: int, spell_elements: Array) -> float:
	if monster_element == NO_ELEMENT or spell_elements.is_empty():
		return 1.0
	var weak: int = WEAKNESS.get(monster_element, -2)
	var all_resist := true
	for e in spell_elements:
		if int(e) == weak:
			return WEAK_MULT
		if int(e) != monster_element:
			all_resist = false
	return RESIST_MULT if all_resist else 1.0

static func trait_names(bits: int) -> Array[String]:
	var out: Array[String] = []
	for b in TRAIT_NAMES:
		if bits & b:
			out.append(TRAIT_NAMES[b])
	return out

# 도감/디버그용 한 줄 설명. 예) "바위 골렘 [골렘·대지·근거리·대형·챔피언] 갑각, 굳건함, 재생"
static func describe(type: int, rank: int) -> String:
	var d: Dictionary = TYPES[type]
	var el := int(d["element"])
	var tags := [RACE_NAMES[int(d["race"])], "무속성" if el == NO_ELEMENT else CardDeck.ELEMENT_NAMES[el],
		ATTACK_NAMES[int(d["attack"])], SIZE_NAMES[int(d["size"])], RANK_NAMES[rank]]
	return "%s [%s] %s" % [d["name"], "·".join(tags), ", ".join(trait_names(traits_of(type, rank)))]
