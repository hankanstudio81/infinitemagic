# pixel_effect_generator.gd
# 조합 확정 시 16x16~32x32 픽셀 텍스처를 공식으로 생성하고 캐시(Bake)한다.
# 매 프레임 계산하지 않는다: get_or_bake()는 레시피가 생성/변경될 때만 호출하고,
# 런타임 노드는 돌려받은 ImageTexture를 공유해서 그린다.
class_name PixelEffectGenerator
extends RefCounted

const MIN_SIZE := 8
const MAX_SIZE := 64
const TRANSPARENT := Color(0, 0, 0, 0)

# [기본색, 코어 발광색, 어두운 외곽색]
const ELEMENT_COLORS := {
	SpellCompiler.Element.FIRE:      [Color("ff6b1a"), Color("ffd166"), Color("9e1919")],
	SpellCompiler.Element.ICE:       [Color("5ce1e6"), Color("e0fbff"), Color("1b6ca8")],
	SpellCompiler.Element.LIGHTNING: [Color("ffe600"), Color("ffffff"), Color("7f5af0")],
	SpellCompiler.Element.EARTH:     [Color("a47148"), Color("d4a373"), Color("583101")],
	SpellCompiler.Element.WIND:      [Color("80ed99"), Color("e9fff0"), Color("22577a")],
	SpellCompiler.Element.SHADOW:    [Color("9d4edd"), Color("e0aaff"), Color("240046")],
}

# 화살·구체는 그려 둔 시트를 쓴다 (art/fx/spell_shots.py). 줄 = 원소, 칸 = 화살 2장 + 구체 2장.
const SHOT_SHEET: Texture2D = preload("res://assets/sprites/fx/spell_shots.png")
const SHOT_ROW := 17
const ARROW_CELL := Vector2i(24, 11)
const ORB_CELL := Vector2i(17, 17)
const SHOT_FRAMES := 2
const SHOT_PAD := 1 # 진화 외곽선이 들어갈 여백

static var _texture_cache: Dictionary = {}
static var _shot_sheet_img: Image

static func has_shot(form: int) -> bool:
	return form == SpellCompiler.Form.ARROW or form == SpellCompiler.Form.ORB

# 날아가는 투사체 텍스처: 프레임 SHOT_FRAMES장을 가로로 붙인 한 장 (Sprite2D.hframes로 넘긴다).
# 이중 원소는 첫 원소의 모양을 쓰고, 화살은 꼬리 쪽 절반의 기본색·어두운색을,
# 구체는 테두리(어두운색)를 둘째 원소 색으로 바꾼다.
static func get_shot(compiled_spell: Dictionary) -> ImageTexture:
	var key := _cache_key_for(compiled_spell) + "|SHOT"
	if _texture_cache.has(key):
		return _texture_cache[key]
	var cell_w := (ARROW_CELL.x if int(compiled_spell["form"]) == SpellCompiler.Form.ARROW else ORB_CELL.x) + SHOT_PAD * 2
	var cell_h := (ARROW_CELL.y if int(compiled_spell["form"]) == SpellCompiler.Form.ARROW else ORB_CELL.y) + SHOT_PAD * 2
	var img := Image.create(cell_w * SHOT_FRAMES, cell_h, false, Image.FORMAT_RGBA8)
	for f in range(SHOT_FRAMES):
		var cell := _shot_cell(compiled_spell, f)
		img.blit_rect(cell, Rect2i(0, 0, cell_w, cell_h), Vector2i(f * cell_w, 0))
	var tex := ImageTexture.create_from_image(img)
	_texture_cache[key] = tex
	return tex

