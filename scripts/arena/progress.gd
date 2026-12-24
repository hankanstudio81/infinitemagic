# progress.gd
# 판이 끝나도 남는 진행: 별가루(반복해서 버는 재화)와 깨달음(계정에서 한 번씩만 얻는 점수).
#   - 저장: user://progress.cfg (화면 설정 settings.cfg와 분리, 버전 번호 포함)
#   - 저장 시점: 보스 처치, 판 종료, 앱이 뒤로 갈 때. 매 프레임/매 적중 경로에서는 부르지 않는다.
#   - 한 판의 집계는 Run이 맡고, settle()은 이미 준 몫을 뺀 차이만 더하므로 여러 번 불러도 중복되지 않는다.
class_name Progress
extends RefCounted

const SAVE_PATH := "user://progress.cfg"
const VERSION := 1

enum Difficulty { EASY, NORMAL, HARD }
const DIFFICULTY_NAMES: Array[String] = ["쉬움", "보통", "어려움"]
const DIFFICULTY_DUST: Array[float] = [0.8, 1.0, 1.5]

const DUST_PER_MINUTE := 10.0
const DUST_CHAMPION := 1
const DUST_BOSS := 25
const DUST_CLEAR := 100

const FINAL_BOSS := 8                                 # 한 판의 마지막 보스 = 클리어
const REACTIONS: Array[String] = ["STEAM", "SHATTER", "FIRESTORM", "LAVA", "THUNDERCLOUD", "PLASMA", "EROSION"]
const ELEMENT_COUNT := 6
const INSIGHT_MAX := 24                               # 보스 8 + 반응 7 + ★5 진화 6 + 난이도 3

# 한 판의 집계 (판마다 새로 만든다)
class Run:
	var seconds := 0.0
	var kills := 0
	var champions := 0
	var bosses := 0
	var evolved := 0          # ★5를 달성한 주 원소 비트
	var cleared := false
	var difficulty: int = Difficulty.NORMAL
	var assisted := false     # 테스트 기능을 쓴 판: 이후로는 보상을 주지 않는다
	var paid_dust := 0        # 이미 지급한 별가루
	var new_insights: Array[String] = []
	var new_best := false

var stardust := 0
var insights := {}            # 얻은 깨달음 키 → true
var upgrades := {}            # 업그레이드 id → 단계 (Upgrades.DEFS)
var runs := 0
var clears := 0
var best_time := 0.0
var save_failed := false

var _path := ""               # 비어 있으면 저장하지 않는다 (자동 테스트)
var _cfg := ConfigFile.new()  # 모르는 항목도 지우지 않도록 읽은 그대로 들고 있는다

# ---------------------------------------------------------------- 별가루 계산
static func dust_time(seconds: float) -> int:
	return floori(seconds / 60.0 * DUST_PER_MINUTE + 0.0001)

static func dust_for(run: Run) -> int:
	var base := dust_time(run.seconds) + run.champions * DUST_CHAMPION + run.bosses * DUST_BOSS
	if run.cleared:
		base += DUST_CLEAR
	return floori(base * DIFFICULTY_DUST[run.difficulty] + 0.0001)

# ---------------------------------------------------------------- 깨달음
func insight_points() -> int:
	return insights.size()

func _earn(key: String, run: Run) -> void:
	if insights.has(key):
		return
	insights[key] = true
	run.new_insights.append(key)

# ---------------------------------------------------------------- 업그레이드 (탑 화면에서만 바꾼다)
func upgrade_level(id: String) -> int:
	return int(upgrades.get(id, 0))

# 다음 단계의 값. 끝까지 올렸으면 -1
func upgrade_cost(id: String) -> int:
	var costs: Array = Upgrades.find(id)["costs"]
	var lv := upgrade_level(id)
	return int(costs[lv]) if lv < costs.size() else -1

func can_buy_any() -> bool:
	for d in Upgrades.DEFS:
		var cost := upgrade_cost(d["id"])
		if cost >= 0 and cost <= stardust:
			return true
	return false

func buy_upgrade(id: String) -> bool:
	var cost := upgrade_cost(id)
	if cost < 0 or cost > stardust:
		return false
	stardust -= cost
	upgrades[id] = upgrade_level(id) + 1
	save_file()
	return true

