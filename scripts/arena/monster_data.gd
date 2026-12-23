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

# 걷기 시트 애니메이션 (Aseprite에서 내보낸 가로 시트, 한 칸 cell×cell).
#  ms : 프레임별 표시 시간 (작가가 정한 기준 속도에서)
#  adv: 그 프레임으로 넘어올 때 몸이 앞으로 가는 거리(px). 디딘 발이 땅에서 미끄러지지 않게
#       이동 속도를 프레임마다 adv에 맞춘다 (EnemyManager가 거리 기반으로 재생).
#  offset_y: 스프라이트를 위로 올려 발이 판정 원 아래쪽에 오게 한다
const ANIM_ZOMBIE := {
	"sheet": "res://assets/sprites/monsters/zombie.png", "cell": 24, "offset_y": -4.0,
	"ms":  [64.0, 39.0, 39.0, 54.0, 39.0, 39.0, 43.0, 43.0],
	"adv": [0.0, 1.0, 1.0, 0.0, 2.0, 1.0, 1.0, 1.0],
}
# 들개 질주: 한 주기 24px / 300ms (= 80px/s). 날아오른 프레임(3·6번째)에서 크게 나아간다.
const ANIM_DOG := {
	"sheet": "res://assets/sprites/monsters/dog.png", "cell": 16, "offset_y": -1.0,
	"ms":  [50.0, 50.0, 50.0, 50.0, 50.0, 50.0],
	"adv": [4.0, 3.0, 6.0, 4.0, 3.0, 4.0],
}
# 해골 궁수: 걷기 6칸(한 주기 12px / 318ms ≈ 38px/s) + 7번째 칸 겨눔(멈춰 있을 때) + 8번째 칸 쏨(쏜 뒤 0.25초)
const ANIM_SKELETON_ARCHER := {
	"sheet": "res://assets/sprites/monsters/skeleton_archer.png", "cell": 24, "offset_y": -4.0,
	"ms":  [53.0, 53.0, 53.0, 53.0, 53.0, 53.0],
	"adv": [2.0, 2.0, 2.0, 2.0, 2.0, 2.0],
	"idle": 6, "attack": 7, "attack_s": 0.25,
	"muzzle": [9.0, -6.0],
}
# 화염 임프: 날갯짓 4칸(80ms씩, 늘 같은 박자) + 5번째 칸 불꽃 던짐(쏜 뒤 0.3초). 떠 있으니 발 맞춤 없음
const ANIM_IMP := {
	"sheet": "res://assets/sprites/monsters/imp.png", "cell": 16, "offset_y": -2.0,
	"ms":  [80.0, 80.0, 80.0, 80.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"attack": 4, "attack_s": 0.3, "glide": true,
	"muzzle": [7.0, -5.0],
}
# 서리 정령: 떠다니기 6칸(100ms씩, 늘 같은 박자). 몸이 흔들리고 주먹과 얼음 조각이 따로 움직인다
const ANIM_FROST := {
	"sheet": "res://assets/sprites/monsters/frost_spirit.png", "cell": 24, "offset_y": -3.0,
	"ms":  [100.0, 100.0, 100.0, 100.0, 100.0, 100.0],
	"adv": [1.0, 1.0, 1.0, 1.0, 1.0, 1.0],
	"glide": true,
}
# 바위 골렘: 쿵쿵 걷기 6칸, 한 주기 12px / 462ms (= 26px/s). 디딜 때 몸이 내려앉는다
const ANIM_GOLEM := {
	"sheet": "res://assets/sprites/monsters/rock_golem.png", "cell": 32, "offset_y": -4.0,
	"ms":  [77.0, 77.0, 77.0, 77.0, 77.0, 77.0],
	"adv": [2.0, 2.0, 2.0, 2.0, 2.0, 2.0],
}

# 동굴 박쥐: 날갯짓 4칸(60ms씩, 늘 같은 박자). 정면 그림이라 좌우 반전 영향 없음
const ANIM_BAT := {
	"sheet": "res://assets/sprites/monsters/cave_bat.png", "cell": 16, "offset_y": -3.0,
	"ms":  [60.0, 60.0, 60.0, 60.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"glide": true,
}
# 진흙 인형: 통통 뛰기 4칸(60ms씩), 한 번에 12px / 240ms (= 50px/s). 땅에 닿은 칸에서는 멈춘다
const ANIM_MUD := {
	"sheet": "res://assets/sprites/monsters/mud_doll.png", "cell": 16, "offset_y": -1.0,
	"ms":  [60.0, 60.0, 60.0, 60.0],
	"adv": [0.0, 0.0, 6.0, 6.0],
}
# 해골 병사: 걷기 6칸, 한 주기 12px / 270ms (≈ 44px/s). 칼과 둥근 방패
const ANIM_SKELETON_SOLDIER := {
	"sheet": "res://assets/sprites/monsters/skeleton_soldier.png", "cell": 24, "offset_y": -4.0,
	"ms":  [45.0, 45.0, 45.0, 45.0, 45.0, 45.0],
	"adv": [2.0, 2.0, 2.0, 2.0, 2.0, 2.0],
}
# 멧돼지: 대각 걸음 4칸, 한 주기 12px / 220ms (≈ 55px/s)
const ANIM_BOAR := {
	"sheet": "res://assets/sprites/monsters/boar.png", "cell": 24, "offset_y": -4.0,
	"ms":  [55.0, 55.0, 55.0, 55.0],
	"adv": [3.0, 3.0, 3.0, 3.0],
}
# 독침 거미: 종종걸음 4칸, 한 주기 8px / 168ms (≈ 48px/s) + 5번째 칸 겨눔(멈춤) + 6번째 칸 독침 쏨
const ANIM_SPIDER := {
	"sheet": "res://assets/sprites/monsters/venom_spider.png", "cell": 24, "offset_y": -3.0,
	"ms":  [42.0, 42.0, 42.0, 42.0],
	"adv": [2.0, 2.0, 2.0, 2.0],
	"idle": 4, "attack": 5, "attack_s": 0.25,
	"muzzle": [6.0, -3.0],
}
# 그렘린: 달리기 4칸(40ms씩), 딛는 칸에서는 멈추고 나는 칸에서 7px (한 주기 14px / 160ms ≈ 87px/s)
const ANIM_GREMLIN := {
	"sheet": "res://assets/sprites/monsters/gremlin.png", "cell": 16, "offset_y": -1.0,
	"ms":  [40.0, 40.0, 40.0, 40.0],
	"adv": [7.0, 0.0, 7.0, 0.0],
}
# 위습: 일렁임 4칸(90ms씩, 늘 같은 박자) + 5번째 칸 번쩍(쏜 뒤 0.3초). 떠다님
const ANIM_WISP := {
	"sheet": "res://assets/sprites/monsters/wisp.png", "cell": 16, "offset_y": -3.0,
	"ms":  [90.0, 90.0, 90.0, 90.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"attack": 4, "attack_s": 0.3, "glide": true,
	"muzzle": [0.0, -3.0],
}
# 바람 원소 핵: 고리 회전 6칸(100ms씩, 늘 같은 박자) + 7번째 칸 빛남(쏜 뒤 0.25초). 떠다니는 포탑
const ANIM_WIND_CORE := {
	"sheet": "res://assets/sprites/monsters/wind_core.png", "cell": 24, "offset_y": -2.0,
	"ms":  [100.0, 100.0, 100.0, 100.0, 100.0, 100.0],
	"adv": [1.0, 1.0, 1.0, 1.0, 1.0, 1.0],
	"attack": 6, "attack_s": 0.25, "glide": true,
	"muzzle": [0.0, -2.0],
}
const ANIM_WRAITH := {
	"sheet": "res://assets/sprites/monsters/wraith.png", "cell": 16, "offset_y": -3.0,
	"ms":  [110.0, 110.0, 110.0, 110.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"attack": 4, "attack_s": 0.3, "glide": true,
	"muzzle": [0.0, -4.0],
}
const ANIM_GHOUL := {
	"sheet": "res://assets/sprites/monsters/ghoul.png", "cell": 16, "offset_y": -1.0,
	"ms":  [55.0, 55.0, 55.0, 55.0],
	"adv": [4.0, 4.0, 4.0, 4.0],
}
const ANIM_SPIKE_LIZARD := {
	"sheet": "res://assets/sprites/monsters/spike_lizard.png", "cell": 16, "offset_y": -1.0,
	"ms":  [55.0, 55.0, 55.0, 55.0],
	"adv": [2.0, 2.0, 2.0, 2.0],
	"idle": 4, "attack": 5, "attack_s": 0.3,
	"muzzle": [6.0, -3.0],
}
const ANIM_HELLHOUND := {
	"sheet": "res://assets/sprites/monsters/hellhound.png", "cell": 16, "offset_y": -1.0,
	"ms":  [50.0, 50.0, 50.0, 50.0, 50.0, 50.0],
	"adv": [4.0, 3.0, 6.0, 4.0, 3.0, 4.0],
}
const ANIM_CRYSTAL_TURRET := {
	"sheet": "res://assets/sprites/monsters/crystal_turret.png", "cell": 16, "offset_y": -1.0,
	"ms":  [150.0, 150.0, 150.0, 150.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"attack": 4, "attack_s": 0.25, "glide": true,
	"muzzle": [0.0, -8.0],
}
const ANIM_DEMON_SHAMAN := {
	"sheet": "res://assets/sprites/monsters/demon_shaman.png", "cell": 16, "offset_y": -1.0,
	"ms":  [55.0, 55.0, 55.0, 55.0],
	"adv": [2.0, 2.0, 2.0, 2.0],
	"idle": 4, "attack": 5, "attack_s": 0.3,
	"muzzle": [5.0, -6.0],
}
const ANIM_HELL_KNIGHT := {
	"sheet": "res://assets/sprites/monsters/hell_knight.png", "cell": 24, "offset_y": -4.0,
	"ms":  [50.0, 50.0, 50.0, 50.0],
	"adv": [2.0, 1.0, 2.0, 1.0],
}
const ANIM_WOLF_ALPHA := {
	"sheet": "res://assets/sprites/monsters/wolf_alpha.png", "cell": 24, "offset_y": -4.0,
	"ms":  [60.0, 60.0, 60.0, 60.0, 60.0, 60.0],
	"adv": [4.0, 3.0, 5.0, 4.0, 3.0, 3.0],
}
const ANIM_CORPSE_GIANT := {
	"sheet": "res://assets/sprites/monsters/corpse_giant.png", "cell": 24, "offset_y": -4.0,
	"ms":  [60.0, 60.0, 60.0, 60.0],
	"adv": [2.0, 1.0, 2.0, 1.0],
}
const ANIM_LICH := {
	"sheet": "res://assets/sprites/monsters/lich.png", "cell": 16, "offset_y": -3.0,
	"ms":  [120.0, 120.0, 120.0, 120.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"attack": 4, "attack_s": 0.35, "glide": true,
	"muzzle": [4.0, -8.0],
}
const ANIM_IRON_GOLEM := {
	"sheet": "res://assets/sprites/monsters/iron_golem.png", "cell": 24, "offset_y": -4.0,
	"ms":  [68.0, 68.0, 68.0, 68.0],
	"adv": [2.0, 1.0, 2.0, 1.0],
}
const ANIM_GREAT_ELEMENTAL := {
	"sheet": "res://assets/sprites/monsters/great_elemental.png", "cell": 24, "offset_y": -4.0,
	"ms":  [180.0, 180.0, 180.0, 180.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"glide": true,
}
const ANIM_GOLEM_COLOSSUS := {
	"sheet": "res://assets/sprites/monsters/golem_colossus.png", "cell": 32, "offset_y": -4.0,
	"ms":  [111.0, 111.0, 111.0, 111.0, 111.0, 111.0],
	"adv": [2.0, 2.0, 2.0, 2.0, 2.0, 2.0],
}
const ANIM_ARCHDEMON := {
	"sheet": "res://assets/sprites/monsters/archdemon.png", "cell": 24, "offset_y": -4.0,
	"ms":  [54.0, 54.0, 54.0, 54.0],
	"adv": [2.0, 1.0, 2.0, 1.0],
	"idle": 4, "attack": 5, "attack_s": 0.35,
	"muzzle": [9.0, -8.0],
}
const ANIM_RUNE_WATCHER := {
	"sheet": "res://assets/sprites/monsters/rune_watcher.png", "cell": 16, "offset_y": -3.0,
	"ms":  [170.0, 170.0, 170.0, 170.0],
	"adv": [1.0, 1.0, 1.0, 1.0],
	"attack": 4, "attack_s": 0.35, "glide": true,
	"muzzle": [0.0, -6.0],
}
# 몬스터 종류. EnemyManager.Type 순서와 같다.
#  shot: 원거리/마법 공격 {range 유지 거리, cd 재사용, dmg, speed, radius}
const TYPES := [
	{"name": "좀비",      "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 40.0,  "speed": 20.0, "contact": 8.0,  "traits": 0, "body": Color("8c2f39"),
	 "anim": ANIM_ZOMBIE},
	{"name": "들개",      "race": Race.BEAST,     "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.SMALL,
	 "hp": 14.0,  "speed": 78.0, "contact": 5.0,  "traits": T_SWIFT, "body": Color("8f6a42"),
	 "anim": ANIM_DOG},
	{"name": "바위 골렘", "race": Race.CONSTRUCT, "element": E.EARTH,     "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 180.0, "speed": 26.0, "contact": 18.0, "traits": T_ARMORED | T_STEADY, "body": Color("5c5470"),
	 "anim": ANIM_GOLEM},
	{"name": "해골 궁수", "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.RANGED, "size": Size.MEDIUM,
	 "hp": 22.0,  "speed": 38.0, "contact": 4.0,  "traits": 0, "body": Color("b5ad98"), "anim": ANIM_SKELETON_ARCHER,
	 "shot": {"range": 120.0, "cd": 2.2, "dmg": 6.0, "speed": 150.0, "radius": 3.0}},
	{"name": "화염 임프", "race": Race.DEMON,     "element": E.FIRE,      "attack": Attack.MAGIC,  "size": Size.SMALL,
	 "hp": 18.0,  "speed": 46.0, "contact": 4.0,  "traits": 0, "body": Color("e8501a"), "anim": ANIM_IMP,
	 "shot": {"range": 150.0, "cd": 3.2, "dmg": 11.0, "speed": 80.0, "radius": 5.0}},
	{"name": "서리 정령", "race": Race.ELEMENTAL, "element": E.ICE,       "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 40.0,  "speed": 34.0, "contact": 10.0, "traits": T_STEADY, "body": Color("3fa9c9"),
	 "anim": ANIM_FROST},
	{"name": "동굴 박쥐", "race": Race.BEAST,     "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.SMALL,
	 "hp": 8.0,   "speed": 95.0, "contact": 3.0,  "traits": T_SWIFT, "body": Color("7a62a0"),
	 "anim": ANIM_BAT, "xp": 1, "spawn": [20.0, 0.10]},
	{"name": "진흙 인형",  "race": Race.CONSTRUCT, "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.SMALL,
	 "hp": 16.0,  "speed": 50.0, "contact": 5.0,  "traits": T_REGEN, "body": Color("7a5434"),
	 "anim": ANIM_MUD, "xp": 1, "spawn": [10.0, 0.06]},
	{"name": "해골 병사",  "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 26.0,  "speed": 44.0, "contact": 7.0,  "traits": T_ARMORED, "body": Color("b5ad98"),
	 "anim": ANIM_SKELETON_SOLDIER, "xp": 2, "spawn": [90.0, 0.06]},
	{"name": "멧돼지",    "race": Race.BEAST,     "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 38.0,  "speed": 55.0, "contact": 9.0,  "traits": T_STEADY, "body": Color("6e4630"),
	 "anim": ANIM_BOAR, "xp": 3, "spawn": [100.0, 0.05]},
	{"name": "독침 거미",  "race": Race.BEAST,     "element": NO_ELEMENT,  "attack": Attack.RANGED, "size": Size.MEDIUM,
	 "hp": 24.0,  "speed": 48.0, "contact": 5.0,  "traits": 0, "body": Color("453564"),
	 "shot": {"range": 110.0, "cd": 2.2, "dmg": 6.0, "speed": 130.0, "radius": 3.0, "look": "venom"},
	 "anim": ANIM_SPIDER, "xp": 2, "spawn": [110.0, 0.05]},
	{"name": "그렘린",    "race": Race.DEMON,     "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.SMALL,
	 "hp": 12.0,  "speed": 85.0, "contact": 4.0,  "traits": T_SWIFT, "body": Color("4f7a45"),
	 "anim": ANIM_GREMLIN, "xp": 1, "spawn": [120.0, 0.06]},
	{"name": "번개 위습",  "race": Race.ELEMENTAL, "element": E.LIGHTNING, "attack": Attack.MAGIC,  "size": Size.SMALL,
	 "hp": 12.0,  "speed": 70.0, "contact": 3.0,  "traits": T_SWIFT, "body": Color("7f5af0"),
	 "shot": {"range": 130.0, "cd": 3.0, "dmg": 9.0, "speed": 90.0, "radius": 4.0, "look": "spark"},
	 "anim": ANIM_WISP, "xp": 3, "spawn": [240.0, 0.05]},
	{"name": "바람 원소 핵", "race": Race.ELEMENTAL, "element": E.WIND,      "attack": Attack.RANGED, "size": Size.MEDIUM,
	 "hp": 36.0,  "speed": 30.0, "contact": 6.0,  "traits": T_ARMORED, "body": Color("57cc99"),
	 "shot": {"range": 160.0, "cd": 1.6, "dmg": 6.0, "speed": 140.0, "radius": 3.0, "look": "gale"},
	 "anim": ANIM_WIND_CORE, "xp": 3, "spawn": [260.0, 0.04]},
	{"name": "망령",      "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.MAGIC,  "size": Size.SMALL,
	 "hp": 16.0,  "speed": 60.0, "contact": 4.0,  "traits": T_SWIFT, "body": Color("9a9ab0"),
	 "shot": {"range": 140.0, "cd": 3.0, "dmg": 9.0, "speed": 90.0, "radius": 4.0, "look": "soul"},
	 "anim": ANIM_WRAITH, "xp": 3, "spawn": [280.0, 0.04]},
	{"name": "구울",      "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 34.0,  "speed": 70.0, "contact": 8.0,  "traits": T_SWIFT | T_REGEN, "body": Color("7a8c6a"),
	 "anim": ANIM_GHOUL, "xp": 3, "spawn": [300.0, 0.05]},
	{"name": "가시 도마뱀", "race": Race.BEAST,     "element": NO_ELEMENT,  "attack": Attack.RANGED, "size": Size.MEDIUM,
	 "hp": 32.0,  "speed": 36.0, "contact": 6.0,  "traits": T_ARMORED, "body": Color("4f9a6e"),
	 "shot": {"range": 120.0, "cd": 2.4, "dmg": 7.0, "speed": 120.0, "radius": 3.0, "look": "spike"},
	 "anim": ANIM_SPIKE_LIZARD, "xp": 3, "spawn": [320.0, 0.05]},
	{"name": "지옥견",    "race": Race.DEMON,     "element": E.FIRE,      "attack": Attack.MELEE,  "size": Size.MEDIUM,
	 "hp": 36.0,  "speed": 80.0, "contact": 9.0,  "traits": T_SWIFT, "body": Color("8a3430"),
	 "anim": ANIM_HELLHOUND, "xp": 3, "spawn": [340.0, 0.05]},
	{"name": "수정 포탑", "race": Race.ELEMENTAL, "element": NO_ELEMENT,  "attack": Attack.RANGED, "size": Size.MEDIUM,
	 "hp": 45.0,  "speed": 12.0, "contact": 4.0,  "traits": T_STEADY, "body": Color("6e5ac8"),
	 "shot": {"range": 180.0, "cd": 1.4, "dmg": 6.0, "speed": 150.0, "radius": 3.0, "look": "crystal"},
	 "anim": ANIM_CRYSTAL_TURRET, "xp": 4, "spawn": [360.0, 0.04]},
	{"name": "악마 주술사", "race": Race.DEMON,     "element": E.SHADOW,    "attack": Attack.MAGIC,  "size": Size.MEDIUM,
	 "hp": 40.0,  "speed": 36.0, "contact": 6.0,  "traits": 0, "body": Color("54307a"),
	 "shot": {"range": 150.0, "cd": 3.4, "dmg": 12.0, "speed": 90.0, "radius": 4.0, "look": "shadow"},
	 "anim": ANIM_DEMON_SHAMAN, "xp": 4, "spawn": [480.0, 0.06]},
	{"name": "지옥 기사", "race": Race.DEMON,     "element": E.FIRE,      "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 200.0, "speed": 30.0, "contact": 18.0, "traits": T_ARMORED | T_STEADY, "body": Color("4a4258"),
	 "anim": ANIM_HELL_KNIGHT, "xp": 8, "spawn": [510.0, 0.03]},
	{"name": "늑대 우두머리", "race": Race.BEAST,   "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 150.0, "speed": 62.0, "contact": 16.0, "traits": T_SWIFT | T_STEADY, "body": Color("5e6274"),
	 "anim": ANIM_WOLF_ALPHA, "xp": 8, "spawn": [540.0, 0.03]},
	{"name": "시체 거인", "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 220.0, "speed": 24.0, "contact": 20.0, "traits": T_STEADY | T_REGEN, "body": Color("6e7a5e"),
	 "anim": ANIM_CORPSE_GIANT, "xp": 8, "spawn": [570.0, 0.03]},
	{"name": "리치",      "race": Race.UNDEAD,    "element": NO_ELEMENT,  "attack": Attack.MAGIC,  "size": Size.MEDIUM,
	 "hp": 60.0,  "speed": 30.0, "contact": 6.0,  "traits": T_STEADY, "body": Color("4a3466"),
	 "shot": {"range": 160.0, "cd": 2.8, "dmg": 13.0, "speed": 95.0, "radius": 4.0, "look": "frost"},
	 "anim": ANIM_LICH, "xp": 6, "spawn": [750.0, 0.05]},
	{"name": "강철 골렘", "race": Race.CONSTRUCT, "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 260.0, "speed": 22.0, "contact": 20.0, "traits": T_ARMORED | T_STEADY, "body": Color("56607a"),
	 "anim": ANIM_IRON_GOLEM, "xp": 10, "spawn": [780.0, 0.03]},
	{"name": "거대 정령", "race": Race.ELEMENTAL, "element": NO_ELEMENT,  "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 180.0, "speed": 30.0, "contact": 18.0, "traits": T_STEADY, "body": Color("3a8a9a"),
	 "anim": ANIM_GREAT_ELEMENTAL, "xp": 10, "spawn": [810.0, 0.03]},
	{"name": "골렘 거상", "race": Race.CONSTRUCT, "element": E.EARTH,     "attack": Attack.MELEE,  "size": Size.LARGE,
	 "hp": 400.0, "speed": 18.0, "contact": 26.0, "traits": T_ARMORED | T_STEADY, "body": Color("6a4a30"),
	 "anim": ANIM_GOLEM_COLOSSUS, "xp": 14, "spawn": [840.0, 0.02]},
	{"name": "대악마",    "race": Race.DEMON,     "element": E.FIRE,      "attack": Attack.MAGIC,  "size": Size.LARGE,
	 "hp": 260.0, "speed": 28.0, "contact": 22.0, "traits": T_STEADY, "body": Color("a02a20"),
	 "shot": {"range": 160.0, "cd": 3.0, "dmg": 14.0, "speed": 85.0, "radius": 5.0, "look": "hellfire"},
	 "anim": ANIM_ARCHDEMON, "xp": 14, "spawn": [870.0, 0.02]},
	{"name": "룬 감시자", "race": Race.CONSTRUCT, "element": NO_ELEMENT,  "attack": Attack.MAGIC,  "size": Size.MEDIUM,
	 "hp": 55.0,  "speed": 40.0, "contact": 7.0,  "traits": T_ARMORED, "body": Color("565e78"),
	 "shot": {"range": 150.0, "cd": 2.8, "dmg": 12.0, "speed": 95.0, "radius": 4.0, "look": "rune"},
	 "anim": ANIM_RUNE_WATCHER, "xp": 6},
]

# ---------------------------------------------------------------- 난이도 시간표 (보통)
# STAGE_T의 각 시각(초)에서의 값. 사이는 직선으로 잇고, 마지막 시각 뒤로는 마지막 값을 유지한다.
# 난이도를 고칠 때는 해당 시각의 값만 바꾸면 된다 (arena._spawn_enemies가 읽는다).
const STAGE_T := [0.0, 60.0, 150.0, 300.0, 450.0, 600.0, 900.0, 1200.0]
const STAGE_RATE := [1.5, 2.6, 4.0, 6.0, 8.0, 10.0, 13.0, 16.0]             # 초당 등장 수
const STAGE_CAP := [25.0, 45.0, 70.0, 100.0, 130.0, 160.0, 200.0, 240.0]    # 화면에 살아 있는 적 상한
const STAGE_HP := [1.0, 1.1, 1.5, 2.4, 3.6, 5.0, 8.5, 13.0]                 # 적 체력 배수
const STAGE_DMG := [1.0, 1.0, 1.1, 1.2, 1.3, 1.45, 1.65, 1.8]               # 적 피해 배수
# 물결: 보스 주기(150초)마다 쌓기 → 몰려오기 → 숨 고르기. 보스가 살아 있으면 BOSS 배수를 넘지 않는다
const WAVE_SURGE_AT := 80.0
const WAVE_REST_AT := 115.0
const WAVE_BUILD := 0.85
const WAVE_SURGE := 1.6
const WAVE_REST := 0.6
const WAVE_BOSS := 0.5
const WAVE_SURGE_CAP := 1.25
# 원거리·마법 적 동시 상한: 기본 4마리, 75초마다 1마리씩 증가
const RANGED_BASE := 4.0
const RANGED_EVERY := 75.0
# 보스: 체력은 종류와 상관없이 BOSS_HP × 체력 배수. RAGE_AFTER초 안에 못 잡으면 RAGE_EVERY초마다 점점 강해진다
const BOSS_HP := 800.0
const RAGE_AFTER := 90.0
const RAGE_EVERY := 10.0
const RAGE_STEP := 0.1
const RAGE_MAX := 10
# 처치 회복 (등급 순서: 일반, 챔피언, 보스)
const KILL_HEAL := [0.0, 8.0, 50.0]

# 지금 시각이 속한 시간표 구간 (이전 구간 번호부터 앞으로만 찾는다)
static func stage_index(t: float, from: int) -> int:
	var i := from if t >= STAGE_T[from] else 0
	while i < STAGE_T.size() - 2 and t >= STAGE_T[i + 1]:
		i += 1
	return i

static func stage_value(table: Array, i: int, t: float) -> float:
	var a: float = STAGE_T[i]
	var b: float = STAGE_T[i + 1]
	return lerpf(table[i], table[i + 1], clampf((t - a) / (b - a), 0.0, 1.0))

static func champion_chance(t: float) -> float:
	return clampf(0.01 + t / 1200.0 * 0.03, 0.01, 0.04)

# 새 몬스터 등장표 (arena._roll_new_type): TYPES 순서대로 "spawn"이 있는 종만. 처음 한 번 만든다
static var SPAWN_TYPES := PackedInt32Array()
static var SPAWN_AT := PackedFloat32Array()
static var SPAWN_CHANCE := PackedFloat32Array()
static var _large := PackedByteArray()
static var _ranged := PackedByteArray()

static func _static_init() -> void:
	for i in range(TYPES.size()):
		var d: Dictionary = TYPES[i]
		_large.append(1 if int(d["size"]) == Size.LARGE else 0)
		_ranged.append(1 if d.has("shot") else 0)
		if d.has("spawn"):
			SPAWN_TYPES.append(i)
			SPAWN_AT.append(float(d["spawn"][0]))
			SPAWN_CHANCE.append(float(d["spawn"][1]))

# 대형 (처치 시 강한 타격감·히트스톱)
static func is_large(type: int) -> bool:
	return _large[type] == 1

static func is_ranged(type: int) -> bool:
	return _ranged[type] == 1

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