static func _shot_cell(compiled_spell: Dictionary, frame: int) -> Image:
	if _shot_sheet_img == null:
		_shot_sheet_img = SHOT_SHEET.get_image()
		_shot_sheet_img.convert(Image.FORMAT_RGBA8)
	var elements: Array = compiled_spell.get("elements", [])
	var e1: int = int(elements[0]) if not elements.is_empty() else SpellCompiler.Element.SHADOW
	if not ELEMENT_COLORS.has(e1):
		e1 = SpellCompiler.Element.SHADOW
	var arrow := int(compiled_spell["form"]) == SpellCompiler.Form.ARROW
	var cell := ARROW_CELL if arrow else ORB_CELL
	var src := Vector2i(frame * ARROW_CELL.x if arrow else SHOT_FRAMES * ARROW_CELL.x + frame * ORB_CELL.x, e1 * SHOT_ROW)
	var out := Image.create(cell.x + SHOT_PAD * 2, cell.y + SHOT_PAD * 2, false, Image.FORMAT_RGBA8)
	out.blit_rect(_shot_sheet_img, Rect2i(src, cell), Vector2i(SHOT_PAD, SHOT_PAD))
	var pal1 := palette_for(elements, 0)
	if elements.size() > 1:
		var pal2 := palette_for(elements, 1)
		var base: Color = pal1[0]
		var dark: Color = pal1[2]
		for y in range(out.get_height()):
			for x in range(out.get_width()):
				if arrow and x * 2 >= out.get_width():
					continue
				var c := out.get_pixel(x, y)
				if c.a > 0.0:
					if arrow and c.is_equal_approx(base):
						out.set_pixel(x, y, pal2[0])
					elif c.is_equal_approx(dark):
						out.set_pixel(x, y, pal2[2] if arrow else pal2[0])
	var evo := int(compiled_spell.get("evolution", 0))
	if evo > 0:
		_evolve_outline(out, pal1, evo)
	return out

# UI 아이콘용: 투사체 첫 장을 정사각 칸 가운데에 놓는다
static func _shot_icon(compiled_spell: Dictionary, size: int) -> ImageTexture:
	var cell := _shot_cell(compiled_spell, 0)
	var k := maxi(1, size / maxi(cell.get_width(), cell.get_height()))
	if k > 1:
		cell.resize(cell.get_width() * k, cell.get_height() * k, Image.INTERPOLATE_NEAREST)
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.blit_rect(cell, Rect2i(Vector2i.ZERO, cell.get_size()), (Vector2i(size, size) - cell.get_size()) / 2)
	return ImageTexture.create_from_image(img)

static func get_or_bake(compiled_spell: Dictionary, size: int = 16) -> ImageTexture:
	size = clampi(size, MIN_SIZE, MAX_SIZE)
	var key := _cache_key_for(compiled_spell) + "|S" + str(size)
	if _texture_cache.has(key):
		return _texture_cache[key]

	if size >= 32 and has_shot(int(compiled_spell.get("form", SpellCompiler.Form.ARROW))):
		var icon := _shot_icon(compiled_spell, size)
		_texture_cache[key] = icon
		return icon

	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(TRANSPARENT)

	var elements: Array = compiled_spell.get("elements", [])
	var form: int = int(compiled_spell.get("form", SpellCompiler.Form.ARROW))
	var has_overload: bool = (compiled_spell.get("risk_tags", []) as Array).has("OVERLOAD_RISK")

	var primary_pal := palette_for(elements, 0)
	var secondary_pal := palette_for(elements, 1)
	var cx := (size - 1) * 0.5
	var cy := (size - 1) * 0.5
	var scale := size / 16.0 # 공식 상수는 16px 기준, 큰 텍스처는 비례 확대

	for y in range(size):
		for x in range(size):
			var dx := (x - cx) / scale
			var dy := (y - cy) / scale
			var norm_dist := sqrt(dx * dx + dy * dy) / 8.0

			var pixel_color := _sample_formula(form, x, y, dx, dy, norm_dist, primary_pal, secondary_pal, has_overload)
			if pixel_color.a > 0.0:
				img.set_pixel(x, y, pixel_color)

	var evo := int(compiled_spell.get("evolution", 0))
	if evo > 0:
		_evolve_outline(img, primary_pal, evo)

	var tex := ImageTexture.create_from_image(img)
	_texture_cache[key] = tex
	return tex

# 원소 배열에서 idx번째 팔레트. 없거나 잘못된 값이면 첫 원소 → 그림자 순으로 대체.
static func palette_for(elements: Array, idx: int) -> Array:
	if idx < elements.size() and ELEMENT_COLORS.has(int(elements[idx])):
		return ELEMENT_COLORS[int(elements[idx])]
	if idx > 0:
		return palette_for(elements, 0)
	return ELEMENT_COLORS[SpellCompiler.Element.SHADOW]

