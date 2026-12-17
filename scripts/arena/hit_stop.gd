# hit_stop.gd
# 짧은 히트스톱: 치명타·파쇄·대형 적 처치 순간 전투 월드를 몇 프레임 거의 멈춘다.
# Engine.time_scale은 건드리지 않는다 (테스트 배속·일시정지와 충돌하지 않게).
# 전투 시스템(적/주문/이펙트/팝업/젬/플레이어)이 delta에 HitStop.scale을 곱해 쓴다.
#
# 가드레일
#  - 최소 간격 MIN_GAP: 초당 수백 번 적중해도 '끊김'이 아니라 '박자'로 느껴지도록
#  - 과부하 게이지가 높을 때는 생략 (화면이 이미 꽉 찼을 때 멈추면 렉처럼 보인다)
class_name HitStop
extends RefCounted

const SLOW := 0.05      # 멈춤 중 시간 배율 (완전 0이면 상태가 굳어 보여서 아주 조금 흐르게)
const MIN_GAP := 0.22   # 히트스톱 사이 최소 간격(실시간 초)
const CRIT := 0.035
const SHATTER := 0.05
const BIG_KILL := 0.07

static var enabled := true
static var scale := 1.0
static var count := 0          # 발동 횟수 (테스트/디버그)
static var suppressed := false # 과부하로 생략 중
static var _left := 0.0
static var _gap := 0.0

static func request(duration: float) -> bool:
	if not enabled or suppressed or _gap > 0.0:
		return false
	_left = maxf(_left, duration)
	_gap = MIN_GAP
	scale = SLOW
	count += 1
	return true

# Arena._process에서 실제 경과 시간으로 매 프레임 호출
static func tick(real_delta: float) -> void:
	_gap = maxf(0.0, _gap - real_delta)
	if _left > 0.0:
		_left -= real_delta
		if _left <= 0.0:
			_left = 0.0
	scale = SLOW if _left > 0.0 else 1.0

static func reset() -> void:
	_left = 0.0
	_gap = 0.0
	scale = 1.0
	count = 0
