# player.gd
# 주인공 마법사. 이동 + 체력/마나 + 스프라이트 시트 그리기만 담당하고, 시전은 SpellRuntime이 한다.
# 그리기: 시트 한 장(assets/sprites/player_wizard.png)에서 칸 하나를 draw_texture_rect_region으로 그린다.
#   노드 추가 없음. 칸·뒤집기·색이 바뀔 때만 queue_redraw() (대기 160~320ms, 이동 90ms마다 1회).
#   사양: doc/context/주인공-스프라이트-사양.md
class_name ArenaPlayer
extends Node2D

signal died

const SPEED := 110.0
const MAX_HP := 100.0
const MAX_MANA := 300.0
const MANA_REGEN := 110.0
const IFRAME := 0.5

# ---- 스프라이트 시트 (칸 32×27, 1줄 대기 10칸 / 2줄 이동 12칸)
const SHEET: Texture2D = preload("res://assets/sprites/player_wizard.png")
const CELL := Vector2(32, 27)
const PIVOT := Vector2(20, 25)     # 칸 안의 발밑(그림자 중심)
const FEET := Vector2(0, 9)        # 노드 원점(판정 중심) 기준 발밑 위치
const ORB := Vector2(8, -5)        # 노드 원점 기준 보주 중심 (오른쪽을 볼 때). 주문 발사 위치
# 대기 타임라인: 칸 번호와 유지 시간(초). 같은 그림은 한 칸만 두고 재사용한다.
const IDLE_CELLS: PackedInt32Array = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
const IDLE_TIMES: PackedFloat32Array = [0.16, 0.16, 0.16, 0.16, 0.32, 0.16, 0.16, 0.16, 0.16, 0.32]
const MOVE_CELLS := 12
const MOVE_TIME := 0.09
const TINT_NORMAL := Color(1, 1, 1, 1)
const TINT_HURT := Color(2.4, 0.75, 0.95, 1)   # 붉은 피격 틴트 (#ff4d6d 느낌, 밝게 곱해 어두운 로브에서도 보이게)
const TINT_BLINK := Color(1.6, 1.6, 1.6, 1)    # 무적 깜빡임
const TINT_DEAD := Color(0.55, 0.55, 0.6, 1)

var radius := 7.0 # 몸통 폭 약 14px
var hp := MAX_HP
var mana := MAX_MANA
var facing := Vector2.RIGHT
var arena_rect := Rect2(0, 0, 960, 640)
var dead := false
var god := false # 테스트용: 피해 무시 + 무한 마나
var autopilot := false # 테스트용: 적을 피해 자동 이동
var locked := false    # 마법 실험실: 제자리에 서 있는다
var enemies: EnemyManager
var touch: TouchControls # 모바일 가상 조이스틱 (없으면 키보드만)

var _iframe := 0.0
var _hurt_flash := 0.0
var _auto_t := 0.0
var _moving := false
var _anim_t := 0.0
var _step := 0          # 타임라인 위치
var _flip := false      # 왼쪽을 보는 중
var _cell := Vector2i(-1, -1) # 마지막으로 그린 칸 (열, 줄)
var _tint := TINT_NORMAL
var _drawn_flip := false

# 주문 발사 위치: 지팡이 보주
func cast_origin() -> Vector2:
	return global_position + Vector2(-ORB.x if _flip else ORB.x, ORB.y)

func _process(delta: float) -> void:
	if dead:
		return
	delta *= HitStop.scale
	mana = MAX_MANA if god else minf(MAX_MANA, mana + MANA_REGEN * delta)
	_iframe = maxf(0.0, _iframe - delta)
	_hurt_flash = maxf(0.0, _hurt_flash - delta)

	var dir := Vector2.ZERO if locked else (_autopilot_dir(delta) if autopilot else _input_dir())
	var moving := dir.length_squared() > 0.0
	if moving:
		facing = dir.normalized()
		if absf(dir.x) > 0.1:
			_flip = dir.x < 0.0 # 위아래로만 움직일 때는 보던 방향 유지
	position = (position + dir * SPEED * delta).clamp(arena_rect.position + Vector2(8, 8), arena_rect.end - Vector2(8, 8))
	_animate(delta, moving)

