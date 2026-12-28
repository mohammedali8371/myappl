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
	# ---- v3.1.0: joystick directions are screen-space correct ----
	# For several camera yaws, project where each stick direction moves the
	# player: up must go UP on screen (away from camera), right must go
	# RIGHT on screen. This is the exact bug reported on the phone.
	g._setup_level(1)
	for yaw in [0.0, 0.25, 0.9, PI, -2.0, 2.7]:
		g.cam_yaw = yaw
		g.cam_pitch = 0.62
		g.player_pos = Vector3(0, 0, 2)
		g._update_camera(0.0)
		await get_tree().process_frame
		var base: Vector2 = g.camera.unproject_position(g.player_pos + Vector3(0, 1, 0))
		var up_dir: Vector3 = g.input_direction(Vector2(0, -1))
		var right_dir: Vector3 = g.input_direction(Vector2(1, 0))
		var down_dir: Vector3 = g.input_direction(Vector2(0, 1))
		var left_dir: Vector3 = g.input_direction(Vector2(-1, 0))
		var up_px: Vector2 = g.camera.unproject_position(g.player_pos + Vector3(0, 1, 0) + up_dir * 3.0)
		var right_px: Vector2 = g.camera.unproject_position(g.player_pos + Vector3(0, 1, 0) + right_dir * 3.0)
		check(up_px.y < base.y - 5.0, "stick up = screen up yaw=%.2f" % yaw)
		check(right_px.x > base.x + 5.0, "stick right = screen right yaw=%.2f" % yaw)
		check(down_dir.is_equal_approx(-up_dir), "stick down opposite yaw=%.2f" % yaw)
		check(left_dir.is_equal_approx(-right_dir), "stick left opposite yaw=%.2f" % yaw)
		check(absf(up_dir.dot(right_dir)) < 0.01, "stick axes perpendicular yaw=%.2f" % yaw)
	# default view: stick up heads toward the house (-Z), right heads +X
	g.cam_yaw = 0.0
	check(g.input_direction(Vector2(0, -1)).z < -0.99, "default stick up toward house")
	check(g.input_direction(Vector2(1, 0)).x > 0.99, "default stick right is +X")
	# ---- v3.1.0: physical walk street -> door -> rooms -> back out ----
	# Steer with the real joystick path (_update_player + collision sliding),
	# converting each waypoint direction into stick input for a fixed camera.
	g._setup_level(1)
	g.cam_yaw = 0.0
	g.player_pos = Vector3(0, 0, 3.0)
	var waypoints := [
		Vector3(0, 0, -8.6),     # through the wide front door, into the house
		Vector3(-3.8, 0, -10.4), # living room toward hall door
		Vector3(-3.8, 0, -13.0), # through hall door
		Vector3(-5.4, 0, -13.0), # along hall
		Vector3(-5.4, 0, -16.4), # through bedroom door
		Vector3(-5.4, 0, -13.0), # back to hall
		Vector3(-3.8, 0, -13.0),
		Vector3(-3.8, 0, -10.4),
		Vector3(0, 0, -8.6),
		Vector3(0, 0, 3.0),      # back out to the street
	]
	var look := Vector3(-sin(g.cam_yaw), 0, -cos(g.cam_yaw))
	var rightv := Vector3(-look.z, 0, look.x)
	for wi in range(waypoints.size()):
		var target: Vector3 = waypoints[wi]
		var reached := false
		for frame in range(60 * 12):
			var to: Vector3 = target - g.player_pos
			to.y = 0
			if to.length() < 0.45:
				reached = true
				break
			var dirn := to.normalized()
			# world direction -> stick vector (inverse of input_direction)
			g.joy_id = 7
			g.joy_vec = Vector2(dirn.dot(rightv), -dirn.dot(look))
			g._update_player(1.0 / 60.0)
			g._update_doors(1.0 / 60.0)
		check(reached, "walk waypoint %d reached (pos=%s)" % [wi, str(g.player_pos)])
		if wi == 0:
			check(g._inside_house(g.player_pos), "player physically inside house")
		if wi == 4:
			check(g.player_pos.z < -15.0, "player physically in bedroom")
	g.joy_id = -1
	g.joy_vec = Vector2.ZERO
	check(not g._inside_house(g.player_pos), "player walked back outside")
	# spawn faces the house and is outside, marker points at the door
	g._setup_level(1)
	check(not g._inside_house(g.player_pos), "spawn outside")
	check(g.objective_pos().z < -4.0, "objective is house door")
	g.loot = g.loot_target
	check(g.objective_pos().distance_to(g.CAR_POS) < 0.1, "objective switches to car")
	print("TESTS: %d checks, %d failures" % [checks, failures])
	get_tree().quit(1 if failures > 0 else 0)
