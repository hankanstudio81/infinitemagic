# player.gd
# 심플한 후드 마법사. 이동 + 체력/마나만 담당하고, 시전은 SpellRuntime이 한다.
class_name ArenaPlayer
extends Node2D

signal died

const SPEED := 110.0
const MAX_HP := 100.0
const MAX_MANA := 300.0
const MANA_REGEN := 110.0
const IFRAME := 0.5

var radius := 6.0
var hp := MAX_HP
var mana := MAX_MANA
var facing := Vector2.RIGHT
var arena_rect := Rect2(0, 0, 960, 640)
var dead := false
var god := false # 테스트용: 피해 무시 + 무한 마나
var autopilot := false # 테스트용: 적을 피해 자동 이동
var enemies: EnemyManager
var touch: TouchControls # 모바일 가상 조이스틱 (없으면 키보드만)

var _iframe := 0.0
var _hurt_flash := 0.0
var _auto_t := 0.0

func _process(delta: float) -> void:
	if dead:
		return
	delta *= HitStop.scale
	mana = MAX_MANA if god else minf(MAX_MANA, mana + MANA_REGEN * delta)
	_iframe = maxf(0.0, _iframe - delta)
	_hurt_flash = maxf(0.0, _hurt_flash - delta)

	var dir := _autopilot_dir(delta) if autopilot else _input_dir()
	if dir.length_squared() > 0.0:
		facing = dir.normalized()
	position = (position + dir * SPEED * delta).clamp(arena_rect.position + Vector2(8, 8), arena_rect.end - Vector2(8, 8))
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
		queue_redraw()
		died.emit()

func heal(amount: float) -> void:
	if not dead:
		hp = minf(MAX_HP, hp + amount)

func can_pay(mana_cost: float, allow_blood: bool) -> bool:
	if god:
		return true
	return mana >= mana_cost or (allow_blood and hp > 10.0)

func spend(mana_cost: float, allow_blood: bool) -> bool:
	if god:
		return true
	if mana >= mana_cost:
		mana -= mana_cost
		return true
	if allow_blood and hp > 10.0:
		# 피의 계약: 모자란 마나를 체력으로 대신 낸다 (마나 10당 체력 1)
		var lack := mana_cost - mana
		mana = 0.0
		hp -= lack * 0.1
		return true
	return false

func _draw() -> void:
	# 몸(로브) + 후드 + 빛나는 눈. 캐릭터는 단순하게, 화려함은 이펙트 몫.
	var robe := Color("2b2140") if _hurt_flash <= 0.0 else Color("ff4d6d")
	if dead:
		robe = Color("3a3a3a")
	var blink := _iframe > 0.0 and int(_iframe * 20.0) % 2 == 0
	if blink:
		robe = robe.lightened(0.4)
	draw_rect(Rect2(-5, -2, 10, 9), robe)
	draw_rect(Rect2(-4, -8, 8, 7), robe.darkened(0.25))
	draw_rect(Rect2(-3, -7, 6, 1), Color("140c22"))
	var eye_x := 1.0 if facing.x >= 0.0 else -2.0
	draw_rect(Rect2(eye_x - 1, -5, 1, 1), Color("e0aaff"))
	draw_rect(Rect2(eye_x + 1, -5, 1, 1), Color("e0aaff"))
	draw_rect(Rect2(-6, 7, 12, 1), Color(0, 0, 0, 0.35)) # 그림자