# 타임라인을 진행하고, 그릴 칸·뒤집기·색이 바뀐 경우에만 다시 그린다.
func _animate(delta: float, moving: bool) -> void:
	if moving != _moving:
		_moving = moving
		_anim_t = 0.0
		_step = 0
	_anim_t += delta
	var row := 1 if _moving else 0
	if _moving:
		while _anim_t >= MOVE_TIME:
			_anim_t -= MOVE_TIME
			_step = (_step + 1) % MOVE_CELLS
	else:
		while _anim_t >= IDLE_TIMES[_step]:
			_anim_t -= IDLE_TIMES[_step]
			_step = (_step + 1) % IDLE_CELLS.size()
	var col := _step if _moving else IDLE_CELLS[_step]
	var tint := TINT_NORMAL
	if _hurt_flash > 0.0:
		tint = TINT_HURT
	elif _iframe > 0.0 and int(_iframe * 20.0) % 2 == 0:
		tint = TINT_BLINK
	if col != _cell.x or row != _cell.y or _flip != _drawn_flip or tint != _tint:
		_cell = Vector2i(col, row)
		_drawn_flip = _flip
		_tint = tint
		queue_redraw()

func _input_dir() -> Vector2:
	var v := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	if Input.is_physical_key_pressed(KEY_A): v.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D): v.x += 1.0
	if Input.is_physical_key_pressed(KEY_W): v.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S): v.y += 1.0
	if touch:
		v += touch.direction
	return v.limit_length(1.0)

func _autopilot_dir(delta: float) -> Vector2:
	_auto_t += delta
	var center := arena_rect.get_center()
	# 아레나 중앙 주위를 크게 돌면서 가장 가까운 적과 반대 방향으로 살짝 회피
	var orbit := center + Vector2(cos(_auto_t * 0.5), sin(_auto_t * 0.5)) * 180.0
	var v := (orbit - position).normalized()
	if enemies:
		var near := enemies.nearest(position, 60.0)
		if near:
			v += (position - near.pos).normalized() * 1.5
	return v.normalized()

func take_damage(amount: float) -> void:
	if dead or god or _iframe > 0.0:
		return
	hp -= amount
	_iframe = IFRAME
	_hurt_flash = 0.15
	if hp <= 0.0:
		hp = 0.0
		dead = true
		_cell = Vector2i(IDLE_CELLS[0], 0) # 사망: 대기 첫 칸에서 정지, 회색 틴트
		_tint = TINT_DEAD
		queue_redraw()
		died.emit()

func heal(amount: float) -> void:
	if not dead:
		hp = minf(MAX_HP, hp + amount)

func can_pay(mana_cost: float, allow_blood: bool) -> bool:
	if god:
		return true
	return mana >= mana_cost or (allow_blood and hp > 10.0)

# keep = 다른 주문 몫으로 남겨 둘 마나 (체력으로 내는 주문이 남의 몫까지 쓰지 않게)
func spend(mana_cost: float, allow_blood: bool, keep := 0.0) -> bool:
	if god:
		return true
	if mana >= mana_cost + keep:
		mana -= mana_cost
		return true
	if allow_blood and hp > 10.0:
		# 피의 계약: 모자란 마나를 체력으로 대신 낸다 (마나 10당 체력 1)
		var paid := clampf(mana - keep, 0.0, mana_cost)
		var lack := mana_cost - paid
		mana -= paid
		hp -= lack * 0.1
		return true
	return false

func _draw() -> void:
	if _cell.x < 0:
		_cell = Vector2i(IDLE_CELLS[0], 0)
	var src := Rect2(Vector2(_cell) * CELL, CELL)
	# 발밑(PIVOT)이 FEET에 오도록. 왼쪽은 x축 뒤집기 (발밑 기준이라 위치가 흔들리지 않는다)
	draw_set_transform(FEET, 0.0, Vector2(-1.0 if _drawn_flip else 1.0, 1.0))
	draw_texture_rect_region(SHEET, Rect2(-PIVOT, CELL), src, TINT_DEAD if dead else _tint)
	draw_set_transform(Vector2.ZERO)
