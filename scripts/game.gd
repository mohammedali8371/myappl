extends Node3D
## Smart Thief v3.1.0 — realistic 3D house-burglary stealth, fully procedural.
## No image/model assets: every mesh, texture and character is generated in
## code, which keeps the project (and the APK) very small.
## Third-person camera (drag right side), virtual joystick (left side),
## enter the house, search furniture, steal loot, avoid guards/cameras,
## escape to the car. Arabic / English, 20 levels, stars, local save.

const SAVE_PATH := "user://smart_thief_save.cfg"
const PLAYER_SPEED := 5.2
const SNEAK_SPEED := 3.0
const HOUSE := Rect2(-9, -20, 18, 14) # x, z, w, d of target house interior
const CAR_POS := Vector3(19, 0, 10.5)

var state := "menu" # menu / playing / paused / won / caught
var language := "ar"
var level := 1
var best_level := 1
var best_stars: Dictionary = {}
var elapsed := 0.0
var loot := 0
var loot_target := 800
var detection := 0.0
var peak_detection := 0.0
var hide_timer := 0.0
var hide_cooldown := 0.0
var toast := ""
var toast_time := 0.0
var stars := 0
var searching := -1
var search_progress := 0.0

var player_pos := Vector3(-6.5, 0, 3.8)
var player_yaw := 0.0
var walk_phase := 0.0
var moving := false
var cam_yaw := 0.25
var cam_pitch := 0.62

var colliders: Array[Rect2] = []      # solid AABBs in XZ
var wall_colliders: Array[Rect2] = [] # subset that blocks sight
var guards: Array = []                # dictionaries
var cameras: Array = []
var loots: Array = []                 # {pos, value, node, taken, label}
var search_spots: Array = []          # {pos, value, node, done}
var doors: Array = []                 # {node, pos, open}
var roof_nodes: Array = []
var objective_marker: Node3D
var objective_arrow: MeshInstance3D
var fan_node: Node3D
var fireplace_light: OmniLight3D
var player_node: Node3D
var player_parts := {}
var camera: Camera3D
var hud: Control
var world: Node3D
var mats := {}
var rng := RandomNumberGenerator.new()

# touch state
var joy_id := -1
var joy_origin := Vector2.ZERO
var joy_vec := Vector2.ZERO
var cam_id := -1
var cam_last := Vector2.ZERO
var shot_mode := ""
var shot_frames := 0

func _ready() -> void:
	rng.seed = 12345
	_load_progress()
	_make_materials()
	_build_environment()
	world = Node3D.new()
	add_child(world)
	_build_world()
	_build_player()
	camera = Camera3D.new()
	camera.fov = 62.0
	camera.far = 220.0
	add_child(camera)
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Control.new()
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.set_script(preload("res://scripts/hud.gd"))
	layer.add_child(hud)
	hud.set("game", self)
	_setup_level(1)
	state = "menu"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			shot_mode = a.trim_prefix("--shot=")
	if shot_mode != "":
		_apply_shot()

func _apply_shot() -> void:
	state = "playing"
	match shot_mode:
		"menu":
			state = "menu"
			player_pos = Vector3(-4, 0, 6)
			cam_yaw = 0.35
			cam_pitch = 0.5
		"street":
			player_pos = Vector3(-3, 0, 3.5)
			player_yaw = PI
			cam_yaw = 0.15
			cam_pitch = 0.55
		"house":
			player_pos = Vector3(-4.5, 0, -8.5)
			player_yaw = -0.7
			cam_yaw = 2.6
			cam_pitch = 0.85
		"bedroom":
			player_pos = Vector3(-5.5, 0, -16.5)
			player_yaw = 0.8
			cam_yaw = -2.4
			cam_pitch = 0.9
	_sync_player_node()
	_update_camera(0.0)

# ---------------------------------------------------------------- save
func _load_progress() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		best_level = clampi(int(cfg.get_value("progress", "best_level", 1)), 1, 20)
		language = str(cfg.get_value("settings", "language", "ar"))
		for i in range(1, 21):
			var s := int(cfg.get_value("stars", "level_%d" % i, 0))
			if s > 0:
				best_stars[i] = s

func _save_progress() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("progress", "best_level", best_level)
	cfg.set_value("settings", "language", language)
	for i in range(1, 21):
		cfg.set_value("stars", "level_%d" % i, int(best_stars.get(i, 0)))
	cfg.save(SAVE_PATH)

func _tr(ar: String, en: String) -> String:
	return ar if language == "ar" else en