# 한 단계 내리고 그 단계에 쓴 별가루를 전부 돌려받는다
func refund_upgrade(id: String) -> bool:
	var lv := upgrade_level(id)
	if lv <= 0:
		return false
	stardust += int(Upgrades.find(id)["costs"][lv - 1])
	upgrades[id] = lv - 1
	save_file()
	return true

# ---------------------------------------------------------------- 정산
# 지금까지 번 몫 가운데 아직 안 준 것만 지급하고, 바뀐 것이 있으면 저장한다.
# counters: SpellRuntime.counters (이번 판에 일어난 원소 반응 횟수)
func settle(run: Run, counters: Dictionary, finished := false) -> void:
	if run.assisted:
		return
	var changed := finished
	var due := dust_for(run) - run.paid_dust
	if due > 0:
		stardust += due
		run.paid_dust += due
		changed = true
	var before := insights.size()
	for i in range(1, mini(run.bosses, FINAL_BOSS) + 1):
		_earn("boss_%d" % i, run)
	for r in REACTIONS:
		if int(counters.get("reaction_" + r, 0)) > 0:
			_earn("react_" + r, run)
	for e in range(ELEMENT_COUNT):
		if run.evolved & (1 << e):
			_earn("evolve_%d" % e, run)
	if run.cleared:
		for d in range(run.difficulty + 1): # 어려운 난이도를 깨면 아래 난이도 점수도 함께
			_earn("clear_%d" % d, run)
	if insights.size() != before:
		changed = true
	if run.seconds > best_time:
		best_time = run.seconds
		run.new_best = true
	if finished:
		runs += 1
		if run.cleared:
			clears += 1
	if changed:
		save_file()

# ---------------------------------------------------------------- 저장
func load_file(path: String) -> void:
	_path = path
	_cfg = ConfigFile.new()
	var tmp := path + ".tmp"
	# 저장 도중 꺼져 임시 파일만 남았으면 그것을 쓴다
	var src := path if FileAccess.file_exists(path) or not FileAccess.file_exists(tmp) else tmp
	if FileAccess.file_exists(src) and _cfg.load(src) != OK:
		# 읽을 수 없는 파일은 덮어쓰지 않고 옆으로 옮겨 둔다
		push_warning("progress file is unreadable, kept as .broken: " + src)
		DirAccess.rename_absolute(src, path + ".broken")
		_cfg = ConfigFile.new()
	stardust = maxi(0, int(_cfg.get_value("wallet", "stardust", 0)))
	insights.clear()
	for k: String in _cfg.get_value("wallet", "insights", PackedStringArray()):
		insights[k] = true
	upgrades.clear()
	var saved: Dictionary = _cfg.get_value("wallet", "upgrades", {})
	for d in Upgrades.DEFS:
		var lv := clampi(int(saved.get(d["id"], 0)), 0, (d["costs"] as Array).size())
		if lv > 0:
			upgrades[d["id"]] = lv
	runs = int(_cfg.get_value("record", "runs", 0))
	clears = int(_cfg.get_value("record", "clears", 0))
	best_time = float(_cfg.get_value("record", "best_time", 0.0))

func save_file() -> void:
	if _path == "":
		return
	_cfg.set_value("meta", "version", VERSION)
	_cfg.set_value("wallet", "stardust", stardust)
	_cfg.set_value("wallet", "insights", PackedStringArray(insights.keys()))
	_cfg.set_value("wallet", "upgrades", upgrades)
	_cfg.set_value("record", "runs", runs)
	_cfg.set_value("record", "clears", clears)
	_cfg.set_value("record", "best_time", best_time)
	# 임시 파일에 다 쓴 뒤 바꿔치기: 쓰는 도중 꺼져도 이전 저장이 남는다
	var tmp := _path + ".tmp"
	save_failed = _cfg.save(tmp) != OK or DirAccess.rename_absolute(tmp, _path) != OK
	if save_failed:
		push_warning("could not save progress: " + _path)

static func time_text(seconds: float) -> String:
	return "%02d:%02d" % [floori(seconds / 60.0), int(seconds) % 60]
