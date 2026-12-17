# perf_bench.gd
# 성능 기준 측정 (최적화 전후 비교용). 결과를 출력만 하고 항상 종료 코드 0.
#   Stress Test 로드아웃 + 무적 + 적 350마리 유지, 물리 프레임 600회 동안 시스템별 시간(µs) 평균/최악.
#   실행: Godot_v4.7-stable_win64_console.exe --headless --path . res://scenes/tests/perf_bench.tscn
extends Node

const FRAMES := 600
var arena: Arena
var _n := 0
var _sum := {}
var _worst := {}

func _ready() -> void:
	seed(12345)
	arena = (load("res://scenes/arena/arena.tscn") as PackedScene).instantiate()
	arena.autopilot = true
	add_child(arena)
	await get_tree().physics_frame
	arena.leveling = false
	arena.set_god(true)
	arena.set_loadout(SpellPresets.loadouts().size() - 1) # Stress Test
	arena.elapsed = 120.0 # 후반 스폰 구성(챔피언·대형 포함)
	arena.burst_spawn(300)

func _physics_process(_delta: float) -> void:
	if arena == null or arena.runtime == null:
		return
	if arena.enemies.alive_count < 300:
		arena.burst_spawn(300 - arena.enemies.alive_count)
	_n += 1
	if _n <= 60:
		return # 워밍업
	var t := {
		"enemy": arena.enemies.last_us, "spell": arena.runtime.last_us, "vfx": arena.vfx.last_us,
		"popup": arena.popups.last_us + arena.popups.draw_us,
	}
	var total := 0
	for k in t:
		_sum[k] = _sum.get(k, 0) + t[k]
		_worst[k] = maxi(_worst.get(k, 0), t[k])
		total += t[k]
	_sum["total"] = _sum.get("total", 0) + total
	_worst["total"] = maxi(_worst.get("total", 0), total)
	if _n >= FRAMES + 60:
		var parts: Array[String] = []
		for k in ["enemy", "spell", "vfx", "popup", "total"]:
			parts.append("%s avg %.0fus worst %dus" % [k, float(_sum[k]) / FRAMES, _worst[k]])
		print("PERF BENCH (%d frames, enemies %d): %s" % [FRAMES, arena.enemies.alive_count, " | ".join(parts)])
		get_tree().quit(0)
