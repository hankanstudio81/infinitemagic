# arena_floor.gd
# 바닥 타일을 한 번만 그린다 (_draw 결과는 queue_redraw 전까지 캐시됨).
class_name ArenaFloor
extends Node2D

const TILE := 16

var rect := Rect2(0, 0, 960, 640)

func _draw() -> void:
	var a := Color("1a1626")
	var b := Color("1e1a2c")
	var crack := Color("272238")
	var cols := int(rect.size.x / TILE)
	var rows := int(rect.size.y / TILE)
	for y in rows:
		for x in cols:
			var p := rect.position + Vector2(x * TILE, y * TILE)
			draw_rect(Rect2(p, Vector2(TILE, TILE)), a if (x + y) % 2 == 0 else b)
			# 고정 해시로 군데군데 돌 틈 무늬
			var h := (x * 73856093) ^ (y * 19349663)
			if h % 7 == 0:
				draw_rect(Rect2(p + Vector2(h % 11, (h >> 3) % 11), Vector2(3, 1)), crack)
	# 아레나 테두리
	draw_rect(rect.grow(2.0), Color("5a189a"), false, 2.0)