# cache_key가 없는 딕셔너리끼리 "default" 하나를 공유해 엉뚱한 텍스처가 나오지 않도록,
# 시각에 영향을 주는 값(형태/원소/과부하)으로 대체 키를 만든다.
static func _cache_key_for(compiled_spell: Dictionary) -> String:
	if compiled_spell.has("cache_key"):
		return str(compiled_spell["cache_key"])
	var risk: Array = compiled_spell.get("risk_tags", [])
	return "V|F%s|E%s|O%d" % [
		str(compiled_spell.get("form", SpellCompiler.Form.ARROW)),
		str(compiled_spell.get("elements", [])),
		1 if risk.has("OVERLOAD_RISK") else 0,
	]

# dx, dy, norm_dist는 16px 기준 좌표계(중심 0, 반지름 8)로 정규화되어 들어온다.
static func _sample_formula(
	form: int, x: int, y: int, dx: float, dy: float, norm_dist: float,
	pal1: Array, pal2: Array, overload: bool
) -> Color:
	var checker := ((x + y) % 2) == 0

	match form:
		SpellCompiler.Form.ARROW:
			# 오른쪽을 향하는 날카로운 화살 촉 공식
			if absf(dy) <= (6.0 - dx) * 0.45 and dx >= -6.5 and dx <= 5.0:
				if norm_dist < 0.25 or (overload and checker):
					return pal1[1] # 코어 발광
				return pal1[0] if checker else pal2[0]
		SpellCompiler.Form.ORB, SpellCompiler.Form.ZONE, SpellCompiler.Form.AURA:
			# 동심원 코어 + 외곽 노이즈 느낌의 픽셀 원 공식
			if norm_dist <= 0.35:
				return pal1[1]
			elif norm_dist <= 0.78:
				if overload and (x * 3 + y * 5) % 4 == 0:
					return pal1[1]
				return pal1[0] if checker else pal2[0]
			elif norm_dist <= 0.95 and (x * 7 + y * 13) % 3 == 0:
				return pal2[2]
		SpellCompiler.Form.WAVE:
			# 오른쪽으로 퍼지는 초승달(부채꼴 파동) 공식
			var r := norm_dist
			if dx > -1.0 and r >= 0.55 and r <= 0.95 and absf(dy) <= dx + 4.0:
				if r <= 0.7:
					return pal1[1]
				return pal1[0] if checker else pal2[0]
		_:
			# 소환 등 기본 마름모(다이아몬드) 공식
			var manhattan := absf(dx) + absf(dy)
			if manhattan <= 3.0:
				return pal1[1]
			elif manhattan <= 6.5:
				return pal1[0] if checker else pal2[0]

	return TRANSPARENT

# 진화한 주문: 1단계 = 코어색 1px 외곽선, 2단계 = 금색 외곽선 + 네 귀퉁이 반짝임.
# 베이크 시 한 번만 실행된다 (런타임 비용 없음).
const EVOLVE_GOLD := Color("ffd23f")
static func _evolve_outline(img: Image, pal: Array, evo: int) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var src := img.duplicate() as Image
	var oc: Color = EVOLVE_GOLD if evo >= 2 else Color(pal[1], 0.85)
	for y in range(h):
		for x in range(w):
			if src.get_pixel(x, y).a > 0.0:
				continue
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx: int = x + d.x
				var ny: int = y + d.y
				if nx >= 0 and ny >= 0 and nx < w and ny < h and src.get_pixel(nx, ny).a > 0.0:
					img.set_pixel(x, y, oc)
					break
	if evo >= 2:
		var m := maxi(1, w / 8)
		for p in [Vector2i(m, m), Vector2i(w - 1 - m, m), Vector2i(m, h - 1 - m), Vector2i(w - 1 - m, h - 1 - m)]:
			img.set_pixel(p.x, p.y, Color.WHITE)

static func cache_size() -> int:
	return _texture_cache.size()

static func clear_cache() -> void:
	_texture_cache.clear()
