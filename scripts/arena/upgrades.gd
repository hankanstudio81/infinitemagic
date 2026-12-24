# upgrades.gd
# 별가루로 사는 영구 업그레이드 8종의 표. 가진 단계는 Progress.upgrades(id → 단계)에 저장된다.
# 효과는 판을 시작할 때 arena._apply_upgrades()가 한 번 읽어 변수에 넣는다 (전투 중에는 이 표를 보지 않는다).
class_name Upgrades
extends RefCounted

# step: 한 단계의 양, costs: 단계별 별가루, text: 지금 효과를 적는 틀 (양을 끼워 넣는다)
const DEFS: Array[Dictionary] = [
	{"id": "hp", "name": "체력", "icon": "heart", "step": 10.0, "costs": [60, 100, 160, 240, 340],
		"text": "최대 체력 +%d", "desc": "최대 체력이 늘어난다"},
	{"id": "power", "name": "위력", "icon": "power", "step": 0.03, "costs": [80, 130, 200, 290, 400],
		"text": "피해 +%d%%", "desc": "모든 주문의 피해가 커진다"},
	{"id": "speed", "name": "발걸음", "icon": "haste", "step": 0.03, "costs": [100, 200, 350],
		"text": "이동 +%d%%", "desc": "더 빠르게 걷는다"},
	{"id": "magnet", "name": "자석", "icon": "magnet", "step": 0.15, "costs": [40, 80, 130, 200],
		"text": "범위 +%d%%", "desc": "보석을 더 멀리서 끌어온다"},
	{"id": "heal", "name": "회복", "icon": "plus", "step": 0.2, "costs": [80, 160, 280],
		"text": "회복 +%d%%", "desc": "챔피언과 보스를 잡을 때 체력을 더 회복한다"},
	{"id": "learn", "name": "배움", "icon": "book", "step": 0.04, "costs": [100, 200, 350],
		"text": "경험치 +%d%%", "desc": "경험치를 더 얻는다"},
	{"id": "supply", "name": "준비물", "icon": "shard", "step": 1.0, "costs": [50, 100, 180],
		"text": "시작 조각 +%d", "desc": "조각을 들고 판을 시작한다"},
	{"id": "revive", "name": "두 번째 숨", "icon": "restart", "step": 1.0, "costs": [900],
		"text": "부활 %d번", "desc": "쓰러지면 체력 30%로 한 번 다시 일어난다"},
]

static func find(id: String) -> Dictionary:
	for d in DEFS:
		if d["id"] == id:
			return d
	return {}

static func max_level(id: String) -> int:
	return (find(id)["costs"] as Array).size()

# 그 단계에서 얻는 양의 합 (체력 +20, 피해 +0.06 …)
static func amount(id: String, level: int) -> float:
	return float(find(id)["step"]) * level

static func effect_text(d: Dictionary, level: int) -> String:
	var v: float = float(d["step"]) * level
	return str(d["text"]) % roundi(v if float(d["step"]) >= 1.0 else v * 100.0)
