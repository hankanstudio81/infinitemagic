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

# 장판·오라 무늬 조각과 정령 (art/fx/spell_area.py). 원소마다 16px 한 줄.
const AREA_SHEET: Texture2D = preload("res://assets/sprites/fx/spell_area.png")
const DECAL := 16              # 바닥 무늬 A(0,16) B(32,48)
const EDGE_X := 64             # 테두리 조각 8x16 두 장, 바닥이 원둘레에 닿는다
const SPIRIT_X := 80
const AREA_FRAMES := 2
const AREA_PAD := 10           # 테두리 조각이 원 밖으로 솟는 여백
const AREA_MIN_R := 10
const AREA_MAX_R := 96         # 이보다 큰 반경은 이 크기로 굽고 확대한다 (VRAM 상한 약 360KB)
const ZONE_FILL := 0.22
const AURA_FILL := 0.07        # 오라는 안쪽을 거의 비워 캐릭터와 적이 보이게 한다
static var _area_sheet_img: Image

static func has_area(form: int) -> bool:
	return form == SpellCompiler.Form.ZONE or form == SpellCompiler.Form.AURA

static func area_radius(radius: float) -> int:
	return clampi(roundi(radius), AREA_MIN_R, AREA_MAX_R)

static func _area_sheet() -> Image:
	if _area_sheet_img == null:
		_area_sheet_img = AREA_SHEET.get_image()
		_area_sheet_img.convert(Image.FORMAT_RGBA8)
	return _area_sheet_img

static func _element_at(elements: Array, idx: int) -> int:
	var e: int = SpellCompiler.Element.SHADOW
	if not elements.is_empty():
		e = int(elements[mini(idx, elements.size() - 1)])
	return e if ELEMENT_COLORS.has(e) else int(SpellCompiler.Element.SHADOW)

# 장판·오라 바닥 그림: 실제 반경 그대로 두 장을 가로로 붙여 굽는다. 픽셀 반복문 대신
# 조각 붙이기(blend_rect)와 줄 채우기(fill_rect)만 써서 조합 확정 순간에 끊기지 않게 한다.
# 이중 원소는 무늬와 테두리 조각을 두 원소가 번갈아 쓴다.
static func get_area(compiled_spell: Dictionary, r := -1) -> ImageTexture:
	var form := int(compiled_spell["form"])
	var elements: Array = compiled_spell.get("elements", [])
	var evo := int(compiled_spell.get("evolution", 0))
	if r < 0:
		r = area_radius(compiled_spell["radius"])
	var key := "AREA|%d|%s|%d|%d" % [form, elements, r, evo]
	if _texture_cache.has(key):
		return _texture_cache[key]
	var e1 := _element_at(elements, 0)
	var e2 := _element_at(elements, 1)
	var aura := form == SpellCompiler.Form.AURA
	var c := r + AREA_PAD
	var cell := c * 2
	var img := Image.create(cell * AREA_FRAMES, cell, false, Image.FORMAT_RGBA8)
	var sheet := _area_sheet()
	var pal := palette_for(elements, 0)
	var fill := Color(pal[0], AURA_FILL if aura else ZONE_FILL)
	var rim := Color(pal[0], 0.6) if evo == 0 else (EVOLVE_GOLD if evo >= 2 else pal[1] as Color)
	for f in range(AREA_FRAMES):
		var ox := f * cell
		# 바탕과 1px 테두리: 줄마다 폭을 구해 채운다
		var prev := 0
		for i in range(r):
			var half := roundi(sqrt(float(r * r) - (r - i - 0.5) * (r - i - 0.5)))
			var edge_w := maxi(1, half - prev)
			for y: int in [c - r + i, c + r - 1 - i]:
				img.fill_rect(Rect2i(ox + c - half, y, half * 2, 1), rim)
				if half > edge_w:
					img.fill_rect(Rect2i(ox + c - half + edge_w, y, (half - edge_w) * 2, 1), fill)
			prev = half
		# 바닥 무늬: 해바라기 배열로 고르게 놓는다 (난수 없음)
		var n := maxi(2, r / 7) if aura else maxi(1, r * r / 230)
		for i in range(n):
			var a := i * TAU / n + 0.3 if aura else i * 2.39996 + 0.6
			var d := r * 0.8 if aura else r * 0.8 * sqrt((i + 0.5) / n)
			var kind := 1 if aura else i & 1
			var src := Rect2i((kind * 2 + ((f + i / 2) & 1)) * DECAL, (e2 if i & 1 else e1) * DECAL, DECAL, DECAL)
			img.blend_rect(sheet, src, Vector2i(ox + c + roundi(cos(a) * d) - DECAL / 2, c + roundi(sin(a) * d) - DECAL / 2))
		# 테두리 조각: 위쪽부터 양옆으로 내려오며 붙여 앞쪽 조각이 위에 오게 한다
		var m := maxi(6, int(TAU * r / (12.0 if aura else 17.0)))
		for i in range(m):
			var side := 1.0 if i & 1 else -1.0
			var a := -PI * 0.5 + side * float((i + 1) / 2) * TAU / m
			var src := Rect2i(EDGE_X + ((f + i / 2) & 1) * 8, (e2 if (i / 2) & 1 else e1) * DECAL, 8, DECAL)
			img.blend_rect(sheet, src, Vector2i(ox + c + roundi(cos(a) * r) - 4, c + roundi(sin(a) * r) - DECAL + 2))
	var tex := ImageTexture.create_from_image(img)
	_texture_cache[key] = tex
	return tex