# ------------------------------------------------------- procedural art
func _noise_tex(base: Color, vary: float, size: int = 128, freq: float = 0.08, seed_v: int = 7) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.seed = seed_v
	noise.frequency = freq
	for y in range(size):
		for x in range(size):
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var c := base.lerp(base.lightened(0.55), n * vary)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _plank_tex(base: Color, rows: int = 6, size: int = 128) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.seed = 31
	noise.frequency = 0.05
	var rh := size / rows
	for y in range(size):
		for x in range(size):
			var row := y / rh
			var grain := 0.5 + 0.5 * sin(float(x) * 0.35 + noise.get_noise_2d(float(x), float(y)) * 6.0)
			var c := base.lerp(base.lightened(0.35), grain * 0.45)
			if y % rh == 0 or (x + row * 37) % 64 == 0:
				c = base.darkened(0.45)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _tile_tex(base: Color, cells: int = 4, size: int = 128) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var cs := size / cells
	for y in range(size):
		for x in range(size):
			var c := base
			if (x / cs + y / cs) % 2 == 0:
				c = base.lightened(0.16)
			if x % cs < 2 or y % cs < 2:
				c = base.darkened(0.5)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _brick_tex(base: Color, size: int = 128) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.seed = 41
	noise.frequency = 0.12
	var bh := 16
	var bw := 42
	for y in range(size):
		for x in range(size):
			var row := y / bh
			var offset := (row % 2) * (bw / 2)
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var c := base.lerp(base.lightened(0.4), n * 0.5)
			if y % bh < 3 or (x + offset) % bw < 3:
				c = Color("#b8ab98")
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _siding_tex(base: Color, size: int = 128) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.seed = 23
	noise.frequency = 0.07
	for y in range(size):
		for x in range(size):
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var c := base.lerp(base.lightened(0.3), n * 0.35)
			var band := y % 18
			if band < 2:
				c = base.darkened(0.42)
			elif band < 5:
				c = c.lightened(0.12)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _shingle_tex(base: Color, size: int = 128) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.seed = 53
	noise.frequency = 0.15
	var rh := 20
	var sw := 30
	for y in range(size):
		for x in range(size):
			var row := y / rh
			var offset := (row % 2) * (sw / 2)
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var c := base.lerp(base.lightened(0.45), n * 0.55)
			if y % rh < 3 or (x + offset) % sw < 2:
				c = base.darkened(0.5)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _slab_tex(base: Color, size: int = 128) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.seed = 67
	noise.frequency = 0.18
	for y in range(size):
		for x in range(size):
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var c := base.lerp(base.lightened(0.35), n * 0.4)
			if x % 64 < 3 or y % 64 < 3:
				c = base.darkened(0.45)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _rug_tex(base: Color, size: int = 128) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.seed = 71
	noise.frequency = 0.25
	for y in range(size):
		for x in range(size):
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var c := base.lerp(base.lightened(0.35), n * 0.4)
			var edge := mini(mini(x, size - 1 - x), mini(y, size - 1 - y))
			if edge < 7:
				c = Color("#c9a45b")
			elif edge < 13:
				c = base.darkened(0.35)
			elif (x / 16 + y / 16) % 2 == 0 and edge > 24:
				c = c.lightened(0.1)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _mat(name: String, color: Color, rough: float = 0.9, metal: float = 0.0,
		tex: Texture2D = null, uv_scale: float = 1.0, emission: Color = Color(0, 0, 0), e_energy: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if tex:
		m.albedo_texture = tex
		m.uv1_scale = Vector3(uv_scale, uv_scale, uv_scale)
	if e_energy > 0.0:
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = e_energy
	mats[name] = m
	return m

func _make_materials() -> void:
	var asphalt := _noise_tex(Color("#2b2f36"), 0.5, 128, 0.22, 3)
	var grass := _noise_tex(Color("#1f4527"), 0.55, 128, 0.16, 5)
	var concrete := _noise_tex(Color("#7e858c"), 0.3, 128, 0.1, 17)
	var wall_ext := _noise_tex(Color("#c9b18c"), 0.28, 128, 0.06, 9)
	var wall_in := _noise_tex(Color("#e6ddcb"), 0.18, 128, 0.05, 11)
	var wood_floor := _plank_tex(Color("#8a5a33"), 6)
	var wood_dark := _plank_tex(Color("#5d3d22"), 4)
	var roof_tex := _plank_tex(Color("#6e3a30"), 10)
	var carpet := _noise_tex(Color("#7a2e3a"), 0.4, 128, 0.2, 13)
	var marble := _tile_tex(Color("#cfd4d6"), 4)
	_mat("asphalt", Color.WHITE, 0.96, 0, asphalt, 14)
	_mat("grass", Color.WHITE, 1.0, 0, grass, 16)
	_mat("concrete", Color.WHITE, 0.95, 0, concrete, 8)
	_mat("wall_ext", Color.WHITE, 0.92, 0, wall_ext, 2)
	_mat("wall_ext2", Color("#b8c4c9"), 0.92, 0, wall_ext, 2)
	_mat("wall_in", Color.WHITE, 0.94, 0, wall_in, 2)
	_mat("wall_accent", Color("#7d9b8a"), 0.94, 0, wall_in, 2)
	_mat("wood_floor", Color.WHITE, 0.62, 0, wood_floor, 5)
	_mat("wood_dark", Color.WHITE, 0.7, 0, wood_dark, 1.5)
	_mat("wood_light", Color("#c79a63"), 0.72)
	_mat("roof", Color.WHITE, 0.9, 0, roof_tex, 4)
	_mat("carpet", Color.WHITE, 1.0, 0, carpet, 3)
	_mat("marble", Color.WHITE, 0.35, 0, marble, 4)
	_mat("white", Color("#f2f2ee"), 0.6)
	_mat("black", Color("#17181c"), 0.7)
	_mat("metal", Color("#9aa3ab"), 0.32, 0.85)
	_mat("chrome", Color("#d7dde2"), 0.15, 0.95)
	_mat("gold", Color("#f2c14e"), 0.25, 0.9, null, 1, Color("#8a5a00"), 0.35)
	_mat("money", Color("#3f9e57"), 0.8, 0, null, 1, Color("#1d5c2e"), 0.5)
	_mat("gem", Color("#59d6e6"), 0.1, 0.2, null, 1, Color("#1a7d8c"), 1.2)
	_mat("screen", Color("#101820"), 0.3, 0, null, 1, Color("#7fc4e8"), 1.6)
	_mat("window_lit", Color("#ffd98a"), 0.4, 0, null, 1, Color("#ffb84d"), 2.2)
	_mat("window_dark", Color("#1b2733"), 0.15, 0.4)
	_mat("lamp_glow", Color("#ffe6b0"), 0.5, 0, null, 1, Color("#ffc266"), 3.0)
	_mat("sofa", Color("#4a6b8a"), 0.98)
	_mat("sofa2", Color("#8a4a52"), 0.98)
	_mat("bedding", Color("#e8e2d4"), 0.98)
	_mat("blanket", Color("#3d6e8c"), 0.98)
	_mat("leaf", Color("#24512c"), 1.0)
	_mat("leaf2", Color("#2e6339"), 1.0)
	_mat("trunk", Color("#5a4030"), 1.0)
	_mat("skin", Color("#d9a37e"), 0.75)
	_mat("skin2", Color("#a9704c"), 0.75)
	_mat("thief_suit", Color("#1f2a33"), 0.9)
	_mat("thief_accent", Color("#c9a45b"), 0.8)
	_mat("guard_suit", Color("#5c2e35"), 0.9)
	_mat("guard_accent", Color("#e8c95a"), 0.8)
	_mat("car_red", Color("#9e2b25"), 0.28, 0.6)
	_mat("car_blue", Color("#24507e"), 0.28, 0.6)
	_mat("car_escape", Color("#15171c"), 0.22, 0.7)
	_mat("tire", Color("#111214"), 0.95)
	_mat("cone", Color(1, 0.25, 0.2, 0.10), 1.0)
	mats["cone"].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mats["cone"].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mats["cone"].cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat("brick", Color.WHITE, 0.94, 0, _brick_tex(Color("#8a4a3a")), 3)
	_mat("siding_blue", Color.WHITE, 0.92, 0, _siding_tex(Color("#7e97a8")), 3)
	_mat("siding_cream", Color.WHITE, 0.92, 0, _siding_tex(Color("#c9b18c")), 3)
	_mat("shingle", Color.WHITE, 0.95, 0, _shingle_tex(Color("#5d4038")), 5)
	_mat("slab", Color.WHITE, 0.95, 0, _slab_tex(Color("#848b92")), 10)
	_mat("rug", Color.WHITE, 1.0, 0, _rug_tex(Color("#7a2e3a")), 1)
	_mat("curtain", Color("#e8dcc4"), 0.98)
	_mat("shutter", Color("#33523f"), 0.9)
	_mat("puddle", Color("#16222e"), 0.05, 0.85)
	_mat("painting1", Color("#3d6e8c"), 0.85, 0, _noise_tex(Color("#2e5a78"), 0.7, 128, 0.04, 83), 1)
	_mat("painting2", Color("#a8643c"), 0.85, 0, _noise_tex(Color("#8c4f2e"), 0.7, 128, 0.04, 89), 1)
	_mat("fire", Color("#ff9a3c"), 0.6, 0, null, 1, Color("#ff6a00"), 3.2)
	_mat("flower_red", Color("#c94f5e"), 0.9, 0, null, 1, Color("#5e1a24"), 0.4)
	_mat("flower_yellow", Color("#e8c95a"), 0.9, 0, null, 1, Color("#6e5510"), 0.4)
	_mat("marker_gold", Color("#ffd24d"), 0.4, 0, null, 1, Color("#ffb400"), 2.6)
	_mat("beam", Color(1, 0.78, 0.25, 0.13), 1.0)
	mats["beam"].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mats["beam"].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mats["beam"].cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat("glass", Color(0.65, 0.85, 0.95, 0.28), 0.1, 0.3)
	mats["glass"].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat("cone_cam", Color(1, 0.6, 0.15, 0.08), 1.0)
	mats["cone_cam"].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mats["cone_cam"].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mats["cone_cam"].cull_mode = BaseMaterial3D.CULL_DISABLED

func _build_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#0a1226")
	sky_mat.sky_horizon_color = Color("#24344d")
	sky_mat.ground_bottom_color = Color("#0a0d12")
	sky_mat.ground_horizon_color = Color("#1a2432")
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.38
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_strength = 0.9
	env.fog_enabled = true
	env.fog_light_color = Color("#141e2c")
	env.fog_density = 0.008
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.12
	env.adjustment_contrast = 1.05
	we.environment = env
	add_child(we)
	var moon := DirectionalLight3D.new()
	moon.light_color = Color("#b9cdf5")
	moon.light_energy = 0.55
	moon.shadow_enabled = true
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	moon.directional_shadow_max_distance = 90.0
	moon.rotation_degrees = Vector3(-52, -38, 0)
	add_child(moon)
	# moon disc + stars (cheap emissive spheres)
	var moon_mesh := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 3.0
	sm.height = 6.0
	moon_mesh.mesh = sm
	moon_mesh.material_override = _mat("moon", Color("#eef2ff"), 1, 0, null, 1, Color("#dfe8ff"), 2.5)
	moon_mesh.position = Vector3(-70, 62, -110)
	moon_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(moon_mesh)
	# moon halo
	var halo := MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 5.2
	hm.height = 10.4
	halo.mesh = hm
	var halo_mat := StandardMaterial3D.new()
	halo_mat.albedo_color = Color(0.75, 0.85, 1.0, 0.10)
	halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	halo.material_override = halo_mat
	halo.position = moon_mesh.position
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(halo)

# ------------------------------------------------------------- builders
func _box(parent: Node, pos: Vector3, size: Vector3, mat_name: String, solid := false,
		sight_block := false, rot_y := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mats[mat_name]
	mi.mesh = bm
	mi.position = pos
	mi.rotation.y = rot_y
	parent.add_child(mi)
	if solid:
		var r := Rect2(pos.x - size.x * 0.5, pos.z - size.z * 0.5, size.x, size.z)
		colliders.append(r)
		if sight_block:
			wall_colliders.append(r)
	return mi

func _cyl(parent: Node, pos: Vector3, radius: float, height: float, mat_name: String,
		solid := false, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 14
	cm.material = mats[mat_name]
	mi.mesh = cm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	if solid:
		colliders.append(Rect2(pos.x - radius, pos.z - radius, radius * 2, radius * 2))
	return mi

func _sphere(parent: Node, pos: Vector3, radius: float, mat_name: String, squash := 1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2
	sm.radial_segments = 14
	sm.rings = 8
	sm.material = mats[mat_name]
	mi.mesh = sm
	mi.position = pos
	mi.scale.y = squash
	parent.add_child(mi)
	return mi

func _omni(pos: Vector3, color: Color, energy: float, range_v: float) -> void:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = range_v
	l.shadow_enabled = false
	world.add_child(l)

func _wall(x1: float, z1: float, x2: float, z2: float, height: float, mat_name: String, thick := 0.32) -> void:
	var cx := (x1 + x2) * 0.5
	var cz := (z1 + z2) * 0.5
	var sx := absf(x2 - x1)
	var sz := absf(z2 - z1)
	if sx < thick:
		sx = thick
	if sz < thick:
		sz = thick
	_box(world, Vector3(cx, height * 0.5, cz), Vector3(sx, height, sz), mat_name, true, true)

func _build_world() -> void:
	# ground layers
	_box(world, Vector3(0, -0.06, -4), Vector3(96, 0.12, 56), "grass")
	_box(world, Vector3(0, -0.03, 10.5), Vector3(96, 0.1, 9), "asphalt")      # street
	_box(world, Vector3(0, -0.01, 4.6), Vector3(96, 0.08, 3), "slab")         # sidewalk
	_box(world, Vector3(0, -0.01, 16.4), Vector3(96, 0.08, 3), "slab")
	for x in range(-44, 46, 4): # lane dashes
		_box(world, Vector3(x, 0.03, 10.5), Vector3(1.8, 0.02, 0.22), "white")
	# path to target house door
	_box(world, Vector3(0, 0.02, -1.2), Vector3(2.8, 0.05, 9), "slab")
	# curbs, crosswalk, puddles, manhole (wet night street)
	_box(world, Vector3(0, 0.07, 6.05), Vector3(96, 0.16, 0.28), "concrete")
	_box(world, Vector3(0, 0.07, 14.95), Vector3(96, 0.16, 0.28), "concrete")
	for i in range(6):
		_box(world, Vector3(-8.5, 0.03, 7.4 + i * 1.25), Vector3(2.2, 0.015, 0.55), "concrete")
	for pp in [Vector3(-11, 0.04, 9.2), Vector3(6.5, 0.04, 12.6), Vector3(16, 0.04, 8.6), Vector3(-20, 0.04, 12.2)]:
		_cyl(world, pp, 1.25, 0.025, "puddle")
	_cyl(world, Vector3(3.5, 0.04, 10.8), 0.55, 0.03, "metal")
	_build_house_exterior(-27, "siding_blue", "car_blue")
	_build_house_exterior(27, "siding_cream", "car_red")
	_build_target_house()
	_build_street_props()
	_build_car(CAR_POS, 0.0, "car_escape", true)
	_build_car(Vector3(-24, 0, 8.2), 0.0, "car_red", false)
	_build_car(Vector3(33, 0, 12.8), PI, "car_blue", false)
	# escape marker light
	_omni(CAR_POS + Vector3(0, 2.2, 0), Color("#ffd98a"), 0.9, 7.0)
	_build_particles()

func _build_particles() -> void:
	# fireflies drifting over the yards
	var flies := GPUParticles3D.new()
	flies.amount = 42
	flies.lifetime = 7.0
	flies.position = Vector3(0, 1.4, -1)
	var fm := ParticleProcessMaterial.new()
	fm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fm.emission_box_extents = Vector3(20, 1.1, 6)
	fm.direction = Vector3(0, 1, 0)
	fm.spread = 180.0
	fm.initial_velocity_min = 0.12
	fm.initial_velocity_max = 0.4
	fm.gravity = Vector3.ZERO
	fm.scale_min = 0.5
	fm.scale_max = 1.0
	flies.process_material = fm
	var fly_mesh := SphereMesh.new()
	fly_mesh.radius = 0.045
	fly_mesh.height = 0.09
	var fly_mat := StandardMaterial3D.new()
	fly_mat.albedo_color = Color("#ffe9a8")
	fly_mat.emission_enabled = true
	fly_mat.emission = Color("#ffcf5e")
	fly_mat.emission_energy_multiplier = 3.0
	fly_mesh.material = fly_mat
	flies.draw_pass_1 = fly_mesh
	world.add_child(flies)
	# chimney smoke
	var smoke := GPUParticles3D.new()
	smoke.amount = 26
	smoke.lifetime = 4.5
	smoke.position = Vector3(6, 7.6, -16)
	var sm2 := ParticleProcessMaterial.new()
	sm2.direction = Vector3(0.25, 1, 0)
	sm2.spread = 14.0
	sm2.initial_velocity_min = 0.7
	sm2.initial_velocity_max = 1.2
	sm2.gravity = Vector3(0.15, 0.35, 0)
	sm2.scale_min = 0.7
	sm2.scale_max = 1.8
	sm2.color = Color(0.75, 0.78, 0.85, 0.32)
	smoke.process_material = sm2
	var smoke_mesh := SphereMesh.new()
	smoke_mesh.radius = 0.34
	smoke_mesh.height = 0.68
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.albedo_color = Color(0.75, 0.78, 0.85, 0.30)
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smoke_mesh.material = smoke_mat
	smoke.draw_pass_1 = smoke_mesh
	world.add_child(smoke)

func _build_house_exterior(cx: float, wall_mat: String, _car: String) -> void:
	var w := 17.0
	var d := 13.0
	var cz := -12.5
	var h := 4.2
	_box(world, Vector3(cx, h * 0.5, cz), Vector3(w, h, d), wall_mat, true, true)
	# roof prism
	var roof := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(w + 1.2, 2.6, d + 1.2)
	prism.material = mats["shingle"]
	roof.mesh = prism
	roof.position = Vector3(cx, h + 1.3, cz)
	world.add_child(roof)
	# brick base band
	_box(world, Vector3(cx, 0.45, cz + d * 0.5 + 0.05), Vector3(w, 0.9, 0.1), "brick")
	# door (locked neighbour house, dim) + windows with curtains/shutters
	_box(world, Vector3(cx, 1.25, cz + d * 0.5 + 0.06), Vector3(1.3, 2.5, 0.12), "black")
	_box(world, Vector3(cx, 2.75, cz + d * 0.5 + 0.06), Vector3(1.7, 0.16, 0.14), "white")
	for dx in [-5.5, -2.8, 2.8, 5.5]:
		_box(world, Vector3(cx + dx, 2.2, cz + d * 0.5 + 0.02), Vector3(1.7, 1.7, 0.06), "white")
		_box(world, Vector3(cx + dx, 2.2, cz + d * 0.5 + 0.06), Vector3(1.5, 1.5, 0.1), "window_lit" if dx < 0 else "window_dark")
		_box(world, Vector3(cx + dx - 0.52, 2.2, cz + d * 0.5 + 0.1), Vector3(0.42, 1.5, 0.05), "curtain")
		_box(world, Vector3(cx + dx - 1.12, 2.2, cz + d * 0.5 + 0.05), Vector3(0.42, 1.66, 0.07), "shutter")
		_box(world, Vector3(cx + dx + 1.12, 2.2, cz + d * 0.5 + 0.05), Vector3(0.42, 1.66, 0.07), "shutter")
	# garage + driveway
	_box(world, Vector3(cx + (7.5 if cx < 0 else -7.5), 1.35, cz + d * 0.5 + 0.07), Vector3(3.4, 2.7, 0.12), "metal")
	for gy in range(4):
		_box(world, Vector3(cx + (7.5 if cx < 0 else -7.5), 0.45 + gy * 0.62, cz + d * 0.5 + 0.14), Vector3(3.4, 0.07, 0.04), "black")
	_box(world, Vector3(cx + (7.5 if cx < 0 else -7.5), 0.02, -2.6), Vector3(3.8, 0.05, 7.2), "concrete")
	_omni(Vector3(cx, 2.6, cz + d * 0.5 + 1.6), Color("#ffca7a"), 0.7, 8.0)
	_tree(Vector3(cx - 10.5, 0, -3))
	_tree(Vector3(cx + 10.5, 0, -3))

func _tree(pos: Vector3) -> void:
	_cyl(world, pos + Vector3(0, 1.1, 0), 0.22, 2.2, "trunk", true)
	_sphere(world, pos + Vector3(0, 3.4, 0), 1.7, "leaf", 1.15)
	_sphere(world, pos + Vector3(0.9, 2.7, 0.4), 1.15, "leaf2", 1.1)
	_sphere(world, pos + Vector3(-0.9, 2.8, -0.3), 1.05, "leaf", 1.1)

func _build_street_props() -> void:
	for x in [-36.0, -14.0, 14.0, 36.0]:
		_cyl(world, Vector3(x, 2.4, 5.6), 0.09, 4.8, "metal", true)
		_box(world, Vector3(x, 4.85, 6.3), Vector3(0.16, 0.14, 1.5), "metal")
		_sphere(world, Vector3(x, 4.75, 6.95), 0.24, "lamp_glow")
		_omni(Vector3(x, 4.6, 6.95), Color("#ffc98a"), 1.15, 13.0)
		var beam := MeshInstance3D.new()
		var bcm := CylinderMesh.new()
		bcm.top_radius = 0.35
		bcm.bottom_radius = 2.6
		bcm.height = 4.6
		bcm.radial_segments = 18
		bcm.material = mats["beam"]
		beam.mesh = bcm
		beam.position = Vector3(x, 2.45, 6.95)
		beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		world.add_child(beam)
	for pos in [Vector3(-13, 0, -2), Vector3(13, 0, -2), Vector3(-38, 0, 2), Vector3(40, 0, 2), Vector3(-18, 0, 17.5), Vector3(24, 0, 17.5)]:
		_tree(pos)
	# hedges around target yard (wide gate gap at the path)
	for x in range(-11, 12, 2):
		if abs(x) > 3:
			_sphere(world, Vector3(x, 0.55, -2.2), 0.85, "leaf2", 0.75)
	# white picket fence with an open gate at the path
	for x in range(-12, 13):
		if abs(x) < 2:
			continue
		_box(world, Vector3(float(x), 0.5, -1.4), Vector3(0.14, 1.0, 0.06), "white")
		_box(world, Vector3(float(x), 1.06, -1.4), Vector3(0.18, 0.14, 0.08), "white")
	_box(world, Vector3(-7, 0.72, -1.44), Vector3(10, 0.1, 0.05), "white")
	_box(world, Vector3(7, 0.72, -1.44), Vector3(10, 0.1, 0.05), "white")
	# mailbox + bins by the gate
	_cyl(world, Vector3(2.6, 0.55, -0.9), 0.07, 1.1, "wood_dark", true)
	_box(world, Vector3(2.6, 1.28, -0.9), Vector3(0.62, 0.42, 0.45), "car_blue", true)
	_box(world, Vector3(2.95, 1.42, -0.9), Vector3(0.06, 0.3, 0.1), "car_red")
	_cyl(world, Vector3(-3.1, 0.55, -0.8), 0.42, 1.1, "shutter", true)
	_cyl(world, Vector3(-3.1, 1.14, -0.8), 0.46, 0.09, "black")
	# glowing path lights guiding to the target door
	for pz in [1.8, -0.6, -3.0]:
		for px in [-1.9, 1.9]:
			_cyl(world, Vector3(px, 0.28, pz), 0.06, 0.56, "black")
			_sphere(world, Vector3(px, 0.66, pz), 0.14, "lamp_glow")
	# grass tufts + flowers scattered in yards (deterministic)
	var scatter := RandomNumberGenerator.new()
	scatter.seed = 999
	for i in range(150):
		var gx := scatter.randf_range(-42.0, 42.0)
		var gz := scatter.randf_range(-5.5, 3.0)
		if absf(gx) < 2.2 and gz > -6.0:
			continue
		_cyl(world, Vector3(gx, 0.16, gz), 0.13, 0.34, "leaf2" if i % 3 else "leaf")
		if i % 6 == 0:
			_sphere(world, Vector3(gx + 0.25, 0.3, gz + 0.2), 0.09, "flower_red" if i % 12 else "flower_yellow")
	# fence posts far side
	for x in range(-44, 46, 4):
		_box(world, Vector3(x, 0.7, 18.6), Vector3(0.14, 1.4, 0.14), "wood_dark")

func _build_car(pos: Vector3, rot_y: float, mat_name: String, escape: bool) -> void:
	var car := Node3D.new()
	car.position = pos
	car.rotation.y = rot_y
	world.add_child(car)
	_box(car, Vector3(0, 0.62, 0), Vector3(4.6, 0.75, 1.95), mat_name)
	_box(car, Vector3(-0.2, 1.28, 0), Vector3(2.4, 0.68, 1.75), "window_dark")
	_box(car, Vector3(-0.2, 1.66, 0), Vector3(2.5, 0.1, 1.85), mat_name)
	for dx in [-1.55, 1.55]:
		for dz in [-0.95, 0.95]:
			_cyl(car, Vector3(dx, 0.42, dz), 0.42, 0.3, "tire", false, Vector3(PI / 2, 0, 0))
			_cyl(car, Vector3(dx, 0.42, dz * 1.02), 0.2, 0.32, "chrome", false, Vector3(PI / 2, 0, 0))
	_box(car, Vector3(2.32, 0.72, -0.6), Vector3(0.08, 0.28, 0.55), "lamp_glow")
	_box(car, Vector3(2.32, 0.72, 0.6), Vector3(0.08, 0.28, 0.55), "lamp_glow")
	_box(car, Vector3(-2.32, 0.72, -0.6), Vector3(0.08, 0.24, 0.5), "car_red")
	_box(car, Vector3(-2.32, 0.72, 0.6), Vector3(0.08, 0.24, 0.5), "car_red")
	_box(car, Vector3(0.95, 1.32, -1.05), Vector3(0.3, 0.2, 0.1), mat_name)  # mirrors
	_box(car, Vector3(0.95, 1.32, 1.05), Vector3(0.3, 0.2, 0.1), mat_name)
	_box(car, Vector3(-2.34, 0.55, 0), Vector3(0.05, 0.3, 0.85), "white")    # plate
	_box(car, Vector3(0.35, 0.78, -0.99), Vector3(0.5, 0.07, 0.04), "chrome")
	_box(car, Vector3(0.35, 0.78, 0.99), Vector3(0.5, 0.07, 0.04), "chrome")
	if escape:
		var spot := SpotLight3D.new()
		spot.position = Vector3(2.4, 0.8, 0)
		spot.rotation_degrees = Vector3(0, -90, -6)
		spot.light_color = Color("#ffe2ae")
		spot.light_energy = 2.2
		spot.spot_range = 16.0
		spot.spot_angle = 26.0
		car.add_child(spot)
	colliders.append(Rect2(pos.x - 2.4, pos.z - 1.1, 4.8, 2.2))

func _build_target_house() -> void:
	var h := 3.4
	# floors per room
	_box(world, Vector3(-4.5, 0.03, -9), Vector3(9, 0.07, 6), "wood_floor")   # living
	_box(world, Vector3(4.5, 0.03, -9), Vector3(9, 0.07, 6), "marble")       # kitchen
	_box(world, Vector3(0, 0.03, -13), Vector3(18, 0.07, 2), "wood_floor")   # hall
	_box(world, Vector3(-5.5, 0.03, -17), Vector3(7, 0.07, 6), "carpet")     # bedroom
	_box(world, Vector3(0.25, 0.03, -17), Vector3(4.5, 0.07, 6), "marble")   # bath
	_box(world, Vector3(5.75, 0.03, -17), Vector3(6.5, 0.07, 6), "wood_floor")# study
	# outer walls (front has a WIDE door gap x -1.4..1.4 so entry is easy)
	_wall(-9, -6, -1.4, -6, h, "siding_cream")
	_wall(1.4, -6, 9, -6, h, "siding_cream")
	# brick base band + corner trim on the front
	_box(world, Vector3(-5.2, 0.45, -5.8), Vector3(7.6, 0.9, 0.12), "brick")
	_box(world, Vector3(5.2, 0.45, -5.8), Vector3(7.6, 0.9, 0.12), "brick")
	_box(world, Vector3(-8.95, h * 0.5, -5.8), Vector3(0.28, h, 0.14), "white")
	_box(world, Vector3(8.95, h * 0.5, -5.8), Vector3(0.28, h, 0.14), "white")
	_wall(-9, -20, 9, -20, h, "siding_cream")
	_wall(-9, -20, -9, -6, h, "siding_cream")
	_wall(9, -20, 9, -6, h, "siding_cream")
	# interior partitions with door gaps
	_wall(0, -12, 0, -10, h, "wall_in")           # living|kitchen, door gap z -10..-8
	# NOTE: no partition segment from z=-8 to the front wall. In v3.0.0 a
	# stub wall at x=0 ended right in the middle of the front doorway and
	# sealed it shut (player radius left zero clearance) — the entry bug.
	# The front area is an open entry foyer instead.
	_wall(-9, -12, -4.8, -12, h, "wall_accent")   # living|hall gap -4.8..-2.8
	_wall(-2.8, -12, 9, -12, h, "wall_in")
	_wall(-9, -14, -6.4, -14, h, "wall_in")       # bedroom|hall gap -6.4..-4.4
	_wall(-4.4, -14, -0.8, -14, h, "wall_in")     # bath gap -0.8..1.2
	_wall(1.2, -14, 4.4, -14, h, "wall_in")       # study gap 4.4..6.4
	_wall(6.4, -14, 9, -14, h, "wall_in")
	_wall(-2, -20, -2, -14, h, "wall_in")
	_wall(2.5, -20, 2.5, -14, h, "wall_in")
	# wide double doors everywhere (auto-open, NO collision, easy entry)
	_add_double_door(Vector3(0, 0, -6), 0.0, 1.4)          # front door
	_add_double_door(Vector3(0, 0, -9), PI / 2, 1.0)       # living|kitchen
	_add_double_door(Vector3(-3.8, 0, -12), 0.0, 1.0)      # living|hall
	_add_double_door(Vector3(-5.4, 0, -14), 0.0, 1.0)      # bedroom
	_add_double_door(Vector3(0.2, 0, -14), 0.0, 1.0)       # bath
	_add_double_door(Vector3(5.4, 0, -14), 0.0, 1.0)       # study
	# glowing golden frame around the target front door + house number + mat
	_box(world, Vector3(-1.52, 1.45, -5.78), Vector3(0.18, 2.9, 0.14), "marker_gold")
	_box(world, Vector3(1.52, 1.45, -5.78), Vector3(0.18, 2.9, 0.14), "marker_gold")
	_box(world, Vector3(0, 2.95, -5.78), Vector3(3.2, 0.18, 0.14), "marker_gold")
	_box(world, Vector3(2.15, 2.3, -5.76), Vector3(0.62, 0.42, 0.08), "black")
	_box(world, Vector3(2.15, 2.3, -5.7), Vector3(0.44, 0.26, 0.05), "marker_gold")
	_box(world, Vector3(0, 0.27, -5.1), Vector3(2.2, 0.06, 0.95), "sofa2")
	_build_objective_marker()
	# windows on front + sides (emissive, framed)
	for dx in [-6.0, -3.4, 3.4, 6.0]:
		_box(world, Vector3(dx, 2.0, -5.8), Vector3(1.7, 1.7, 0.1), "white")
		_box(world, Vector3(dx, 2.0, -5.74), Vector3(1.5, 1.5, 0.08), "window_lit")
		_box(world, Vector3(dx, 2.0, -5.7), Vector3(0.08, 1.5, 0.06), "white")
		_box(world, Vector3(dx, 2.0, -5.7), Vector3(1.5, 0.08, 0.06), "white")
		_box(world, Vector3(dx - 0.55, 2.0, -5.66), Vector3(0.4, 1.5, 0.05), "curtain")
		_box(world, Vector3(dx + 0.55, 2.0, -5.66), Vector3(0.4, 1.5, 0.05), "curtain")
		_box(world, Vector3(dx - 1.12, 2.0, -5.76), Vector3(0.42, 1.66, 0.07), "shutter")
		_box(world, Vector3(dx + 1.12, 2.0, -5.76), Vector3(0.42, 1.66, 0.07), "shutter")
		_box(world, Vector3(dx, 1.06, -5.62), Vector3(1.7, 0.24, 0.34), "brick") # flower box
		_sphere(world, Vector3(dx - 0.45, 1.3, -5.58), 0.17, "flower_red", 0.8)
		_sphere(world, Vector3(dx + 0.4, 1.3, -5.58), 0.17, "flower_yellow", 0.8)
	for dz in [-16.5, -9.5]:
		_box(world, Vector3(-9.2, 2.0, dz), Vector3(0.1, 1.5, 1.6), "window_lit")
		_box(world, Vector3(9.2, 2.0, dz), Vector3(0.1, 1.5, 1.6), "window_lit")
	# porch
	_box(world, Vector3(0, 0.12, -4.6), Vector3(4.4, 0.24, 2.6), "concrete")
	_box(world, Vector3(0, 3.15, -4.6), Vector3(4.8, 0.18, 3.0), "roof")
	for dx in [-2.1, 2.1]:
		_cyl(world, Vector3(dx, 1.6, -3.6), 0.11, 3.0, "white", true)
	_box(world, Vector3(-3.4, 0.5, -5.2), Vector3(1.9, 0.16, 0.62), "wood_dark", true) # porch bench
	_box(world, Vector3(-3.4, 0.95, -5.48), Vector3(1.9, 0.75, 0.12), "wood_dark")
	_cyl(world, Vector3(3.3, 0.42, -5.1), 0.4, 0.84, "brick", true)                    # planter
	_sphere(world, Vector3(3.3, 1.15, -5.1), 0.52, "leaf2", 1.1)
	_sphere(world, Vector3(1.7, 2.7, -5.6), 0.17, "lamp_glow")
	_omni(Vector3(1.7, 2.7, -5.2), Color("#ffca7a"), 1.0, 7.0)
	# roof (hidden while player inside so camera can see)
	var roof := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(19.6, 3.0, 15.6)
	prism.material = mats["shingle"]
	roof.mesh = prism
	roof.position = Vector3(0, h + 1.5, -13)
	world.add_child(roof)
	roof_nodes.append(roof)
	var chimney := _box(world, Vector3(6, h + 2.2, -16), Vector3(0.9, 2.4, 0.9), "brick")
	roof_nodes.append(chimney)
	_build_furniture()
	# interior warm lights
	_omni(Vector3(-4.5, 2.9, -9), Color("#ffd9a0"), 1.25, 10.0)
	_omni(Vector3(4.5, 2.9, -9), Color("#fff0d0"), 1.15, 10.0)
	_omni(Vector3(-5.5, 2.9, -17), Color("#ffc9a0"), 1.0, 9.0)
	_omni(Vector3(5.75, 2.9, -17), Color("#ffe2b0"), 1.0, 9.0)
	_omni(Vector3(0, 2.9, -13), Color("#ffd9a0"), 0.8, 8.0)
	# ceiling lamp fixtures
	for p in [Vector3(-4.5, 3.25, -9), Vector3(4.5, 3.25, -9), Vector3(-5.5, 3.25, -17), Vector3(5.75, 3.25, -17)]:
		_cyl(world, p + Vector3(0, 0.12, 0), 0.05, 0.25, "metal")
		_sphere(world, p, 0.3, "lamp_glow", 0.65)

func _add_door(hinge: Vector3, base_rot: float, width := 1.0, flip := 1.0) -> void:
	# Door panels have NO collider at all: they can never block entry.
	var pivot := Node3D.new()
	pivot.position = hinge
	pivot.rotation.y = base_rot
	world.add_child(pivot)
	_box(pivot, Vector3(width * 0.5 * flip, 1.32, 0), Vector3(width, 2.64, 0.09), "wood_dark")
	_box(pivot, Vector3(width * 0.5 * flip, 1.85, 0.06), Vector3(width * 0.62, 1.0, 0.04), "window_dark")
	_box(pivot, Vector3(width * 0.5 * flip, 0.62, 0.06), Vector3(width * 0.62, 0.85, 0.04), "wood_light")
	_sphere(pivot, Vector3(width * 0.88 * flip, 1.25, 0.11), 0.07, "gold")
	var centre := hinge + Vector3(width * 0.5 * flip, 0, 0).rotated(Vector3.UP, base_rot)
	doors.append({"node": pivot, "pos": centre, "base": base_rot, "open": 0.0, "flip": flip})

func _add_double_door(centre: Vector3, base_rot: float, half_width: float) -> void:
	var side := Vector3(half_width, 0, 0).rotated(Vector3.UP, base_rot)
	_add_door(centre - side, base_rot, half_width, 1.0)
	_add_door(centre + side, base_rot, half_width, -1.0)

func _build_objective_marker() -> void:
	# Golden ring + light beam + bouncing arrow over the target (door, then car)
	objective_marker = Node3D.new()
	world.add_child(objective_marker)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.95
	torus.outer_radius = 1.18
	torus.rings = 28
	torus.ring_segments = 8
	torus.material = mats["marker_gold"]
	ring.mesh = torus
	ring.position.y = 0.09
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	objective_marker.add_child(ring)
	var beam := MeshInstance3D.new()
	var bcm := CylinderMesh.new()
	bcm.top_radius = 0.5
	bcm.bottom_radius = 0.95
	bcm.height = 8.0
	bcm.radial_segments = 20
	bcm.material = mats["beam"]
	beam.mesh = bcm
	beam.position.y = 4.0
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	objective_marker.add_child(beam)
	objective_arrow = MeshInstance3D.new()
	var acm := CylinderMesh.new()
	acm.top_radius = 0.0
	acm.bottom_radius = 0.5
	acm.height = 1.1
	acm.radial_segments = 4
	acm.material = mats["marker_gold"]
	objective_arrow.mesh = acm
	objective_arrow.rotation.x = PI
	objective_arrow.position.y = 3.6
	objective_arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	objective_marker.add_child(objective_arrow)
	objective_marker.position = Vector3(0, 0, -4.4)

func objective_pos() -> Vector3:
	# Where the player should go next: house door, nearest loot inside,
	# then the escape car once the target is met.
	if loot >= loot_target:
		return CAR_POS
	if _inside_house(player_pos):
		var best := Vector3(0, 0, -5.2)
		var best_d := 1e9
		for l in loots:
			if not l["taken"]:
				var lp := Vector3(l["pos"].x, 0, l["pos"].z)
				var d := player_pos.distance_to(lp)
				if d < best_d:
					best_d = d
					best = lp
		for sp in search_spots:
			if not sp["done"]:
				var d2 := player_pos.distance_to(sp["pos"])
				if d2 < best_d:
					best_d = d2
					best = sp["pos"]
		return best
	return Vector3(0, 0, -5.2)

func _build_furniture() -> void:
	# LIVING ROOM
	_sofa(Vector3(-6.8, 0, -8.2), PI / 2, "sofa")
	_box(world, Vector3(-5.2, 0.28, -8.2), Vector3(1.7, 0.12, 0.95), "wood_dark", true) # coffee table
	_box(world, Vector3(-5.2, 0.42, -8.2), Vector3(0.5, 0.16, 0.35), "car_red")
	_box(world, Vector3(-2.2, 0.75, -8.2), Vector3(0.5, 1.5, 2.6), "wood_dark", true)    # TV stand
	_box(world, Vector3(-2.42, 1.55, -8.2), Vector3(0.1, 1.25, 2.3), "screen")
	_box(world, Vector3(-4.5, 0.04, -8.2), Vector3(3.9, 0.05, 3.4), "rug")
	_bookshelf(Vector3(-8.55, 0, -10.8), PI / 2)
	_armchair(Vector3(-6.8, 0, -10.9), PI / 2 + 0.5, "sofa2")
	_floor_lamp(Vector3(-8.2, 0, -6.9))
	_plant(Vector3(-1.2, 0, -11.3))
	# fireplace with flickering fire on the west wall
	_box(world, Vector3(-8.55, 0.85, -8.2), Vector3(0.75, 1.7, 2.2), "brick", true)
	_box(world, Vector3(-8.12, 0.62, -8.2), Vector3(0.14, 0.95, 1.25), "black")
	_box(world, Vector3(-8.02, 0.42, -8.2), Vector3(0.1, 0.55, 0.9), "fire")
	_box(world, Vector3(-8.45, 1.82, -8.2), Vector3(0.95, 0.14, 2.5), "wood_dark")
	fireplace_light = OmniLight3D.new()
	fireplace_light.position = Vector3(-7.5, 0.9, -8.2)
	fireplace_light.light_color = Color("#ff9a4d")
	fireplace_light.light_energy = 0.9
	fireplace_light.omni_range = 6.0
	world.add_child(fireplace_light)
	# paintings + wall clock
	_painting(Vector3(-4.5, 2.05, -11.8), 0.0, "painting1")
	_painting(Vector3(8.8, 2.05, -9), -PI / 2, "painting2")
	_painting(Vector3(-5.5, 2.05, -19.8), 0.0, "painting2")
	_cyl(world, Vector3(2.2, 2.5, -11.82), 0.42, 0.08, "white", false, Vector3(PI / 2, 0, 0))
	_box(world, Vector3(2.2, 2.62, -11.76), Vector3(0.05, 0.3, 0.04), "black")
	_box(world, Vector3(2.32, 2.5, -11.76), Vector3(0.26, 0.05, 0.04), "black")
	# rotating ceiling fan in the living room
	fan_node = Node3D.new()
	fan_node.position = Vector3(-4.5, 3.05, -8.6)
	world.add_child(fan_node)
	_cyl(fan_node, Vector3(0, 0.2, 0), 0.05, 0.4, "metal")
	for i in range(4):
		var holder := Node3D.new()
		holder.rotation.y = i * PI / 2.0
		fan_node.add_child(holder)
		_box(holder, Vector3(0.85, 0, 0), Vector3(1.5, 0.04, 0.34), "wood_dark")
	_sphere(fan_node, Vector3(0, -0.16, 0), 0.2, "lamp_glow", 0.7)
	# KITCHEN
	_box(world, Vector3(8.45, 0.55, -9), Vector3(1.0, 1.1, 5.6), "white", true)        # counters
	_box(world, Vector3(8.45, 1.14, -9), Vector3(1.1, 0.08, 5.7), "marble")
	_box(world, Vector3(4.5, 0.55, -11.45), Vector3(5.5, 1.1, 1.0), "white", true)
	_box(world, Vector3(4.5, 1.14, -11.45), Vector3(5.6, 0.08, 1.1), "marble")
	_box(world, Vector3(8.3, 1.05, -6.9), Vector3(1.15, 2.1, 1.1), "chrome", true)     # fridge
	_box(world, Vector3(7.7, 1.5, -6.9), Vector3(0.06, 0.7, 0.08), "metal")
	_cyl(world, Vector3(8.45, 1.2, -10.6), 0.34, 0.05, "black")                        # stove
	_cyl(world, Vector3(8.45, 1.2, -9.7), 0.26, 0.05, "black")
	_box(world, Vector3(3.6, 0.45, -8.4), Vector3(2.6, 0.12, 1.5), "wood_light", true) # dining table
	for dx in [-1.0, 1.0]:
		for dz in [-1.05, 1.05]:
			_chair(Vector3(3.6 + dx, 0, -8.4 + dz), 0.0 if dz > 0 else PI)
	_sphere(world, Vector3(3.6, 0.68, -8.4), 0.3, "car_red", 0.55)                     # fruit bowl
	_sphere(world, Vector3(3.42, 0.84, -8.32), 0.13, "flower_yellow")
	_sphere(world, Vector3(3.78, 0.84, -8.5), 0.13, "money")
	# cabinet doors + handles, hanging pans, fridge magnets, kettle
	for cz2 in [-11.2, -10.0, -8.8, -7.6]:
		_box(world, Vector3(7.92, 0.55, cz2), Vector3(0.05, 0.85, 1.0), "wood_light")
		_sphere(world, Vector3(7.86, 0.82, cz2 + 0.36), 0.05, "chrome")
	_box(world, Vector3(8.62, 2.55, -9), Vector3(0.7, 1.1, 5.2), "white", true)         # wall cabinets
	for cz2 in [-10.8, -9.6, -8.4, -7.2]:
		_box(world, Vector3(8.24, 2.55, cz2), Vector3(0.05, 0.95, 1.05), "wood_light")
	_cyl(world, Vector3(8.45, 1.42, -10.6), 0.3, 0.28, "chrome")                        # pot
	_cyl(world, Vector3(4.5, 1.36, -11.45), 0.2, 0.36, "metal")                         # kettle
	_box(world, Vector3(7.7, 1.75, -7.25), Vector3(0.05, 0.16, 0.16), "flower_red")
	_box(world, Vector3(7.7, 1.45, -6.6), Vector3(0.05, 0.16, 0.16), "gem")
	# BEDROOM
	_bed(Vector3(-7.2, 0, -18.2))
	_box(world, Vector3(-5.2, 0.35, -19.3), Vector3(0.8, 0.7, 0.8), "wood_dark", true) # nightstand
	_sphere(world, Vector3(-5.2, 0.95, -19.3), 0.18, "lamp_glow")
	_wardrobe(Vector3(-3.0, 0, -19.35), 0.0)
	_box(world, Vector3(-5.5, 0.04, -16.2), Vector3(3.4, 0.05, 2.4), "carpet")
	_desk(Vector3(-8.3, 0, -15.2), PI / 2)
	_box(world, Vector3(-5.5, 0.04, -16.2), Vector3(3.7, 0.06, 2.6), "rug")
	_box(world, Vector3(-8.8, 1.9, -17.5), Vector3(0.08, 1.7, 0.5), "curtain")
	_box(world, Vector3(-8.8, 1.9, -15.9), Vector3(0.08, 1.7, 0.5), "curtain")
	# BATH
	_box(world, Vector3(0.25, 0.35, -19.1), Vector3(3.4, 0.7, 1.5), "white", true)      # tub
	_box(world, Vector3(0.25, 0.62, -19.1), Vector3(3.1, 0.14, 1.2), "gem")
	_cyl(world, Vector3(1.9, 0.45, -15.2), 0.42, 0.9, "white", true)                    # sink pedestal
	_box(world, Vector3(2.28, 1.7, -15.2), Vector3(0.08, 1.2, 0.95), "chrome")          # mirror
	_box(world, Vector3(1.35, 1.15, -18.2), Vector3(0.06, 2.3, 1.9), "glass")           # shower glass
	_box(world, Vector3(2.3, 1.55, -16.6), Vector3(0.07, 1.05, 0.62), "sofa")           # towel
	_box(world, Vector3(2.3, 1.55, -17.45), Vector3(0.07, 1.05, 0.62), "curtain")
	_cyl(world, Vector3(-1.35, 0.35, -15.0), 0.36, 0.7, "white", true)                 # toilet
	_box(world, Vector3(-1.35, 0.85, -14.55), Vector3(0.75, 0.75, 0.28), "white", true)
	# STUDY
	_desk(Vector3(7.9, 0, -18.6), -PI / 2)
	_bookshelf(Vector3(3.1, 0, -17.5), PI / 2)
	_sofa(Vector3(5.6, 0, -15.4), PI, "sofa2")
	_box(world, Vector3(5.6, 0.28, -16.6), Vector3(1.6, 0.12, 0.9), "wood_dark", true)
	_box(world, Vector3(8.35, 0.65, -15.2), Vector3(1.0, 1.3, 1.0), "metal", true)      # safe
	_cyl(world, Vector3(7.82, 0.75, -15.2), 0.2, 0.1, "gold", false, Vector3(0, 0, PI / 2))
	_plant(Vector3(3.2, 0, -19.3))
	_sphere(world, Vector3(4.6, 1.05, -19.2), 0.42, "painting1")                        # globe
	_cyl(world, Vector3(4.6, 0.45, -19.2), 0.09, 0.85, "wood_dark", true)
	_box(world, Vector3(6.8, 1.35, -19.82), Vector3(1.5, 1.0, 0.07), "black")           # study board
	_box(world, Vector3(6.8, 1.35, -19.77), Vector3(1.34, 0.86, 0.04), "painting1")
	# HALL
	_box(world, Vector3(-8.4, 0.5, -13), Vector3(1.0, 1.0, 1.6), "wood_dark", true)     # hall cabinet
	_plant(Vector3(8.3, 0, -13))
	_box(world, Vector3(0, 0.04, -13), Vector3(11, 0.05, 1.5), "rug")

func _painting(pos: Vector3, rot_y: float, mat_name: String) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	world.add_child(n)
	_box(n, Vector3.ZERO, Vector3(1.7, 1.15, 0.09), "gold")
	_box(n, Vector3(0, 0, 0.06), Vector3(1.5, 0.97, 0.05), mat_name)

func _sofa(pos: Vector3, rot_y: float, mat_name: String) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	world.add_child(n)
	_box(n, Vector3(0, 0.42, 0), Vector3(2.7, 0.55, 1.05), mat_name)
	_box(n, Vector3(0, 0.85, -0.42), Vector3(2.7, 0.85, 0.28), mat_name)
	_box(n, Vector3(-1.32, 0.68, 0), Vector3(0.3, 0.75, 1.05), mat_name)
	_box(n, Vector3(1.32, 0.68, 0), Vector3(0.3, 0.75, 1.05), mat_name)
	_box(n, Vector3(-0.65, 0.74, 0.08), Vector3(1.15, 0.16, 0.8), mat_name)
	_box(n, Vector3(0.65, 0.74, 0.08), Vector3(1.15, 0.16, 0.8), mat_name)
	_box(n, Vector3(-0.95, 0.92, -0.2), Vector3(0.5, 0.5, 0.18), "thief_accent")
	colliders.append(Rect2(pos.x - 1.45, pos.z - 0.65, 2.9, 1.3) if absf(sin(rot_y)) < 0.5 else Rect2(pos.x - 0.65, pos.z - 1.45, 1.3, 2.9))

func _armchair(pos: Vector3, rot_y: float, mat_name: String) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	world.add_child(n)
	_box(n, Vector3(0, 0.42, 0), Vector3(1.05, 0.55, 1.0), mat_name)
	_box(n, Vector3(0, 0.85, -0.4), Vector3(1.05, 0.85, 0.26), mat_name)
	_box(n, Vector3(-0.52, 0.66, 0), Vector3(0.24, 0.7, 1.0), mat_name)
	_box(n, Vector3(0.52, 0.66, 0), Vector3(0.24, 0.7, 1.0), mat_name)
	colliders.append(Rect2(pos.x - 0.6, pos.z - 0.6, 1.2, 1.2))

func _chair(pos: Vector3, rot_y: float) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	world.add_child(n)
	_box(n, Vector3(0, 0.48, 0), Vector3(0.52, 0.09, 0.52), "wood_light")
	_box(n, Vector3(0, 0.92, -0.24), Vector3(0.52, 0.85, 0.08), "wood_light")
	for dx in [-0.21, 0.21]:
		for dz in [-0.21, 0.21]:
			_cyl(n, Vector3(dx, 0.24, dz), 0.035, 0.48, "wood_dark")
	colliders.append(Rect2(pos.x - 0.3, pos.z - 0.3, 0.6, 0.6))

func _bed(pos: Vector3) -> void:
	_box(world, pos + Vector3(0, 0.32, 0), Vector3(2.1, 0.5, 3.1), "wood_dark", true)
	_box(world, pos + Vector3(0, 0.62, 0.1), Vector3(1.95, 0.28, 2.95), "bedding")
	_box(world, pos + Vector3(0, 0.72, 0.62), Vector3(1.98, 0.18, 1.9), "blanket")
	_box(world, pos + Vector3(-0.48, 0.82, -1.15), Vector3(0.78, 0.2, 0.55), "white")
	_box(world, pos + Vector3(0.48, 0.82, -1.15), Vector3(0.78, 0.2, 0.55), "white")
	_box(world, pos + Vector3(0, 0.85, -1.62), Vector3(2.1, 1.5, 0.16), "wood_dark")

func _wardrobe(pos: Vector3, rot_y: float) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	world.add_child(n)
	_box(n, Vector3(0, 1.25, 0), Vector3(1.9, 2.5, 0.75), "wood_dark")
	_box(n, Vector3(-0.47, 1.25, 0.4), Vector3(0.86, 2.3, 0.06), "wood_light")
	_box(n, Vector3(0.47, 1.25, 0.4), Vector3(0.86, 2.3, 0.06), "wood_light")
	_sphere(n, Vector3(-0.09, 1.25, 0.48), 0.055, "gold")
	_sphere(n, Vector3(0.09, 1.25, 0.48), 0.055, "gold")
	colliders.append(Rect2(pos.x - 1.0, pos.z - 0.45, 2.0, 0.9))

func _bookshelf(pos: Vector3, rot_y: float) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	world.add_child(n)
	_box(n, Vector3(0, 1.15, 0), Vector3(1.7, 2.3, 0.45), "wood_dark")
	var book_mats := ["car_red", "car_blue", "sofa", "thief_accent", "money", "sofa2"]
	for shelf in range(4):
		var y := 0.45 + shelf * 0.52
		_box(n, Vector3(0, y - 0.2, 0.24), Vector3(1.55, 0.06, 0.4), "wood_light")
		var x := -0.68
		while x < 0.62:
			var bw := rng.randf_range(0.07, 0.13)
			_box(n, Vector3(x + bw * 0.5, y, 0.24), Vector3(bw, 0.36, 0.3), book_mats[rng.randi() % book_mats.size()])
			x += bw + 0.015
	colliders.append(Rect2(pos.x - 0.5, pos.z - 0.95, 1.0, 1.9) if absf(sin(rot_y)) > 0.5 else Rect2(pos.x - 0.95, pos.z - 0.5, 1.9, 1.0))

func _desk(pos: Vector3, rot_y: float) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	world.add_child(n)
	_box(n, Vector3(0, 0.78, 0), Vector3(1.9, 0.1, 0.95), "wood_dark")
	_box(n, Vector3(-0.8, 0.38, 0), Vector3(0.28, 0.76, 0.85), "wood_dark")
	_box(n, Vector3(0.8, 0.38, 0), Vector3(0.28, 0.76, 0.85), "wood_dark")
	_box(n, Vector3(0, 1.22, -0.28), Vector3(0.95, 0.62, 0.06), "screen")
	_box(n, Vector3(0, 0.86, 0.18), Vector3(0.8, 0.04, 0.32), "black")
	colliders.append(Rect2(pos.x - 0.55, pos.z - 1.05, 1.1, 2.1) if absf(sin(rot_y)) > 0.5 else Rect2(pos.x - 1.05, pos.z - 0.55, 2.1, 1.1))

func _floor_lamp(pos: Vector3) -> void:
	_cyl(world, pos + Vector3(0, 0.85, 0), 0.045, 1.7, "metal", true)
	_cyl(world, pos + Vector3(0, 1.85, 0), 0.3, 0.42, "lamp_glow")
	_omni(pos + Vector3(0, 1.85, 0), Color("#ffd9a0"), 0.75, 6.5)

func _plant(pos: Vector3) -> void:
	_cyl(world, pos + Vector3(0, 0.3, 0), 0.34, 0.6, "car_red", true)
	_sphere(world, pos + Vector3(0, 1.15, 0), 0.55, "leaf2", 1.25)
	_sphere(world, pos + Vector3(0.3, 0.9, 0.2), 0.38, "leaf", 1.2)

# ------------------------------------------------------------ characters
func _build_character(suit: String, accent: String, skin: String, masked: bool) -> Dictionary:
	var root := Node3D.new()
	var parts := {"root": root}
	# legs with hip pivots
	for side in [-1.0, 1.0]:
		var hip := Node3D.new()
		hip.position = Vector3(0.14 * side, 0.92, 0)
		root.add_child(hip)
		_box(hip, Vector3(0, -0.34, 0), Vector3(0.19, 0.68, 0.22), suit)
		_box(hip, Vector3(0, -0.72, 0.07), Vector3(0.2, 0.13, 0.34), "black") # shoe
		_box(hip, Vector3(0, -0.8, 0.07), Vector3(0.21, 0.05, 0.36), "white")  # sole
		parts["leg_l" if side < 0 else "leg_r"] = hip
	# torso jacket + belt + zipper
	_box(root, Vector3(0, 1.28, 0), Vector3(0.56, 0.78, 0.34), suit)
	_box(root, Vector3(0, 0.95, 0), Vector3(0.58, 0.13, 0.36), accent)
	_box(root, Vector3(0, 1.32, 0.18), Vector3(0.07, 0.7, 0.03), accent)
	_box(root, Vector3(0, 1.18, -0.24), Vector3(0.44, 0.55, 0.16), "black") # backpack
	# arms with shoulder pivots
	for side in [-1.0, 1.0]:
		var sh := Node3D.new()
		sh.position = Vector3(0.36 * side, 1.58, 0)
		root.add_child(sh)
		_box(sh, Vector3(0, -0.3, 0), Vector3(0.16, 0.62, 0.18), suit)
		_sphere(sh, Vector3(0, -0.66, 0), 0.09, "black" if masked else skin) # glove/hand
		parts["arm_l" if side < 0 else "arm_r"] = sh
	# head, hair/cap, eyes
	_sphere(root, Vector3(0, 1.92, 0), 0.24, skin, 1.12)
	if masked:
		_box(root, Vector3(0, 1.94, 0.17), Vector3(0.4, 0.16, 0.14), "black") # mask band
		_sphere(root, Vector3(0, 1.98, -0.1), 0.27, suit, 1.05)               # hood
		_box(root, Vector3(0.2, 1.05, 0.2), Vector3(0.2, 0.24, 0.08), "black") # pouch
		_cyl(root, Vector3(0, 2.14, 0), 0.25, 0.14, suit)
		_box(root, Vector3(0, 2.1, 0.3), Vector3(0.34, 0.05, 0.24), suit)      # cap brim
	else:
		_box(root, Vector3(-0.17, 1.45, 0.19), Vector3(0.14, 0.17, 0.04), "gold") # badge
		_box(root, Vector3(0.34, 1.52, 0.1), Vector3(0.1, 0.24, 0.14), "black")   # radio
		_cyl(root, Vector3(0, 2.13, 0), 0.26, 0.16, accent)                  # guard cap
		_box(root, Vector3(0, 2.08, 0.3), Vector3(0.36, 0.05, 0.26), accent)
	_sphere(root, Vector3(-0.09, 1.95, 0.21), 0.035, "black")
	_sphere(root, Vector3(0.09, 1.95, 0.21), 0.035, "black")
	return parts

func _animate_character(parts: Dictionary, phase: float, speed_factor: float) -> void:
	var swing := sin(phase) * 0.62 * speed_factor
	parts["leg_l"].rotation.x = swing
	parts["leg_r"].rotation.x = -swing
	parts["arm_l"].rotation.x = -swing * 0.8
	parts["arm_r"].rotation.x = swing * 0.8
	parts["root"].position.y = absf(cos(phase)) * 0.05 * speed_factor

func _build_player() -> void:
	player_parts = _build_character("thief_suit", "thief_accent", "skin", true)
	player_node = player_parts["root"]
	world.add_child(player_node)
	_sync_player_node()

func _sync_player_node() -> void:
	if player_node:
		player_node.position = player_pos
		player_node.rotation.y = player_yaw

func _cone_mesh(range_v: float, half_angle: float, mat_name: String) -> MeshInstance3D:
	var verts := PackedVector3Array()
	var steps := 18
	for i in range(steps):
		var a1 := -half_angle + 2.0 * half_angle * float(i) / steps
		var a2 := -half_angle + 2.0 * half_angle * float(i + 1) / steps
		verts.append(Vector3.ZERO)
		verts.append(Vector3(sin(a1) * range_v, 0, cos(a1) * range_v))
		verts.append(Vector3(sin(a2) * range_v, 0, cos(a2) * range_v))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mats[mat_name]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

# ------------------------------------------------------------ level setup
func _setup_level(lv: int) -> void:
	level = clampi(lv, 1, 20)
	elapsed = 0.0
	loot = 0
	detection = 0.0
	peak_detection = 0.0
	hide_timer = 0.0
	hide_cooldown = 0.0
	searching = -1
	stars = 0
	player_pos = Vector3(-6.5, 0, 3.8)
	player_yaw = PI # facing the target house (-Z)
	cam_yaw = 0.25 # camera behind/south of player, house ahead on screen
	loot_target = 600 + level * 150
	_clear_dynamic()
	_spawn_loot()
	_spawn_guards()
	_spawn_cameras()
	_sync_player_node()
	state = "playing"
	_toast(_tr("اتبع العلامة الذهبية إلى باب البيت المضيء واجمع $%d" % loot_target, "Follow the golden marker to the lit house door, steal $%d" % loot_target), 3.5)

func _clear_dynamic() -> void:
	for g in guards:
		g["node"].queue_free()
		g["cone"].queue_free()
	for c in cameras:
		c["node"].queue_free()
		c["cone"].queue_free()
	for l in loots:
		if is_instance_valid(l["node"]):
			l["node"].queue_free()
	for s in search_spots:
		if is_instance_valid(s["node"]):
			s["node"].queue_free()
	guards.clear()
	cameras.clear()
	loots.clear()
	search_spots.clear()

func _spawn_loot() -> void:
	var spots := [
		[Vector3(-5.2, 0.62, -8.2), 150, "money"], [Vector3(-2.2, 1.0, -7.2), 300, "gem"],
		[Vector3(3.6, 0.62, -8.4), 200, "money"], [Vector3(8.3, 1.35, -8.6), 250, "money"],
		[Vector3(-5.2, 0.85, -19.3), 350, "gem"], [Vector3(-8.3, 0.95, -15.2), 400, "screen"],
		[Vector3(7.9, 0.95, -18.6), 450, "screen"], [Vector3(5.6, 0.5, -16.6), 200, "money"],
		[Vector3(0.25, 0.85, -18.4), 300, "gem"], [Vector3(-8.4, 1.15, -13), 250, "money"],
	]
	var count := mini(6 + level / 3, spots.size())
	for i in range(count):
		var s: Array = spots[(i * 3 + level) % spots.size()]
		if loots.any(func(l): return l["pos"].distance_to(s[0]) < 0.5):
			continue
		var node := Node3D.new()
		node.position = s[0]
		world.add_child(node)
		match s[2]:
			"money":
				_box(node, Vector3.ZERO, Vector3(0.55, 0.16, 0.34), "money")
				_box(node, Vector3(0, 0.1, 0), Vector3(0.12, 0.05, 0.36), "gold")
			"gem":
				_sphere(node, Vector3(0, 0.12, 0), 0.2, "gem", 1.4)
				_cyl(node, Vector3(0, -0.08, 0), 0.16, 0.1, "gold")
			"screen":
				_box(node, Vector3.ZERO, Vector3(0.62, 0.05, 0.44), "black")
				_box(node, Vector3(0, 0.2, -0.2), Vector3(0.62, 0.42, 0.04), "screen")
		_omni(s[0] + Vector3(0, 0.5, 0), Color("#ffe9a8"), 0.35, 2.6)
		loots.append({"pos": s[0], "value": int(s[1]), "node": node, "taken": false})
	# searchable furniture
	var searches := [
		[Vector3(-3.0, 0, -18.6), 400], [Vector3(8.35, 0, -14.4), 700],
		[Vector3(-8.55, 0, -10.8), 300], [Vector3(4.5, 0, -10.6), 300],
		[Vector3(3.1, 0, -17.5), 350], [Vector3(-8.4, 0, -12.2), 250],
	]
	for s in searches:
		var node := Node3D.new()
		node.position = s[0] + Vector3(0, 1.9, 0)
		world.add_child(node)
		_sphere(node, Vector3.ZERO, 0.16, "gold")
		_box(node, Vector3(0, -0.32, 0), Vector3(0.09, 0.22, 0.09), "gold")
		search_spots.append({"pos": s[0], "value": int(s[1]), "node": node, "done": false})

func _spawn_guards() -> void:
	var routes := [
		[Vector3(-14, 0, 1.5), Vector3(14, 0, 1.5)],                       # street
		[Vector3(-6.5, 0, -10.8), Vector3(-1.8, 0, -7.2), Vector3(6.8, 0, -7.4), Vector3(6.8, 0, -10.8)], # living/kitchen
		[Vector3(-7.5, 0, -13), Vector3(7.5, 0, -13)],                    # hall
		[Vector3(-7.8, 0, -15.6), Vector3(-3.2, 0, -18.8)],               # bedroom
		[Vector3(4.2, 0, -18.8), Vector3(7.6, 0, -15.6)],                 # study
		[Vector3(16, 0, 4.6), Vector3(-16, 0, 4.6)],                      # sidewalk
	]
	var count := mini(2 + (level - 1) / 3, routes.size())
	for i in range(count):
		var parts := _build_character("guard_suit", "guard_accent", "skin2" if i % 2 else "skin", false)
		var node: Node3D = parts["root"]
		world.add_child(node)
		var cone := _cone_mesh(9.5, 0.62, "cone")
		cone.position.y = 0.06
		world.add_child(cone)
		# flashlight
		var spot := SpotLight3D.new()
		spot.position = Vector3(0.35, 1.45, 0.3)
		spot.rotation_degrees = Vector3(-8, 0, 0)
		spot.light_color = Color("#ffe8bb")
		spot.light_energy = 1.6
		spot.spot_range = 11.0
		spot.spot_angle = 24.0
		node.add_child(spot)
		_box(node, Vector3(0.35, 1.45, 0.32), Vector3(0.1, 0.1, 0.26), "black")
		var route: Array = routes[i]
		guards.append({
			"node": node, "parts": parts, "cone": cone, "route": route, "wp": 1,
			"pos": route[0], "yaw": 0.0, "phase": randf() * 6.0, "wait": 0.0,
			"speed": 1.55 + level * 0.07,
		})

func _spawn_cameras() -> void:
	var spots := [Vector3(2.6, 3.1, -5.6), Vector3(-8.6, 3.1, -12.4), Vector3(8.6, 3.1, -14.4)]
	var count := mini(1 + (level - 1) / 6, spots.size())
	for i in range(count):
		var node := Node3D.new()
		node.position = spots[i]
		world.add_child(node)
		_box(node, Vector3.ZERO, Vector3(0.34, 0.26, 0.55), "white")
		_cyl(node, Vector3(0, 0, 0.32), 0.11, 0.14, "black", false, Vector3(PI / 2, 0, 0))
		_sphere(node, Vector3(0.13, 0.16, 0.1), 0.05, "car_red")
		var cone := _cone_mesh(8.5, 0.5, "cone_cam")
		cone.position = spots[i] + Vector3(0, -3.0, 0)
		world.add_child(cone)
		cameras.append({"node": node, "cone": cone, "pos": spots[i], "base_yaw": PI, "t": randf() * 6.0})

# ------------------------------------------------------------ collision
func _collides(p: Vector3, radius := 0.36) -> bool:
	var body := Rect2(p.x - radius, p.z - radius, radius * 2, radius * 2)
	for r in colliders:
		if body.intersects(r):
			return true
	return p.x < -44 or p.x > 44 or p.z < -26 or p.z > 18

func _move_actor(pos: Vector3, delta_vec: Vector3) -> Vector3:
	# Substepped axis-separated sliding: never tunnels, slides along walls
	# and through doorways instead of snagging on corners.
	var dist := Vector2(delta_vec.x, delta_vec.z).length()
	var steps := maxi(1, int(ceil(dist / 0.1)))
	var step := delta_vec / float(steps)
	for i in range(steps):
		var next := pos + Vector3(step.x, 0, 0)
		if not _collides(next):
			pos.x = next.x
		next = pos + Vector3(0, 0, step.z)
		if not _collides(next):
			pos.z = next.z
	return pos

func _los_clear(a: Vector3, b: Vector3) -> bool:
	var steps := int(a.distance_to(b) / 0.35) + 1
	for i in range(1, steps):
		var p := a.lerp(b, float(i) / steps)
		for r in wall_colliders:
			if r.has_point(Vector2(p.x, p.z)):
				return false
	return true

func _inside_house(p: Vector3) -> bool:
	return HOUSE.has_point(Vector2(p.x, p.z))

func _toast(msg: String, dur := 2.0) -> void:
	toast = msg
	toast_time = dur

# ------------------------------------------------------------ main loop
func _process(delta: float) -> void:
	if shot_mode != "":
		shot_frames += 1
		for r in roof_nodes:
			r.visible = not _inside_house(player_pos)
		_update_doors(delta)
		_update_camera(delta)
		hud.queue_redraw()
		if shot_frames == 40:
			var img := get_viewport().get_texture().get_image()
			img.save_png(OS.get_user_data_dir() + "/shot_%s.png" % shot_mode)
			print("SHOT_SAVED ", OS.get_user_data_dir(), "/shot_", shot_mode, ".png")
			get_tree().quit()
		return
	toast_time = maxf(0.0, toast_time - delta)
	if state == "playing":
		elapsed += delta
		hide_timer = maxf(0.0, hide_timer - delta)
		hide_cooldown = maxf(0.0, hide_cooldown - delta)
		_update_player(delta)
		_update_guards(delta)
		_update_cameras(delta)
		_update_detection(delta)
		_update_search(delta)
		_check_escape()
	_update_doors(delta)
	if fan_node:
		fan_node.rotation.y += delta * 7.0
	if fireplace_light:
		fireplace_light.light_energy = 0.85 + sin(Time.get_ticks_msec() / 90.0) * 0.18 + randf() * 0.12
	if objective_marker:
		objective_marker.visible = not _inside_house(player_pos) or loot >= loot_target
		var goal := objective_pos()
		var marker_at := Vector3(goal.x, 0, goal.z + (1.6 if loot < loot_target else 2.6))
		objective_marker.position = objective_marker.position.lerp(marker_at, minf(1.0, delta * 3.0))
		var pulse := 1.0 + sin(Time.get_ticks_msec() / 280.0) * 0.13
		objective_marker.scale = Vector3(pulse, 1.0, pulse)
		if objective_arrow:
			objective_arrow.position.y = 3.6 + sin(Time.get_ticks_msec() / 320.0) * 0.35
			objective_arrow.rotation.y += delta * 2.2
	# roof hides while inside
	var inside := _inside_house(player_pos)
	for r in roof_nodes:
		r.visible = not inside
	# loot bobbing
	var t := Time.get_ticks_msec() / 1000.0
	for l in loots:
		if not l["taken"] and is_instance_valid(l["node"]):
			l["node"].rotation.y = t * 1.6
			l["node"].position.y = l["pos"].y + sin(t * 2.6 + l["pos"].x) * 0.06
	for s in search_spots:
		if not s["done"] and is_instance_valid(s["node"]):
			s["node"].position.y = 1.9 + sin(t * 3.0 + s["pos"].x) * 0.1
	_update_camera(delta)
	hud.queue_redraw()

func _update_player(delta: float) -> void:
	var input_vec := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		input_vec.y -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		input_vec.y += 1
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		input_vec.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		input_vec.x += 1
	if joy_id != -1 and joy_vec.length() > 0.12:
		input_vec = joy_vec
	moving = input_vec.length() > 0.1
	if moving:
		input_vec = input_vec.normalized()
		var dir := input_direction(input_vec)
		if dir.length() > 0.01:
			dir = dir.normalized()
			var speed := SNEAK_SPEED if hide_timer > 0 else PLAYER_SPEED
			player_pos = _move_actor(player_pos, dir * speed * delta)
			var target_yaw := atan2(dir.x, dir.z)
			player_yaw = lerp_angle(player_yaw, target_yaw, minf(1.0, delta * 12.0))
			walk_phase += delta * (7.0 if hide_timer > 0 else 10.5)
			searching = -1
			search_progress = 0.0
	_sync_player_node()
	_animate_character(player_parts, walk_phase, 1.0 if moving else 0.0)
	player_node.visible = hide_timer <= 0 or int(Time.get_ticks_msec() / 160) % 2 == 0

func input_direction(input_vec: Vector2) -> Vector3:
	# Screen-space movement. The camera sits at player + (sin(cam_yaw),
	# cos(cam_yaw)) * dist and looks back at the player, so the direction
	# AWAY from the camera (stick up) is -(sin(cam_yaw), cos(cam_yaw)).
	# v3.0.0 used +(sin, cos) as "forward", which sent stick-up toward the
	# camera (backwards on screen) — that was the reversed-controls bug.
	var look := Vector3(-sin(cam_yaw), 0, -cos(cam_yaw)) # away from camera
	var right := Vector3(-look.z, 0, look.x)             # screen right
	var dir := right * input_vec.x - look * input_vec.y
	return dir.normalized() if dir.length() > 0.01 else Vector3.ZERO

func _update_guards(delta: float) -> void:
	for g in guards:
		if g["wait"] > 0:
			g["wait"] -= delta
			_animate_character(g["parts"], g["phase"], 0.0)
		else:
			var target: Vector3 = g["route"][g["wp"]]
			var to: Vector3 = target - g["pos"]
			to.y = 0
			if to.length() < 0.45:
				g["wp"] = (g["wp"] + 1) % g["route"].size()
				g["wait"] = randf_range(0.6, 1.6)
			else:
				var dir: Vector3 = to.normalized()
				g["pos"] = _move_actor(g["pos"], dir * g["speed"] * delta)
				g["yaw"] = lerp_angle(g["yaw"], atan2(dir.x, dir.z), minf(1.0, delta * 6.0))
				g["phase"] += delta * 8.0
				_animate_character(g["parts"], g["phase"], 0.85)
		g["node"].position = g["pos"]
		g["node"].rotation.y = g["yaw"]
		g["cone"].position = g["pos"] + Vector3(0, 0.06, 0)
		g["cone"].rotation.y = g["yaw"]

func _update_cameras(delta: float) -> void:
	for c in cameras:
		c["t"] += delta * 0.55
		var yaw: float = c["base_yaw"] + sin(c["t"]) * 0.85
		c["yaw"] = yaw
		c["node"].rotation.y = yaw
		c["cone"].rotation.y = yaw

func _seen_by(pos: Vector3, yaw: float, range_v: float, half_angle: float) -> float:
	# returns 0..1 strength, 0 = not seen
	var to := player_pos - pos
	to.y = 0
	var dist := to.length()
	if dist > range_v or dist < 0.01:
		return 0.0
	var facing := Vector3(sin(yaw), 0, cos(yaw))
	var ang := facing.angle_to(to.normalized())
	if ang > half_angle and dist > 1.6:
		return 0.0
	if not _los_clear(pos + Vector3(0, 1.5, 0), player_pos + Vector3(0, 1.2, 0)):
		return 0.0
	return clampf(1.15 - dist / range_v, 0.15, 1.0)

func _update_detection(delta: float) -> void:
	var strength := 0.0
	for g in guards:
		strength = maxf(strength, _seen_by(g["pos"], g["yaw"], 9.5, 0.62))
		if g["pos"].distance_to(player_pos) < 1.1 and hide_timer <= 0:
			_caught()
			return
	for c in cameras:
		strength = maxf(strength, _seen_by(Vector3(c["pos"].x, 0, c["pos"].z), c.get("yaw", PI), 8.5, 0.5) * 0.8)
	if strength > 0 and hide_timer <= 0:
		detection = minf(1.0, detection + delta * (0.35 + strength * 0.95))
	else:
		detection = maxf(0.0, detection - delta * 0.32)
	peak_detection = maxf(peak_detection, detection)
	if detection >= 1.0:
		_caught()

func _caught() -> void:
	if state != "playing":
		return
	state = "caught"
	_toast(_tr("تم كشفك!", "You were spotted!"), 3.0)

func _update_search(delta: float) -> void:
	if searching < 0:
		return
	var s: Dictionary = search_spots[searching]
	if player_pos.distance_to(s["pos"]) > 2.2:
		searching = -1
		search_progress = 0.0
		return
	search_progress += delta / 1.8
	if search_progress >= 1.0:
		s["done"] = true
		s["node"].visible = false
		loot += int(s["value"])
		searching = -1
		search_progress = 0.0
		_toast(_tr("وجدت $%d!" % int(s["value"]), "Found $%d!" % int(s["value"])), 2.0)

func _check_escape() -> void:
	if loot >= loot_target and player_pos.distance_to(CAR_POS) < 3.4:
		state = "won"
		var par := 150.0 + level * 12.0
		stars = 1
		if elapsed < par:
			stars += 1
		if peak_detection < 0.55:
			stars += 1
		best_stars[level] = maxi(int(best_stars.get(level, 0)), stars)
		best_level = maxi(best_level, mini(level + 1, 20))
		_save_progress()
	elif loot >= loot_target and not _inside_house(player_pos):
		_toast(_tr("اهرب إلى السيارة السوداء!", "Escape to the black car!"), 0.4)

func _update_doors(delta: float) -> void:
	for d in doors:
		var near := player_pos.distance_to(d["pos"]) < 3.4
		for g in guards:
			if g["pos"].distance_to(d["pos"]) < 3.4:
				near = true
		var target := 1.0 if near else 0.0
		d["open"] = move_toward(d["open"], target, delta * 3.4)
		d["node"].rotation.y = d["base"] + d["open"] * 1.95 * float(d.get("flip", 1.0))

func _update_camera(delta: float) -> void:
	var dist := 7.2 if _inside_house(player_pos) else 10.5
	var pitch := maxf(cam_pitch, 0.95) if _inside_house(player_pos) else cam_pitch
	var offset := Vector3(sin(cam_yaw) * cos(pitch), sin(pitch), cos(cam_yaw) * cos(pitch)) * dist
	var target := player_pos + Vector3(0, 1.6, 0)
	var desired := target + offset
	desired.y = maxf(desired.y, 1.2)
	if delta > 0 and camera.position.length() > 0:
		camera.position = camera.position.lerp(desired, minf(1.0, delta * 7.0))
	else:
		camera.position = desired
	camera.look_at(target, Vector3.UP)

func _interact() -> void:
	if state != "playing":
		return
	# collect nearest loot
	var best: Dictionary = {}
	var best_d := 2.3
	for l in loots:
		if not l["taken"]:
			var d := player_pos.distance_to(Vector3(l["pos"].x, 0, l["pos"].z))
			if d < best_d:
				best_d = d
				best = l
	if not best.is_empty():
		best["taken"] = true
		best["node"].visible = false
		loot += int(best["value"])
		_toast(_tr("غنيمة +$%d  (%d/%d)" % [int(best["value"]), loot, loot_target],
			"Loot +$%d  (%d/%d)" % [int(best["value"]), loot, loot_target]), 1.8)
		return
	for i in range(search_spots.size()):
		var s: Dictionary = search_spots[i]
		if not s["done"] and player_pos.distance_to(s["pos"]) < 2.2:
			searching = i
			search_progress = 0.0
			_toast(_tr("جارٍ التفتيش… ابقَ مكانك", "Searching… stay still"), 1.8)
			return
	_toast(_tr("لا شيء قريباً — اقترب من غنيمة أو علامة ؟", "Nothing near — find loot or a ? marker"), 1.6)

func _hide() -> void:
	if state == "playing" and hide_cooldown <= 0:
		hide_timer = 2.5
		hide_cooldown = 6.0
		_toast(_tr("اختباء مؤقت", "Hidden"), 1.2)

# ------------------------------------------------------------ input
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_E, KEY_F:
				_interact()
			KEY_SPACE, KEY_SHIFT:
				_hide()
			KEY_ESCAPE, KEY_P:
				if state == "playing":
					state = "paused"
				elif state == "paused":
					state = "playing"
			KEY_ENTER:
				_confirm()
		return
	var vp := get_viewport().get_visible_rect().size
	if event is InputEventScreenTouch:
		if event.pressed:
			_press(event.position, event.index, vp)
		else:
			if event.index == joy_id:
				joy_id = -1
				joy_vec = Vector2.ZERO
			if event.index == cam_id:
				cam_id = -1
	elif event is InputEventScreenDrag:
		if event.index == joy_id:
			joy_vec = (event.position - joy_origin) / 70.0
			if joy_vec.length() > 1.0:
				joy_vec = joy_vec.normalized()
		elif event.index == cam_id:
			var d: Vector2 = event.position - cam_last
			cam_last = event.position
			cam_yaw -= d.x * 0.006
			cam_pitch = clampf(cam_pitch + d.y * 0.004, 0.22, 1.25)
	elif event is InputEventMouseButton:
		if event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_press(event.position, 99, vp)
		elif not event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			joy_id = -1
			cam_id = -1
			joy_vec = Vector2.ZERO
	elif event is InputEventMouseMotion and cam_id == 99:
		cam_yaw -= event.relative.x * 0.006
		cam_pitch = clampf(cam_pitch + event.relative.y * 0.004, 0.22, 1.25)
	elif event is InputEventMouseMotion and joy_id == 99:
		joy_vec = (event.position - joy_origin) / 70.0
		if joy_vec.length() > 1.0:
			joy_vec = joy_vec.normalized()

func _press(pos: Vector2, index: int, vp: Vector2) -> void:
	# HUD buttons / menus first (coordinates match hud.gd layout at 1280x720)
	var p := Vector2(pos.x * 1280.0 / vp.x, pos.y * 720.0 / vp.y)
	if state != "playing":
		hud.call("handle_menu_tap", p)
		return
	if p.distance_to(Vector2(1215, 62)) < 46:
		state = "paused"
		return
	if p.distance_to(Vector2(1150, 590)) < 62:
		_interact()
		return
	if p.distance_to(Vector2(1015, 625)) < 54:
		_hide()
		return
	if p.x < 560:
		joy_id = index
		joy_origin = pos
		joy_vec = Vector2.ZERO
	else:
		cam_id = index
		cam_last = pos

func _confirm() -> void:
	match state:
		"menu":
			_setup_level(1)
		"won":
			_setup_level(level + 1 if level < 20 else 1)
		"caught":
			_setup_level(level)
		"paused":
			state = "playing"

func total_stars() -> int:
	var s := 0
	for i in range(1, 21):
		s += int(best_stars.get(i, 0))
	return s
