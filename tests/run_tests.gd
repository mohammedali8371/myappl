extends Node
var failures := 0
var checks := 0
func check(cond: bool, name: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: ", name)
func _ready() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var g = scene.instantiate()
	add_child(g)
	await get_tree().process_frame
	await get_tree().process_frame
	for lv in range(1, 21):
		g._setup_level(lv)
		check(g.state == "playing", "level %d playing" % lv)
		check(g.loots.size() >= 5, "level %d loot" % lv)
		check(g.guards.size() >= 2, "level %d guards" % lv)
		check(g.cameras.size() >= 1, "level %d cameras" % lv)
		check(not g._collides(g.player_pos), "level %d spawn free" % lv)
		check(g._inside_house(Vector3(0, 0, -13)), "inside house")
		check(not g._inside_house(Vector3(0, 0, 4)), "outside house")
	# collision: wall blocks
	g._setup_level(1)
	check(g._collides(Vector3(-5, 0, -6)), "front wall solid")
	check(not g._collides(Vector3(0, 0, -6)), "door gap free")
	# movement into wall stops
	var p: Vector3 = g._move_actor(Vector3(-5, 0, -4.5), Vector3(0, 0, -3))
	check(p.z > -5.8, "movement blocked by wall")
	# LOS through wall blocked, open clear
	check(not g._los_clear(Vector3(-5, 1.5, -4), Vector3(-5, 1.5, -9)), "los blocked by wall")
	check(g._los_clear(Vector3(-5, 1.5, -8), Vector3(-5, 1.5, -10)), "los clear inside")
	# detection: guard sees player in front, not behind wall
	g.player_pos = Vector3(0, 0, 1.5)
	check(g._seen_by(Vector3(0, 0, -2), 0.0, 9.5, 0.62) > 0.0, "guard sees ahead")
	g.player_pos = Vector3(-5, 0, -9)
	check(g._seen_by(Vector3(-5, 0, -3), PI, 9.5, 0.62) == 0.0, "wall hides player")
	# collect loot
	g._setup_level(1)
	var l0: Dictionary = g.loots[0]
	g.player_pos = Vector3(l0["pos"].x, 0, l0["pos"].z)
	g._interact()
	check(g.loot > 0, "loot collected")
	# search spot
	var s0: Dictionary = g.search_spots[0]
	g.player_pos = s0["pos"] + Vector3(0.8, 0, 0.8)
	var before: int = g.loot
	g._interact()
	check(g.searching >= 0, "search started")
	for i in range(30):
		g._update_search(0.1)
	check(g.loot > before, "search gave loot")
	# hide
	g.hide_cooldown = 0
	g._hide()
	check(g.hide_timer > 0, "hide active")
	# escape win
	g.loot = g.loot_target
	g.player_pos = Vector3(19, 0, 8.5)
	g._check_escape()
	check(g.state == "won", "escape wins")
	check(g.stars >= 1 and g.stars <= 3, "stars range")
	# caught by detection
	g._setup_level(1)
	g.detection = 0.99
	g.player_pos = Vector3(0, 0, 1.5)
	g.guards[0]["pos"] = Vector3(0, 0, -1)
	g.guards[0]["yaw"] = 0.0
	for i in range(20):
		g._update_detection(0.1)
	check(g.state == "caught", "detection catches")
	# simulate frames all levels briefly
	for lv in [1, 5, 10, 20]:
		g._setup_level(lv)
		for i in range(60):
			g._update_guards(0.05)
			g._update_cameras(0.05)
			g._update_doors(0.05)
		check(true, "simulate level %d" % lv)
	print("TESTS: %d checks, %d failures" % [checks, failures])
	get_tree().quit(1 if failures > 0 else 0)