# 소환 정령 두 장. 이중 원소는 어두운 부분이 둘째 원소 색이 된다.
static func get_spirit(compiled_spell: Dictionary) -> ImageTexture:
	var elements: Array = compiled_spell.get("elements", [])
	var evo := int(compiled_spell.get("evolution", 0))
	var key := "SPIRIT|%s|%d" % [elements, evo]
	if _texture_cache.has(key):
		return _texture_cache[key]
	var w := DECAL + SHOT_PAD * 2
	var img := Image.create(w * AREA_FRAMES, w, false, Image.FORMAT_RGBA8)
	var pal := palette_for(elements, 0)
	for f in range(AREA_FRAMES):
		var one := Image.create(w, w, false, Image.FORMAT_RGBA8)
		one.blit_rect(_area_sheet(), Rect2i(SPIRIT_X + f * DECAL, _element_at(elements, 0) * DECAL, DECAL, DECAL), Vector2i(SHOT_PAD, SHOT_PAD))
		if elements.size() > 1:
			var dark: Color = pal[2]
			var pal2 := palette_for(elements, 1)
			for y in range(w):
				for x in range(w):
					var px := one.get_pixel(x, y)
					if px.a > 0.0 and px.is_equal_approx(dark):
						one.set_pixel(x, y, pal2[0])
		if evo > 0:
			_evolve_outline(one, pal, evo)
		img.blit_rect(one, Rect2i(0, 0, w, w), Vector2i(f * w, 0))
	var tex := ImageTexture.create_from_image(img)
	_texture_cache[key] = tex
	return tex

# 파동 아이콘: 이펙트 시트의 첫 장(위쪽 절반 20x16)을 위아래로 이어 붙인다
static func _wave_icon(compiled_spell: Dictionary, size: int) -> ImageTexture:
	var sheet := VfxPool.SHEET.get_image()
	sheet.convert(Image.FORMAT_RGBA8)
	var elements: Array = compiled_spell.get("elements", [])
	var one := Image.create(20, 32, false, Image.FORMAT_RGBA8)
	for k in range(mini(elements.size(), 2)):
		var cell := _element_at(elements, k) * VfxPool.WAVE_FRAMES
		var at := Vector2i(VfxPool.WAVE_ORIGIN) + Vector2i(cell % VfxPool.WAVE_COLS, cell / VfxPool.WAVE_COLS) * Vector2i(VfxPool.WAVE_CELL)
		var half := sheet.get_region(Rect2i(at + Vector2i(0, 20), Vector2i(20, 16)))
		var sz := Vector2i(20, 16)
		if k == 1: # 둘째 원소는 안쪽에 작게 (전투 중 파동과 같은 모양)
			sz = Vector2i(Vector2(sz) * VfxPool.DUAL_WAVE_SCALE)
			half.resize(sz.x, sz.y, Image.INTERPOLATE_NEAREST)
		one.blend_rect(half, Rect2i(Vector2i.ZERO, sz), Vector2i(0, 16 - sz.y))
		half.flip_y()
		one.blend_rect(half, Rect2i(Vector2i.ZERO, sz), Vector2i(0, 16))
	var evo := int(compiled_spell.get("evolution", 0))
	if evo > 0:
		_evolve_outline(one, palette_for(compiled_spell.get("elements", []), 0), evo)
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.blit_rect(one, Rect2i(0, 0, 20, 32), Vector2i((size - 20) / 2, (size - 32) / 2))
	return ImageTexture.create_from_image(img)

# UI 아이콘: 첫 장의 가운데를 잘라 정사각 칸에 맞춘다
static func _strip_icon(tex: ImageTexture, size: int, crop: int) -> ImageTexture:
	var h := tex.get_height()
	var w := mini(crop, h)
	var one := tex.get_image().get_region(Rect2i((h - w) / 2, (h - w) / 2, w, w))
	var k := maxi(1, size / w)
	one.resize(w * k, w * k, Image.INTERPOLATE_NEAREST)
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.blit_rect(one, Rect2i(0, 0, w * k, w * k), Vector2i.ONE * ((size - w * k) / 2))
	return ImageTexture.create_from_image(img)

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

	if size >= 32:
		var icon: ImageTexture = null
		var icon_form := int(compiled_spell.get("form", SpellCompiler.Form.ARROW))
		if has_shot(icon_form):
			icon = _shot_icon(compiled_spell, size)
		elif has_area(icon_form):
			icon = _strip_icon(get_area(compiled_spell, AREA_MIN_R), size, 32)
		elif icon_form == SpellCompiler.Form.SUMMON:
			icon = _strip_icon(get_spirit(compiled_spell), size, DECAL)
		elif icon_form == SpellCompiler.Form.WAVE:
			icon = _wave_icon(compiled_spell, size)
		if icon:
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
