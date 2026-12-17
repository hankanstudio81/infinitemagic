# display_mode.gd
# 화면 모드: MOBILE(세로 360x640, 터치 UI) / DESKTOP(가로 640x360, 키보드 UI).
# - 처음 실행: 저장된 선택 → 없으면 기기 자동 감지(모바일 OS, 또는 터치스크린이 있는 웹 브라우저)
# - 실행 중 전환: Arena의 F2 키 / 화면 버튼(MODE). 선택은 user://settings.cfg에 저장된다.
# - 실행 인자: -- --mode=mobile | --mode=desktop (저장된 값보다 우선, 저장은 하지 않음)
class_name DisplayMode
extends RefCounted

enum Mode { MOBILE, DESKTOP }

const SETTINGS_PATH := "user://settings.cfg"

const SPEC := {
	Mode.MOBILE: {
		"name": "MOBILE",
		"base": Vector2i(360, 640),        # 기준 뷰포트 (stretch aspect=expand)
		"window": Vector2i(450, 800),      # 데스크톱에서 미리보기할 때 창 크기
		"arena": Rect2(0, 0, 720, 1280),   # 세로로 긴 아레나
		"spawn_radius": Vector2(220, 350), # 화면 밖 타원 반지름 (줌 1.0 기준, 줌을 키우면 그만큼 줄인다)
		"zoom": 1.0,                       # 기본 카메라 줌
		"orientation": DisplayServer.SCREEN_SENSOR_PORTRAIT,
	},
	Mode.DESKTOP: {
		"name": "DESKTOP",
		# 스팀 하드웨어 설문 기준 주 해상도: 1920x1080(약 50%), 2560x1440(약 22%).
		# 기준 640x360은 1080p에서 정확히 3배, 1440p에서 4배, 720p 2배, 4K 6배 → 어느 쪽이든 UI가 정수 배율로 선명하다.
		"base": Vector2i(640, 360),
		"window": Vector2i(1920, 1080),
		"arena": Rect2(0, 0, 1280, 720),   # 가로로 긴 아레나
		"spawn_radius": Vector2(360, 220),
		# 기본 줌 4/3: 1080p에서 월드 1px = 화면 4px (arena.set_zoom이 해상도별로 정수 픽셀 배율에 맞춰 보정)
		"zoom": 4.0 / 3.0,
		"orientation": DisplayServer.SCREEN_SENSOR_LANDSCAPE,
	},
}

static func detect() -> int:
	if OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return Mode.MOBILE
	if OS.has_feature("web") and DisplayServer.is_touchscreen_available():
		return Mode.MOBILE
	return Mode.DESKTOP

static func load_saved() -> int:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return -1
	var v := int(cfg.get_value("display", "mode", -1))
	return v if SPEC.has(v) else -1

# 카메라 줌: 모드별로 따로 저장 (0.5 단위 → 픽셀 배율이 정수로 떨어지게)
const ZOOM_MIN := 1.0
const ZOOM_MAX := 3.0
const ZOOM_STEP := 0.5

static func load_zoom(mode: int) -> float:
	var cfg := ConfigFile.new()
	var z: float = SPEC[mode]["zoom"]
	if cfg.load(SETTINGS_PATH) == OK:
		z = float(cfg.get_value("display", "zoom2_%d" % mode, z))
	return clampf(z, ZOOM_MIN, ZOOM_MAX)

static func save_zoom(mode: int, z: float) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("display", "zoom2_%d" % mode, z)
	cfg.save(SETTINGS_PATH)

static func save(mode: int) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH) # 다른 설정이 있으면 유지
	cfg.set_value("display", "mode", mode)
	cfg.save(SETTINGS_PATH)

static func from_cmdline() -> int:
	for a in OS.get_cmdline_user_args():
		if a == "--mode=mobile":
			return Mode.MOBILE
		if a == "--mode=desktop":
			return Mode.DESKTOP
	return -1

# 실행 인자 > 저장된 선택 > 자동 감지
static func initial() -> int:
	var m := from_cmdline()
	if m == -1:
		m = load_saved()
	if m == -1:
		m = detect()
	return m

# 루트 창의 기준 해상도/방향을 바꾼다. 웹·모바일에서는 창 크기는 건드리지 않는다.
static func apply(tree: SceneTree, mode: int) -> void:
	var spec: Dictionary = SPEC[mode]
	var win := tree.root
	win.content_scale_size = spec["base"]
	# PC: canvas_items → 실제 해상도(1080p 등)로 그려 글자·UI가 선명하고, 픽셀아트는 정수 줌으로 맞춘다.
	# 모바일: viewport → 360x640으로 그려 확대 (모바일 GPU 부담 최소)
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS if mode == Mode.DESKTOP else Window.CONTENT_SCALE_MODE_VIEWPORT
	if OS.has_feature("mobile"):
		DisplayServer.screen_set_orientation(spec["orientation"])
		return
	if DisplayServer.get_name() == "headless":
		return
	if OS.has_feature("web"):
		return # 웹은 브라우저/itch.io 캔버스 크기를 따른다 (전체화면은 버튼으로)
	if mode == Mode.DESKTOP and load_fullscreen():
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		return
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	var size: Vector2i = spec["window"]
	var screen := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
	# 화면보다 크면 비율 유지하며 줄인다
	var fit := minf(1.0, minf(screen.size.x * 0.95 / size.x, screen.size.y * 0.95 / size.y))
	size = Vector2i(int(size.x * fit), int(size.y * fit))
	DisplayServer.window_set_size(size)
	DisplayServer.window_set_position(screen.position + (screen.size - size) / 2)

# 전체화면 기본값: 모니터가 1920x1080 이하면 전체화면(스팀 게임 관례), 더 크면 1920x1080 창
static func load_fullscreen() -> bool:
	if OS.get_cmdline_user_args().has("--windowed"):
		return false
	if OS.get_cmdline_user_args().has("--fullscreen"):
		return true
	var def := true
	if DisplayServer.get_name() != "headless":
		def = DisplayServer.screen_get_size(DisplayServer.window_get_current_screen()).y <= 1080
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		return bool(cfg.get_value("display", "fullscreen", def))
	return def

static func save_fullscreen(on: bool) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("display", "fullscreen", on)
	cfg.save(SETTINGS_PATH)

static func mode_name(mode: int) -> String:
	return SPEC[mode]["name"]
