# arena_floor.gd
# 바닥 타일을 한 번만 그린다 (_draw 결과는 queue_redraw 전까지 캐시됨).
class_name ArenaFloor
extends Node2D

const TILE := 16

var rect := Rect2(0, 0, 960, 640)

# 타일 시트 (16x16 × 8): 0·1 기본 두 톤, 2·3 결, 4 금, 5 자갈, 6 이끼, 7 룬
const SHEET: Texture2D = preload("res://assets/sprites/tiles/floor.png")

func _draw() -> void:
	var cols := int(rect.size.x / TILE)
	var rows := int(rect.size.y / TILE)
	var size := Vector2(TILE, TILE)
	for y in rows:
		for x in cols:
			var p := rect.position + Vector2(x * TILE, y * TILE)
			# 체크무늬 두 톤 + 고정 해시로 군데군데 무늬 타일 (드물수록 눈에 덜 띄게)
			var v := (x + y) % 2
			var h := absi((x * 73856093) ^ (y * 19349663))
			var r := h % 29
			if r < 3:
				v = 2 + v
			elif r == 3:
				v = 4
			elif r == 4:
				v = 5
			elif r == 5:
				v = 6
			elif r == 6 and h % 5 == 0:
				v = 7
			draw_texture_rect_region(SHEET, Rect2(p, size), Rect2(v * TILE, 0, TILE, TILE))
	# 아레나 테두리
	draw_rect(rect.grow(2.0), Color("5a189a"), false, 2.0)
