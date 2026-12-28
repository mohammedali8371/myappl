extends Node2D

# Smart Thief v2.0.0 — landscape house-burglary stealth game.
# Art: Kenney CC0 packs (Top-down Shooter, Roguelike Modern City, Racing).
# See ASSETS-LICENSES.md. Logic and UI are drawn in code over real sprites.
const W := 1280.0
const H := 720.0
const PLAYER_SPEED := 285.0
const SAVE_PATH := "user://smart_thief_save.cfg"
const HIDE_DURATION := 2.5
const HIDE_COOLDOWN := 6.0
const VISION_HALF_ANGLE := 0.62
const TOUCH_CATCH_DIST := 30.0
const SEARCH_TIME := 1.6

const BTN_PRIMARY := Rect2(440, 418, 400, 86)
const BTN_SECONDARY := Rect2(440, 518, 400, 74)
const BTN_LANGUAGE := Rect2(490, 606, 300, 50)
const BTN_OVERLAY := Rect2(440, 520, 400, 86)
const PAUSE_CENTER := Vector2(1226, 36)
const PAUSE_RADIUS := 27.0
const INTERACT_CENTER := Vector2(1172, 592)
const INTERACT_RADIUS := 58.0
const HIDE_CENTER := Vector2(1028, 622)
const HIDE_RADIUS := 48.0

const STREET_SIZE := Vector2(1680, 940)
const HOUSE_SIZE := Vector2(1560, 920)
const HOUSE_DOOR := Vector2(840, 548)      # street side
const HOUSE_ENTRY := Vector2(780, 812)     # inside, by the front door
const VAN_POS := Vector2(210, 790)

var tex := {}
var player := Vector2(300, 790)
var facing := Vector2.RIGHT
var walk_phase := 0.0
var walking := false
var zone := "street"
var guards: Array = []
var furniture: Array = []
var loot: Array = []
var walls_street: Array = []
var walls_house: Array = []
var doors: Array = []
var particles: Array = []
var level := 1
var best_level := 1
var best_stars: Dictionary = {}
var state := "menu"
var language := "ar"
var elapsed := 0.0
var pulse := 0.0
var detection := 0.0
var max_detection := 0.0
var hide_timer := 0.0
var hide_cooldown := 0.0
var in_wardrobe := false
var loot_value := 0
var loot_count := 0
var quota := 300
var toast := ""
var toast_time := 0.0
var stars_earned := 0
var search_target = null
var search_progress := 0.0
var joy_active := false
var joy_base := Vector2.ZERO
var joy_vec := Vector2.ZERO
var cam_offset := Vector2.ZERO
var fade := 0.0
var pending_zone := ""
var camera_angle := 0.0
var house_name_ar := ""
var house_name_en := ""

func _ready() -> void:
    _load_textures()
    _load_progress()
    _setup_level()
    state = "menu"
    set_process(true)
    set_process_input(true)

func _load_textures() -> void:
    var names := ["player", "player_hold", "guard", "guard_hold", "resident", "resident2"]
    for n in names:
        tex[n] = load("res://assets/chars/%s.png" % n)
    for c in ["red", "blue", "green", "yellow"]:
        tex["car_" + c] = load("res://assets/cars/car_%s.png" % c)
    tex["city"] = load("res://assets/city.png")
    var dir := DirAccess.open("res://assets/tiles")
    if dir:
        for f in dir.get_files():
            if f.ends_with(".png"):
                tex[f.trim_suffix(".png")] = load("res://assets/tiles/" + f)

func _tile(n: int) -> Texture2D:
    return tex.get("tile_%02d" % n, null)

func _load_progress() -> void:
    var cfg := ConfigFile.new()
    if cfg.load(SAVE_PATH) == OK:
        best_level = clampi(int(cfg.get_value("progress", "best_level", 1)), 1, 20)
        language = str(cfg.get_value("settings", "language", "ar"))
        for lv in range(1, 21):
            var s := int(cfg.get_value("stars", "level_%d" % lv, 0))
            if s > 0:
                best_stars[lv] = clampi(s, 1, 3)

func _save_progress() -> void:
    var cfg := ConfigFile.new()
    cfg.set_value("progress", "best_level", best_level)
    cfg.set_value("settings", "language", language)
    for lv in best_stars.keys():
        cfg.set_value("stars", "level_%d" % int(lv), int(best_stars[lv]))
    cfg.save(SAVE_PATH)

func _tr(ar: String, en: String) -> String:
    return ar if language == "ar" else en

# ---------------------------------------------------------------- setup
func _setup_level() -> void:
    zone = "street"
    player = Vector2(320, 790)
    facing = Vector2.RIGHT
    elapsed = 0.0
    detection = 0.0
    max_detection = 0.0
    hide_timer = 0.0
    hide_cooldown = 0.0
    in_wardrobe = false
    loot_value = 0
    loot_count = 0
    quota = 250 + level * 60
    search_target = null
    search_progress = 0.0
    fade = 0.0
    pending_zone = ""
    particles.clear()
    toast = ""
    toast_time = 0.0
    var houses := [
        ["بيت الحديقة", "Garden House"], ["فيلا النخيل", "Palm Villa"],
        ["بيت التاجر", "Merchant House"], ["قصر الضاحية", "Suburb Mansion"]]
    var h: Array = houses[(level - 1) % houses.size()]
    house_name_ar = h[0]
    house_name_en = h[1]
    _build_street()
    _build_house()
    _build_loot_and_guards()
    state = "playing"

func _build_street() -> void:
    walls_street = [
        Rect2(470, 120, 740, 420),          # the house block
        Rect2(60, 120, 300, 300),           # neighbour house
        Rect2(1320, 120, 300, 300),         # neighbour house
        Rect2(120, 740, 190, 95),           # escape van body
        Rect2(1180, 700, 150, 80),          # parked car
    ]

func _furn(r: Rect2, tiles: Array, search_value: int, label_ar: String, label_en: String, solid := true) -> void:
    furniture.append({"r": r, "tiles": tiles, "search": search_value,
        "searched": false, "label_ar": label_ar, "label_en": label_en, "solid": solid})

func _build_house() -> void:
    furniture.clear()
    doors.clear()
    # Outer walls (thickness 22) with a front-door gap at the bottom centre.
    walls_house = [
        Rect2(60, 60, 1440, 22),                       # top
        Rect2(60, 60, 22, 800),                        # left
        Rect2(1478, 60, 22, 800),                      # right
        Rect2(60, 838, 660, 22),                       # bottom left of door
        Rect2(840, 838, 660, 22),                      # bottom right of door
        # Kitchen (top-left) partition with door gap
        Rect2(560, 60, 20, 250), Rect2(560, 390, 20, 90),
        Rect2(60, 470, 330, 20), Rect2(470, 470, 110, 20),
        # Bedroom (top-right) partition with door gap
        Rect2(980, 60, 20, 240), Rect2(980, 380, 20, 100),
        Rect2(980, 470, 220, 20), Rect2(1280, 470, 220, 20),
        # Bathroom (bottom-right) partition with door gap
        Rect2(1180, 560, 20, 130), Rect2(1180, 770, 20, 90),
        Rect2(1180, 550, 320, 20),
    ]
    doors = [
        {"pos": Vector2(570, 350), "vertical": true, "open": 0.0},
        {"pos": Vector2(430, 480), "vertical": false, "open": 0.0},
        {"pos": Vector2(990, 340), "vertical": true, "open": 0.0},
        {"pos": Vector2(1240, 480), "vertical": false, "open": 0.0},
        {"pos": Vector2(1190, 730), "vertical": true, "open": 0.0},
    ]
    var sofa := [420, 421, 422] if level % 2 == 1 else [474, 475, 476]
    # Living room (bottom-left / centre)
    _furn(Rect2(150, 640, 192, 64), sofa, 0, "كنبة", "Sofa")
    _furn(Rect2(374, 640, 64, 64), [423], 0, "كرسي", "Armchair")
    _furn(Rect2(190, 730, 128, 56), [480, 481], 60, "طاولة قهوة", "Coffee table")
    _furn(Rect2(150, 540, 192, 44), [501, 502, 503], 0, "وحدة تلفاز", "TV unit")
    _furn(Rect2(215, 505, 64, 36), [532], 0, "تلفاز", "TV", false)
    _furn(Rect2(470, 545, 120, 90), [451, 452], 90, "طاولة طعام", "Dining table")
    _furn(Rect2(650, 560, 90, 120), [535, 536], 140, "خزانة عرض", "Display cabinet")
    # Kitchen (top-left)
    _furn(Rect2(100, 100, 256, 64), [294, 295, 296, 297], 0, "مطبخ", "Kitchen counter")
    _furn(Rect2(100, 180, 64, 90), [406, 407], 70, "ثلاجة", "Fridge")
    _furn(Rect2(300, 260, 128, 80), [453, 454], 80, "طاولة مطبخ", "Kitchen table")
    _furn(Rect2(450, 110, 80, 110), [535, 537], 110, "خزانة مؤن", "Pantry")
    # Bedroom (top-right)
    _furn(Rect2(1060, 110, 192, 110), [346, 347, 348], 0, "سرير", "Bed")
    _furn(Rect2(1300, 100, 150, 80), [480, 482], 200, "خزانة ملابس", "Wardrobe")
    _furn(Rect2(1310, 300, 130, 70), [451, 452], 160, "مكتب", "Desk")
    _furn(Rect2(1040, 320, 90, 90), [528, 529], 90, "أدراج", "Drawers")
    # Bathroom (bottom-right)
    _furn(Rect2(1330, 590, 140, 70), [406, 408], 0, "حوض استحمام", "Bathtub")
    _furn(Rect2(1230, 600, 64, 64), [214], 50, "خزانة حمام", "Bath cabinet")
    # Hallway
    _furn(Rect2(700, 250, 160, 60), [480, 481], 120, "طاولة مدخل", "Hall table")
    _furn(Rect2(880, 600, 110, 110), [535, 536], 0, "خزانة اختباء", "Hide wardrobe")

func _loot_item(pos: Vector2, kind: String, value: int, z: String) -> void:
    loot.append({"pos": pos, "kind": kind, "value": value, "zone": z, "taken": false})

func _build_loot_and_guards() -> void:
    loot.clear()
    guards.clear()
    # Visible loot inside the house
    _loot_item(Vector2(255, 610), "cash", 120, "house")
    _loot_item(Vector2(530, 600), "jewel", 180, "house")
    _loot_item(Vector2(1375, 345), "laptop", 220, "house")
    _loot_item(Vector2(1150, 200), "cash", 100, "house")
    _loot_item(Vector2(360, 300), "jewel", 150, "house")
    _loot_item(Vector2(780, 300), "cash", 130, "house")
    if level >= 2:
        _loot_item(Vector2(1400, 760), "jewel", 200, "house")
        _loot_item(Vector2(180, 790), "laptop", 180, "house")
    # Guards / residents
    guards.append({"pos": Vector2(780, 420), "zone": "house", "tex": "resident",
        "wp": [Vector2(780, 420), Vector2(780, 700), Vector2(420, 700), Vector2(420, 560)],
        "i": 0, "dir": Vector2.DOWN, "seeing": false, "phase": 0.0, "speed": 95.0 + level * 4.0})
    if level >= 2:
        guards.append({"pos": Vector2(1240, 250), "zone": "house", "tex": "guard",
            "wp": [Vector2(1240, 250), Vector2(1080, 400), Vector2(1240, 400)],
            "i": 0, "dir": Vector2.LEFT, "seeing": false, "phase": 2.0, "speed": 105.0 + level * 4.0})
    if level >= 3:
        guards.append({"pos": Vector2(300, 420), "zone": "house", "tex": "resident2",
            "wp": [Vector2(300, 420), Vector2(300, 220), Vector2(460, 220)],
            "i": 0, "dir": Vector2.UP, "seeing": false, "phase": 4.0, "speed": 100.0 + level * 4.0})
    # Street patrol
    guards.append({"pos": Vector2(1250, 640), "zone": "street", "tex": "guard",
        "wp": [Vector2(1250, 640), Vector2(450, 640)],
        "i": 0, "dir": Vector2.LEFT, "seeing": false, "phase": 1.0, "speed": 110.0 + level * 5.0})

func _walls() -> Array:
    return walls_house if zone == "house" else walls_street

func _world_size() -> Vector2:
    return HOUSE_SIZE if zone == "house" else STREET_SIZE

func _par_time() -> float:
    return 110.0 + float(level) * 15.0

# ---------------------------------------------------------------- logic
func _process(delta: float) -> void:
    pulse += delta
    toast_time = maxf(0.0, toast_time - delta)
    _update_particles(delta)
    camera_angle = sin(pulse * 0.55) * 0.9
    if fade > 0.0:
        fade = maxf(0.0, fade - delta * 2.2)
        if pending_zone != "" and fade < 0.55:
            zone = pending_zone
            pending_zone = ""
            player = HOUSE_ENTRY if zone == "house" else HOUSE_DOOR + Vector2(0, 70)
            facing = Vector2.UP if zone == "house" else Vector2.DOWN
    if state == "playing":
        elapsed += delta
        hide_timer = maxf(0.0, hide_timer - delta)
        if hide_timer <= 0.0:
            hide_cooldown = maxf(0.0, hide_cooldown - delta)
        _move_player(delta)
        _move_guards(delta)
        _update_doors(delta)
        _update_detection(delta)
        if state == "playing":
            _update_search(delta)
            _collect_loot()
            _check_escape()
    _update_camera()
    queue_redraw()

func _update_camera() -> void:
    var ws := _world_size()
    var target := player - Vector2(W, H) * 0.5
    cam_offset = Vector2(
        clampf(target.x, 0.0, maxf(0.0, ws.x - W)),
        clampf(target.y, 0.0, maxf(0.0, ws.y - H)))

func _input_vector() -> Vector2:
    var v := joy_vec
    if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
        v.x -= 1.0
    if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
        v.x += 1.0
    if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
        v.y -= 1.0
    if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
        v.y += 1.0
    return v.limit_length(1.0)

func _move_player(delta: float) -> void:
    var v := _input_vector()
    walking = v.length() > 0.12 and not in_wardrobe
    if in_wardrobe:
        if v.length() > 0.4:
            in_wardrobe = false
            toast = _tr("خرجت من الخزانة", "You left the wardrobe")
            toast_time = 1.0
        return
    if not walking:
        return
    facing = v.normalized()
    walk_phase += delta * 12.0
    search_target = null
    search_progress = 0.0
    var step := v * PLAYER_SPEED * delta
    var nx := player + Vector2(step.x, 0)
    if not _blocked(nx):
        player.x = nx.x
    var ny := player + Vector2(0, step.y)
    if not _blocked(ny):
        player.y = ny.y

func _blocked(p: Vector2) -> bool:
    var body := Rect2(p - Vector2(16, 14), Vector2(32, 28))
    for w in _walls():
        if body.intersects((w as Rect2).grow(-3)):
            return true
    if zone == "house":
        for f in furniture:
            if f["solid"] and body.intersects((f["r"] as Rect2).grow(-4)):
                return true
    var ws := _world_size()
    return p.x < 30 or p.x > ws.x - 30 or p.y < 30 or p.y > ws.y - 30

func _move_guards(delta: float) -> void:
    for g in guards:
        if g["zone"] != zone:
            g["seeing"] = false
            continue
        var wp: Array = g["wp"]
        var dest: Vector2 = wp[int(g["i"]) % wp.size()]
        var pos: Vector2 = g["pos"]
        var to := dest - pos
        if to.length() < 8.0:
            g["i"] = (int(g["i"]) + 1) % wp.size()
        else:
            var dir := to.normalized()
            g["dir"] = dir
            g["pos"] = pos + dir * float(g["speed"]) * delta
            g["phase"] = float(g["phase"]) + delta * 10.0

func _update_doors(delta: float) -> void:
    if zone != "house":
        return
    for d in doors:
        var near := player.distance_to(d["pos"]) < 95.0
        var target_open := 1.0 if near else 0.0
        d["open"] = move_toward(float(d["open"]), target_open, delta * 3.0)

func _line_of_sight(a: Vector2, b: Vector2) -> bool:
    var steps := int(a.distance_to(b) / 16.0)
    for s in range(1, maxi(steps, 1)):
        var p := a.lerp(b, float(s) / float(maxi(steps, 1)))
        for w in _walls():
            if (w as Rect2).grow(-2).has_point(p):
                return false
        if zone == "house":
            for f in furniture:
                if f["solid"] and (f["r"] as Rect2).grow(-6).has_point(p):
                    return false
    return true

func _hidden() -> bool:
    return hide_timer > 0.0 or in_wardrobe

func _update_detection(delta: float) -> void:
    var seen := false
    var fastest := 0.0
    var vision := 250.0
    for g in guards:
        g["seeing"] = false
        if g["zone"] != zone:
            continue
        var pos: Vector2 = g["pos"]
        var dist := pos.distance_to(player)
        if dist < TOUCH_CATCH_DIST and not in_wardrobe:
            _caught()
            return
        if _hidden() or dist > vision:
            continue
        var to_player := (player - pos).normalized()
        var in_cone := (g["dir"] as Vector2).dot(to_player) > cos(VISION_HALF_ANGLE)
        if (in_cone or dist < 72.0) and _line_of_sight(pos, player):
            g["seeing"] = true
            seen = true
            var rate := lerpf(0.45, 1.45, 1.0 - clampf(dist / vision, 0.0, 1.0))
            fastest = maxf(fastest, rate)
    # Street security camera on the house corner
    if zone == "street" and not _hidden():
        var cam_pos := Vector2(1210, 545)
        var dist := cam_pos.distance_to(player)
        var cam_dir := Vector2(sin(camera_angle), cos(camera_angle)).normalized()
        if dist < 270.0 and cam_dir.dot((player - cam_pos).normalized()) > cos(0.5) \
                and _line_of_sight(cam_pos, player):
            seen = true
            fastest = maxf(fastest, 0.8)
    if seen:
        detection = minf(1.0, detection + fastest * delta)
    else:
        detection = maxf(0.0, detection - 0.32 * delta)
    max_detection = maxf(max_detection, detection)
    if detection >= 1.0:
        _caught()

func _caught() -> void:
    state = "caught"
    detection = 1.0
    toast = _tr("تم كشفك! حاول مرة أخرى", "Caught! Try again")
    toast_time = 1.6

func _collect_loot() -> void:
    if zone != "house":
        return
    for item in loot:
        if item["taken"] or item["zone"] != zone:
            continue
        if (item["pos"] as Vector2).distance_to(player) < 42.0:
            item["taken"] = true
            loot_value += int(item["value"])
            loot_count += 1
            _spawn_particles(item["pos"], Color("#ffd15c"), 16)
            toast = _tr("غنيمة +%d$  (المجموع %d$)" % [int(item["value"]), loot_value],
                "Loot +$%d  (total $%d)" % [int(item["value"]), loot_value])
            toast_time = 1.5

func _nearest_searchable():
    if zone != "house":
        return null
    var best = null
    var best_d := 95.0
    for f in furniture:
        if int(f["search"]) > 0 and not f["searched"]:
            var c := (f["r"] as Rect2).get_center()
            var d := c.distance_to(player)
            if d < best_d:
                best_d = d
                best = f
    return best

func _update_search(delta: float) -> void:
    if search_target == null:
        return
    search_progress += delta / SEARCH_TIME
    if search_progress >= 1.0:
        var f = search_target
        f["searched"] = true
        loot_value += int(f["search"])
        loot_count += 1
        _spawn_particles((f["r"] as Rect2).get_center(), Color("#ffe8a5"), 20)
        toast = _tr("وجدت في %s: +%d$" % [f["label_ar"], int(f["search"])],
            "Found in %s: +$%d" % [f["label_en"], int(f["search"])])
        toast_time = 1.8
        search_target = null
        search_progress = 0.0

func _check_escape() -> void:
    if zone != "street":
        return
    if player.distance_to(VAN_POS + Vector2(120, 20)) < 95.0:
        if loot_value >= quota:
            state = "won"
            stars_earned = 1
            if loot_value >= int(quota * 1.5):
                stars_earned += 1
            if elapsed <= _par_time() and max_detection < 0.65:
                stars_earned += 1
            stars_earned = clampi(stars_earned, 1, 3)
            best_level = maxi(best_level, mini(level + 1, 20))
            if stars_earned > int(best_stars.get(level, 0)):
                best_stars[level] = stars_earned
            _spawn_particles(player, Color("#ffd15c"), 30)
            _save_progress()

func _try_hide() -> void:
    if hide_timer > 0.0 or hide_cooldown > 0.0 or in_wardrobe:
        return
    hide_timer = HIDE_DURATION
    hide_cooldown = HIDE_COOLDOWN
    toast = _tr("اختباء مؤقت", "Temporary hiding")
    toast_time = 1.0

func _interact() -> void:
    if state != "playing" or fade > 0.0:
        return
    if zone == "street" and player.distance_to(HOUSE_DOOR) < 95.0:
        pending_zone = "house"
        fade = 1.0
        toast = _tr("دخلت %s" % house_name_ar, "Entered %s" % house_name_en)
        toast_time = 1.6
        return
    if zone == "house" and player.distance_to(HOUSE_ENTRY) < 85.0:
        pending_zone = "street"
        fade = 1.0
        return
    if zone == "house":
        # Hide wardrobe
        for f in furniture:
            if f["label_en"] == "Hide wardrobe" and \
                    (f["r"] as Rect2).get_center().distance_to(player) < 110.0:
                in_wardrobe = not in_wardrobe
                toast = _tr("أنت مختبئ في الخزانة" if in_wardrobe else "خرجت من الخزانة",
                    "Hidden in the wardrobe" if in_wardrobe else "You left the wardrobe")
                toast_time = 1.4
                return
        var f = _nearest_searchable()
        if f != null:
            search_target = f
            search_progress = 0.0
            toast = _tr("تفتيش %s..." % f["label_ar"], "Searching %s..." % f["label_en"])
            toast_time = SEARCH_TIME

func _spawn_particles(pos: Vector2, color: Color, count: int) -> void:
    for n in range(count):
        var angle := TAU * float(n) / float(count) + pulse
        particles.append({"pos": pos, "zone": zone,
            "vel": Vector2(cos(angle), sin(angle)) * (55.0 + float((n * 37) % 80)),
            "life": 0.7, "color": color})

func _update_particles(delta: float) -> void:
    for i in range(particles.size() - 1, -1, -1):
        var p: Dictionary = particles[i]
        var life := float(p["life"]) - delta
        if life <= 0.0:
            particles.remove_at(i)
            continue
        p["life"] = life
        p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * delta
        p["vel"] = (p["vel"] as Vector2) * (1.0 - 2.2 * delta)
        particles[i] = p

# ---------------------------------------------------------------- input
func _input(event: InputEvent) -> void:
    if event is InputEventScreenTouch:
        if event.pressed:
            _handle_press(event.position)
        else:
            joy_active = false
            joy_vec = Vector2.ZERO
    elif event is InputEventScreenDrag:
        if joy_active:
            joy_vec = ((event.position - joy_base) / 70.0).limit_length(1.0)
    elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
        if event.pressed:
            _handle_press(event.position)
        else:
            joy_active = false
            joy_vec = Vector2.ZERO
    elif event is InputEventMouseMotion and joy_active:
        joy_vec = ((event.position - joy_base) / 70.0).limit_length(1.0)
    elif event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_E or event.keycode == KEY_ENTER:
            _interact()
        elif event.keycode == KEY_SPACE and state == "playing":
            _try_hide()
        elif event.keycode == KEY_ESCAPE:
            if state == "playing":
                state = "paused"
            elif state == "paused":
                state = "playing"

func _handle_press(p: Vector2) -> void:
    var s := Vector2(p.x * W / get_viewport_rect().size.x, p.y * H / get_viewport_rect().size.y)
    if state == "menu":
        if BTN_PRIMARY.has_point(s):
            level = 1
            _setup_level()
        elif BTN_SECONDARY.has_point(s):
            level = clampi(best_level, 1, 20)
            _setup_level()
        elif BTN_LANGUAGE.has_point(s):
            language = "en" if language == "ar" else "ar"
            _save_progress()
    elif state == "paused":
        if BTN_PRIMARY.has_point(s):
            state = "playing"
        elif BTN_SECONDARY.has_point(s):
            state = "menu"
    elif state == "won" or state == "caught":
        if BTN_OVERLAY.has_point(s):
            if state == "won" and level < 20:
                level += 1
            _setup_level()
    elif state == "playing":
        if s.distance_to(PAUSE_CENTER) <= PAUSE_RADIUS:
            state = "paused"
        elif s.distance_to(INTERACT_CENTER) <= INTERACT_RADIUS:
            _interact()
        elif s.distance_to(HIDE_CENTER) <= HIDE_RADIUS:
            _try_hide()
        elif s.x < W * 0.55 and s.y > 90.0:
            joy_active = true
            joy_base = s
            joy_vec = Vector2.ZERO

# ---------------------------------------------------------------- drawing
func _draw() -> void:
    draw_set_transform(-cam_offset, 0.0, Vector2.ONE)
    if zone == "street":
        _draw_street()
    else:
        _draw_house()
    _draw_cones()
    _draw_loot()
    _draw_actors()
    _draw_particles()
    # Night tint + lamp glows
    draw_rect(Rect2(cam_offset, Vector2(W, H)), Color(0.04, 0.07, 0.18, 0.20))
    draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
    _draw_hud()
    if state == "playing" and detection > 0.6:
        var a := 0.10 + 0.10 * sin(pulse * 10.0)
        draw_rect(Rect2(0, 0, W, 10), Color(0.9, 0.2, 0.2, a))
        draw_rect(Rect2(0, H - 10, W, 10), Color(0.9, 0.2, 0.2, a))
        draw_rect(Rect2(0, 0, 10, H), Color(0.9, 0.2, 0.2, a))
        draw_rect(Rect2(W - 10, 0, 10, H), Color(0.9, 0.2, 0.2, a))
    if state != "playing":
        _draw_overlay()
    if fade > 0.0:
        draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, fade))

func _tex_rect(t: Texture2D, r: Rect2, modulate := Color.WHITE) -> void:
    if t:
        draw_texture_rect(t, r, false, modulate)

func _tile_area(n: int, r: Rect2, tile := 64.0, modulate := Color.WHITE) -> void:
    var t := _tile(n)
    if t == null:
        draw_rect(r, Color("#444444"))
        return
    var x := r.position.x
    while x < r.end.x:
        var y := r.position.y
        while y < r.end.y:
            var w := minf(tile, r.end.x - x)
            var h := minf(tile, r.end.y - y)
            draw_texture_rect_region(t, Rect2(x, y, w, h),
                Rect2(0, 0, 64.0 * w / tile, 64.0 * h / tile), modulate)
            y += tile
        x += tile

func _city_tile(col: int, row: int, r: Rect2, modulate := Color.WHITE) -> void:
    var t: Texture2D = tex.get("city", null)
    if t:
        draw_texture_rect_region(t, r, Rect2(col * 17, row * 17, 16, 16), modulate)

func _draw_street() -> void:
    # Grass, sidewalk, road
    _tile_area(1, Rect2(0, 0, STREET_SIZE.x, 660), 64, Color(0.75, 0.85, 0.75))
    _tile_area(7, Rect2(0, 560, STREET_SIZE.x, 110), 64, Color(0.8, 0.85, 0.88))
    draw_rect(Rect2(0, 670, STREET_SIZE.x, 270), Color("#2b2f36"))
    for x in range(20, int(STREET_SIZE.x), 120):
        draw_rect(Rect2(x, 798, 64, 9), Color("#e8d98a"))
    draw_rect(Rect2(0, 670, STREET_SIZE.x, 8), Color("#cfd4d8"))
    # Neighbour houses (roofs)
    _draw_house_block(Rect2(60, 120, 300, 300), Color("#7a4a3a"), "")
    _draw_house_block(Rect2(1320, 120, 300, 300), Color("#4a5a6a"), "")
    # Target house with garden, path, lit windows, front door
    draw_rect(Rect2(430, 90, 820, 480), Color(0, 0, 0, 0.18))
    _draw_house_block(Rect2(470, 120, 740, 420), Color("#8a4438") if level % 2 == 1 else Color("#44586e"),
        _tr(house_name_ar, house_name_en))
    _tile_area(7, Rect2(790, 540, 100, 140), 50, Color(0.9, 0.9, 0.85))
    # Door + porch light + prompt ring
    draw_rect(Rect2(798, 492, 84, 62), Color("#5a3a22"))
    draw_rect(Rect2(806, 500, 68, 54), Color("#7a4e2c"))
    draw_circle(Vector2(862, 528), 5, Color("#ffd76a"))
    draw_circle(HOUSE_DOOR + Vector2(0, -70), 60, Color(1.0, 0.8, 0.4, 0.10))
    var ring := 0.5 + 0.3 * sin(pulse * 4.0)
    draw_arc(HOUSE_DOOR + Vector2(0, 26), 44.0, 0.0, TAU, 40, Color(1.0, 0.85, 0.4, ring), 4.0)
    _draw_text(_tr("باب البيت", "HOUSE DOOR"), HOUSE_DOOR + Vector2(0, 92), 19, Color("#ffe8a5"), true)
    # Windows glow
    for wx in [560.0, 680.0, 960.0, 1080.0]:
        draw_rect(Rect2(wx, 470, 56, 44), Color("#ffd98a"))
        draw_rect(Rect2(wx, 470, 56, 44), Color("#3a2e22"), false, 4.0)
        draw_line(Vector2(wx + 28, 470), Vector2(wx + 28, 514), Color("#3a2e22"), 3.0)
    # Trees and lamps
    for p in [Vector2(400, 220), Vector2(1280, 240), Vector2(380, 520), Vector2(1300, 520), Vector2(150, 540)]:
        _tex_rect(_tile(182), Rect2(p - Vector2(52, 52), Vector2(104, 104)))
    for p in [Vector2(300, 600), Vector2(700, 600), Vector2(1100, 600), Vector2(1500, 600)]:
        draw_circle(p, 85, Color(1.0, 0.8, 0.45, 0.10))
        draw_line(p, p + Vector2(0, 46), Color("#9aa4aa"), 6.0)
        draw_circle(p, 10, Color("#ffe3a1"))
    # Cars: escape van (blue) + parked red car
    _draw_car_sprite("car_blue", Rect2(120, 735, 200, 105), 90.0)
    _draw_text(_tr("سيارة الهروب", "GETAWAY VAN"), Vector2(220, 725), 19, Color("#bfe3ff"), true)
    draw_arc(VAN_POS + Vector2(120, 20), 52.0, 0.0, TAU, 40, Color(0.5, 0.85, 1.0, ring), 4.0)
    _draw_car_sprite("car_red", Rect2(1180, 695, 160, 88), 90.0)
    _draw_car_sprite("car_green", Rect2(1420, 820, 160, 88), 90.0)
    # Security camera on house corner
    var cam_pos := Vector2(1210, 545)
    draw_rect(Rect2(cam_pos - Vector2(16, 12), Vector2(32, 24)), Color("#22262c"))
    draw_circle(cam_pos + Vector2(sin(camera_angle), cos(camera_angle)) * 14.0, 7, Color("#e83a30"))
    _draw_text(_tr("كاميرا", "CAMERA"), cam_pos + Vector2(0, -26), 15, Color("#ff9a8a"), true)

func _draw_house_block(r: Rect2, roof: Color, label: String) -> void:
    draw_rect(Rect2(r.position + Vector2(10, 14), r.size), Color(0, 0, 0, 0.35))
    draw_rect(r, Color("#e8e0d0"))
    var roof_r := Rect2(r.position + Vector2(14, 14), r.size - Vector2(28, 90))
    draw_rect(roof_r, roof)
    for y in range(int(roof_r.position.y) + 18, int(roof_r.end.y), 34):
        draw_line(Vector2(roof_r.position.x + 8, y), Vector2(roof_r.end.x - 8, y), roof.darkened(0.22), 5.0)
    draw_rect(roof_r, roof.darkened(0.35), false, 6.0)
    draw_rect(Rect2(r.get_center().x - 34, r.position.y + 60, 68, 54), Color("#6a6f76"))
    draw_rect(Rect2(r.get_center().x - 34, r.position.y + 60, 68, 54), Color("#454a50"), false, 4.0)
    if label != "":
        draw_rect(Rect2(r.get_center().x - 130, r.position.y + 22, 260, 40), Color(0, 0, 0, 0.45), true, 10.0)
        _draw_text(label, Vector2(r.get_center().x, r.position.y + 50), 24, Color("#ffe8a5"), true)

func _draw_car_sprite(name: String, r: Rect2, rot_deg: float) -> void:
    var t: Texture2D = tex.get(name, null)
    if t == null:
        return
    draw_circle(r.get_center() + Vector2(4, 8), r.size.x * 0.42, Color(0, 0, 0, 0.30))
    draw_set_transform(r.get_center() - cam_offset, deg_to_rad(rot_deg), Vector2.ONE)
    draw_texture_rect(t, Rect2(-r.size.y / 2.0, -r.size.x / 2.0, r.size.y, r.size.x), false)
    draw_set_transform(-cam_offset, 0.0, Vector2.ONE)

func _draw_house() -> void:
    draw_rect(Rect2(0, 0, HOUSE_SIZE.x, HOUSE_SIZE.y), Color("#171d26"))
    # Room floors
    _tile_area(42, Rect2(82, 82, 478, 388), 64)                    # kitchen wood
    _tile_area(7, Rect2(82, 82, 478, 200), 64, Color(0.92, 0.95, 0.95))  # kitchen tile top
    _tile_area(96, Rect2(1000, 82, 478, 388), 64)                  # bedroom
    _tile_area(7, Rect2(1200, 570, 278, 268), 64, Color(0.85, 0.93, 0.97))  # bathroom
    _tile_area(42, Rect2(82, 490, 1098, 348), 64)                  # living
    _tile_area(69, Rect2(580, 82, 400, 756), 64, Color(0.95, 0.9, 0.85))    # hallway
    # Rugs
    draw_rect(Rect2(170, 600, 300, 190), Color("#9e4a3a"))
    draw_rect(Rect2(182, 612, 276, 166), Color("#b45a44"))
    draw_rect(Rect2(182, 612, 276, 166), Color("#e8c98a"), false, 4.0)
    draw_rect(Rect2(1075, 270, 240, 150), Color("#3a6e5e"))
    draw_rect(Rect2(1087, 282, 216, 126), Color("#47826f"))
    draw_rect(Rect2(1087, 282, 216, 126), Color("#e8c98a"), false, 4.0)
    # Room labels
    _draw_text(_tr("المطبخ", "KITCHEN"), Vector2(320, 455), 20, Color(1, 1, 1, 0.5), true)
    _draw_text(_tr("غرفة النوم", "BEDROOM"), Vector2(1240, 455), 20, Color(1, 1, 1, 0.5), true)
    _draw_text(_tr("الصالة", "LIVING ROOM"), Vector2(330, 825), 20, Color(1, 1, 1, 0.5), true)
    _draw_text(_tr("الحمام", "BATHROOM"), Vector2(1340, 825), 20, Color(1, 1, 1, 0.5), true)
    _draw_text(_tr("الممر", "HALLWAY"), Vector2(780, 180), 20, Color(1, 1, 1, 0.5), true)
    # Furniture with shadows
    for f in furniture:
        var r: Rect2 = f["r"]
        draw_rect(Rect2(r.position + Vector2(5, 8), r.size), Color(0, 0, 0, 0.28))
        if _draw_furniture_special(f):
            pass
        else:
            _draw_furniture_tiles(f)
        var tiles: Array = []
        var cols := int(ceil(sqrt(float(tiles.size()))))
        if tiles.size() <= 3:
            cols = tiles.size()
        var rows := int(ceil(float(tiles.size()) / float(cols)))
        for i in range(tiles.size()):
            var cx := i % cols
            var cy := i / cols
            var cell := Rect2(r.position.x + r.size.x * cx / cols,
                r.position.y + r.size.y * cy / rows,
                r.size.x / cols, r.size.y / rows)
            var mod := Color(0.55, 0.55, 0.55) if f["searched"] else Color.WHITE
            _tex_rect(_tile(int(tiles[i])), cell, mod)
        if int(f["search"]) > 0 and not f["searched"]:
            var c := r.get_center()
            var a := 0.55 + 0.35 * sin(pulse * 4.0)
            draw_circle(c + Vector2(r.size.x * 0.32, -r.size.y * 0.32), 13, Color(1.0, 0.8, 0.3, a))
            _draw_text("?", c + Vector2(r.size.x * 0.32, -r.size.y * 0.32 + 7), 20, Color("#3a2a10"), true)
    # Walls with trim
    for w in walls_house:
        var r: Rect2 = w
        draw_rect(Rect2(r.position + Vector2(4, 6), r.size), Color(0, 0, 0, 0.35))
        draw_rect(r, Color("#e6dcc8"))
        draw_rect(r, Color("#8a7a5c"), false, 3.0)
    # Interior doors (swing open near player)
    for d in doors:
        var pos: Vector2 = d["pos"]
        var open_amt := float(d["open"])
        var length := 78.0
        var base := Vector2.DOWN if d["vertical"] else Vector2.RIGHT
        var ang := base.angle() + open_amt * 1.35
        var end := pos + Vector2(cos(ang), sin(ang)) * length
        draw_line(pos, end, Color("#7a4e2c"), 10.0)
        draw_line(pos, end, Color("#9a6a3e"), 5.0)
        draw_circle(pos, 6, Color("#454a50"))
    # Front door inside + exit ring
    draw_rect(Rect2(720, 830, 120, 34), Color("#5a3a22"))
    var ring := 0.5 + 0.3 * sin(pulse * 4.0)
    draw_arc(HOUSE_ENTRY, 42.0, 0.0, TAU, 40, Color(1.0, 0.85, 0.4, ring), 4.0)
    _draw_text(_tr("الخروج", "EXIT"), HOUSE_ENTRY + Vector2(0, 66), 18, Color("#ffe8a5"), true)
    # Warm room lights
    for p in [Vector2(320, 280), Vector2(1240, 280), Vector2(330, 660), Vector2(780, 460), Vector2(1340, 700)]:
        draw_circle(p, 150, Color(1.0, 0.82, 0.5, 0.07))
        draw_circle(p, 80, Color(1.0, 0.82, 0.5, 0.06))

func _draw_furniture_tiles(f: Dictionary) -> void:
    var r: Rect2 = f["r"]
    var tiles: Array = f["tiles"]
    var cols := int(ceil(sqrt(float(tiles.size()))))
    if tiles.size() <= 3:
        cols = tiles.size()
    var rows := int(ceil(float(tiles.size()) / float(cols)))
    for i in range(tiles.size()):
        var cx := i % cols
        var cy := i / cols
        var cell := Rect2(r.position.x + r.size.x * cx / cols,
            r.position.y + r.size.y * cy / rows,
            r.size.x / cols, r.size.y / rows)
        var mod := Color(0.55, 0.55, 0.55) if f["searched"] else Color.WHITE
        _tex_rect(_tile(int(tiles[i])), cell, mod)

func _draw_furniture_special(f: Dictionary) -> bool:
    var r: Rect2 = f["r"]
    var label := str(f["label_en"])
    var dim := 0.55 if f["searched"] else 1.0
    match label:
        "Bed":
            draw_rect(r, Color("#6a4a2e") * dim, true, 10.0)
            draw_rect(r.grow(-8), Color("#e8e4da") * dim, true, 8.0)
            draw_rect(Rect2(r.position + Vector2(8, 34), Vector2(r.size.x - 16, r.size.y - 42)),
                Color("#3e6e8e") * dim, true, 8.0)
            draw_rect(Rect2(r.position + Vector2(14, 12), Vector2(70, 26)), Color("#ffffff") * dim, true, 8.0)
            draw_rect(Rect2(r.position + Vector2(r.size.x - 84, 12), Vector2(70, 26)), Color("#ffffff") * dim, true, 8.0)
            return true
        "Wardrobe", "Hide wardrobe", "Display cabinet", "Pantry":
            draw_rect(r, Color("#7a5636") * dim, true, 8.0)
            draw_rect(r.grow(-6), Color("#8f6a42") * dim, true, 6.0)
            draw_line(Vector2(r.get_center().x, r.position.y + 6),
                Vector2(r.get_center().x, r.end.y - 6), Color("#5a3f26") * dim, 4.0)
            draw_circle(r.get_center() + Vector2(-10, 0), 5, Color("#ffd76a") * dim)
            draw_circle(r.get_center() + Vector2(10, 0), 5, Color("#ffd76a") * dim)
            draw_rect(r, Color("#4e3822") * dim, false, 3.0)
            return true
        "Desk", "Dining table", "Kitchen table", "Coffee table", "Hall table":
            draw_rect(r, Color("#9a6f45") * dim, true, 8.0)
            draw_rect(r.grow(-8), Color("#b08256") * dim, true, 6.0)
            draw_rect(Rect2(r.get_center() - Vector2(26, 16), Vector2(52, 32)), Color("#e8e0cc") * dim, true, 4.0)
            return true
        "Fridge":
            draw_rect(r, Color("#cfd8dc") * dim, true, 8.0)
            draw_line(Vector2(r.position.x + 6, r.position.y + 30),
                Vector2(r.end.x - 6, r.position.y + 30), Color("#90a4ae") * dim, 4.0)
            draw_line(Vector2(r.end.x - 14, r.position.y + 12),
                Vector2(r.end.x - 14, r.position.y + 26), Color("#607d8b") * dim, 5.0)
            return true
        "Bathtub":
            draw_rect(r, Color("#eceff1") * dim, true, 18.0)
            draw_rect(r.grow(-12), Color("#a8d8ea") * dim, true, 14.0)
            draw_circle(r.position + Vector2(24, r.size.y / 2.0), 8, Color("#90a4ae") * dim)
            return true
        "Drawers", "Bath cabinet":
            draw_rect(r, Color("#8f6a42") * dim, true, 6.0)
            for i in range(3):
                var y := r.position.y + 8.0 + float(i) * (r.size.y - 16.0) / 3.0
                draw_rect(Rect2(r.position.x + 8, y, r.size.x - 16, (r.size.y - 24.0) / 3.0),
                    Color("#a67c52") * dim, true, 4.0)
                draw_circle(Vector2(r.get_center().x, y + (r.size.y - 24.0) / 6.0), 4, Color("#ffd76a") * dim)
            return true
    return false

func _draw_cones() -> void:
    if state == "menu":
        return
    for g in guards:
        if g["zone"] != zone:
            continue
        var pos: Vector2 = g["pos"]
        var base := (g["dir"] as Vector2).angle()
        var points := PackedVector2Array([pos])
        for s in range(19):
            var a := base - VISION_HALF_ANGLE + 2.0 * VISION_HALF_ANGLE * float(s) / 18.0
            points.append(pos + Vector2(cos(a), sin(a)) * 250.0)
        var seeing: bool = g["seeing"]
        draw_colored_polygon(points,
            Color(0.95, 0.25, 0.2, 0.22) if seeing else Color(1.0, 0.82, 0.35, 0.11))
    if zone == "street":
        var cam_pos := Vector2(1210, 545)
        var base := Vector2(sin(camera_angle), cos(camera_angle)).angle()
        var points := PackedVector2Array([cam_pos])
        for s in range(15):
            var a := base - 0.5 + float(s) / 14.0
            points.append(cam_pos + Vector2(cos(a), sin(a)) * 270.0)
        draw_colored_polygon(points, Color(0.95, 0.3, 0.25, 0.10))

func _draw_loot() -> void:
    if zone != "house":
        return
    for item in loot:
        if item["taken"]:
            continue
        var p: Vector2 = item["pos"]
        var bob := sin(pulse * 3.5 + p.x) * 3.0
        draw_circle(p + Vector2(0, bob), 30, Color(1.0, 0.8, 0.3, 0.16 + 0.07 * sin(pulse * 4.0)))
        match str(item["kind"]):
            "cash":
                draw_rect(Rect2(p + Vector2(-20, -12 + bob), Vector2(40, 24)), Color("#3f9e57"), true, 4.0)
                draw_rect(Rect2(p + Vector2(-20, -12 + bob), Vector2(40, 24)), Color("#256b38"), false, 3.0)
                draw_circle(p + Vector2(0, bob), 8, Color("#c9f2d2"))
                _draw_text("$", p + Vector2(0, 6 + bob), 18, Color("#14532a"), true)
            "jewel":
                var pts := PackedVector2Array([
                    p + Vector2(0, -20 + bob), p + Vector2(16, -4 + bob),
                    p + Vector2(0, 20 + bob), p + Vector2(-16, -4 + bob)])
                draw_colored_polygon(pts, Color("#57d7e8"))
                draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), Color("#e8fbff"), 3.0)
            "laptop":
                draw_rect(Rect2(p + Vector2(-22, -16 + bob), Vector2(44, 30)), Color("#2b3138"), true, 4.0)
                draw_rect(Rect2(p + Vector2(-18, -12 + bob), Vector2(36, 22)), Color("#7fd4ff"), true, 2.0)
                draw_rect(Rect2(p + Vector2(-26, 14 + bob), Vector2(52, 7)), Color("#454c55"), true, 3.0)
        _draw_text("%d$" % int(item["value"]), p + Vector2(0, 42 + bob), 16, Color("#ffe8a5"), true)

func _draw_actor(tex_name: String, pos: Vector2, dir: Vector2, phase: float,
        is_walking: bool, modulate := Color.WHITE) -> void:
    var t: Texture2D = tex.get(tex_name, null)
    draw_circle(pos + Vector2(2, 16), 20, Color(0, 0, 0, 0.35))
    if t == null:
        draw_circle(pos, 20, Color.WHITE)
        return
    var bob := absf(sin(phase)) * 4.0 if is_walking else 0.0
    var size := Vector2(58, 76)
    # Character sprites face right; rotate toward movement direction.
    draw_set_transform(pos + Vector2(0, -bob) - cam_offset, dir.angle(), Vector2.ONE)
    draw_texture_rect(t, Rect2(-size.x / 2.0, -size.y / 2.0, size.x, size.y), false, modulate)
    draw_set_transform(-cam_offset, 0.0, Vector2.ONE)

func _draw_actors() -> void:
    var actors: Array = []
    for g in guards:
        if g["zone"] == zone:
            actors.append({"y": (g["pos"] as Vector2).y, "g": g})
    actors.append({"y": player.y, "g": null})
    actors.sort_custom(func(a, b): return a["y"] < b["y"])
    for a in actors:
        if a["g"] == null:
            if in_wardrobe:
                continue
            var mod := Color(1, 1, 1, 0.55) if hide_timer > 0.0 else Color.WHITE
            _draw_actor("player_hold" if loot_count > 0 else "player",
                player, facing, walk_phase, walking, mod)
            if hide_timer > 0.0:
                draw_arc(player, 40.0, -PI / 2.0,
                    -PI / 2.0 + TAU * hide_timer / HIDE_DURATION, 36, Color("#57d9a3"), 4.0)
            if search_target != null:
                draw_arc(player + Vector2(0, -58), 20.0, -PI / 2.0,
                    -PI / 2.0 + TAU * search_progress, 32, Color("#ffd76a"), 6.0)
        else:
            var g: Dictionary = a["g"]
            _draw_actor(str(g["tex"]), g["pos"], g["dir"], float(g["phase"]), true)
            if g["seeing"]:
                _draw_text("!", (g["pos"] as Vector2) + Vector2(0, -52), 36, Color("#ff6b5e"), true)

func _draw_particles() -> void:
    for p in particles:
        if p["zone"] != zone:
            continue
        var color: Color = p["color"]
        color.a = clampf(float(p["life"]) / 0.7, 0.0, 1.0)
        draw_circle(p["pos"], 4.0, color)

func _format_time(t: float) -> String:
    var total := int(t)
    return "%d:%02d" % [int(total / 60), total % 60]

func _objective_text() -> String:
    if loot_value < quota:
        return _tr("اجمع غنيمة بقيمة %d$ على الأقل (%d$)" % [quota, loot_value],
            "Steal at least $%d of loot ($%d)" % [quota, loot_value])
    return _tr("اهرب إلى سيارة الهروب!", "Escape to the getaway van!")

func _interact_prompt() -> String:
    if state != "playing":
        return ""
    if zone == "street" and player.distance_to(HOUSE_DOOR) < 95.0:
        return _tr("ادخل البيت", "Enter house")
    if zone == "house" and player.distance_to(HOUSE_ENTRY) < 85.0:
        return _tr("اخرج من البيت", "Leave house")
    if zone == "house":
        for f in furniture:
            if f["label_en"] == "Hide wardrobe" and \
                    (f["r"] as Rect2).get_center().distance_to(player) < 110.0:
                return _tr("اختبئ في الخزانة", "Hide in wardrobe")
        var f = _nearest_searchable()
        if f != null:
            return _tr("فتّش %s" % f["label_ar"], "Search %s" % f["label_en"])
    return ""

func _draw_hud() -> void:
    if state == "menu":
        return
    draw_rect(Rect2(0, 0, W, 68), Color(0.05, 0.08, 0.12, 0.88))
    draw_line(Vector2(0, 67), Vector2(W, 67), Color("#c9a45b"), 2.0)
    _draw_text("SMART THIEF", Vector2(24, 42), 26, Color("#f6f0df"), false)
    _draw_text(_tr("المرحلة %02d" % level, "LEVEL %02d" % level), Vector2(110, 62), 15, Color("#f2ce78"), true)
    _draw_text(_objective_text(), Vector2(640, 42), 20,
        Color("#8fe3a8") if loot_value >= quota else Color("#f4e1aa"), true)
    _draw_text(_format_time(elapsed), Vector2(1080, 42), 24, Color("#d2ded8"), true)
    draw_circle(PAUSE_CENTER, PAUSE_RADIUS, Color("#273a40"))
    _draw_text("Ⅱ", PAUSE_CENTER + Vector2(0, 9), 26, Color.WHITE, true)
    # Detection meter
    if state == "playing" or state == "caught":
        draw_rect(Rect2(340, 76, 600, 13), Color(0, 0, 0, 0.5), true, 6.0)
        if detection > 0.0:
            draw_rect(Rect2(340, 76, 600.0 * detection, 13),
                Color("#ffd15c").lerp(Color("#e83a30"), detection), true, 6.0)
        _draw_text(_tr("الكشف", "DETECTION"), Vector2(640, 106), 14, Color(1, 1, 1, 0.65), true)
    if toast_time > 0.0 and toast != "":
        draw_rect(Rect2(390, 118, 500, 46), Color(0.08, 0.16, 0.17, 0.92), true, 12.0)
        _draw_text(toast, Vector2(640, 148), 19, Color("#f4e6bd"), true)
    if state != "playing":
        return
    # Joystick
    if joy_active:
        draw_circle(joy_base, 72, Color(1, 1, 1, 0.10))
        draw_arc(joy_base, 72.0, 0.0, TAU, 40, Color(1, 1, 1, 0.35), 3.0)
        draw_circle(joy_base + joy_vec * 48.0, 34, Color(1, 1, 1, 0.30))
    else:
        draw_circle(Vector2(120, 600), 62, Color(1, 1, 1, 0.07))
        draw_arc(Vector2(120, 600), 62.0, 0.0, TAU, 40, Color(1, 1, 1, 0.22), 3.0)
        draw_circle(Vector2(120, 600), 28, Color(1, 1, 1, 0.16))
    # Interact + hide buttons
    var prompt := _interact_prompt()
    var i_col := Color("#b17a3d") if prompt != "" else Color(0.25, 0.28, 0.32, 0.75)
    draw_circle(INTERACT_CENTER, INTERACT_RADIUS, i_col)
    draw_arc(INTERACT_CENTER, INTERACT_RADIUS, 0.0, TAU, 44, Color(1, 1, 1, 0.5), 3.0)
    _draw_text(_tr("تفاعل", "USE"), INTERACT_CENTER + Vector2(0, 8), 24, Color.WHITE, true)
    if prompt != "":
        draw_rect(Rect2(INTERACT_CENTER + Vector2(-150, -108), Vector2(300, 40)),
            Color(0, 0, 0, 0.75), true, 10.0)
        _draw_text(prompt, INTERACT_CENTER + Vector2(0, -80), 19, Color("#ffe8a5"), true)
    var h_col := Color("#245a56")
    var h_label := _tr("اختباء", "HIDE")
    if hide_timer > 0.0:
        h_col = Color("#2e8a6e")
        h_label = _tr("مختبئ", "HIDDEN")
    elif hide_cooldown > 0.0:
        h_col = Color("#3c464c")
        h_label = "%.0f" % ceilf(hide_cooldown)
    draw_circle(HIDE_CENTER, HIDE_RADIUS, h_col)
    draw_arc(HIDE_CENTER, HIDE_RADIUS, 0.0, TAU, 40, Color(1, 1, 1, 0.4), 3.0)
    _draw_text(h_label, HIDE_CENTER + Vector2(0, 7), 19, Color.WHITE, true)

func _draw_star(center: Vector2, radius: float, filled: bool) -> void:
    var points := PackedVector2Array()
    for i in range(10):
        var r := radius if i % 2 == 0 else radius * 0.45
        var a := -PI / 2.0 + TAU * float(i) / 10.0
        points.append(center + Vector2(cos(a), sin(a)) * r)
    draw_colored_polygon(points, Color("#ffd15c") if filled else Color("#4a565e"))

func _total_stars() -> int:
    var total := 0
    for lv in best_stars.keys():
        total += int(best_stars[lv])
    return total

func _draw_overlay() -> void:
    if state == "menu":
        draw_rect(Rect2(0, 0, W, H), Color(0.02, 0.04, 0.09, 0.55))
        draw_rect(Rect2(340, 60, 600, 620), Color(0.07, 0.13, 0.18, 0.94), true, 28.0)
        draw_rect(Rect2(352, 72, 576, 596), Color("#c9a45b"), false, 2.0)
        _draw_actor_screen("player", Vector2(640, 205), 2.0)
        _draw_text(_tr("اللص الذكي", "SMART THIEF"), Vector2(640, 330), 52, Color("#f5d58b"), true)
        _draw_text(_tr("اسرق البيوت… واهرب دون أن تُكشف", "ROB THE HOUSES. ESCAPE UNSEEN."),
            Vector2(640, 372), 20, Color("#d2ded8"), true)
        _draw_text(_tr("نجومك: %d / 60" % _total_stars(), "YOUR STARS: %d / 60" % _total_stars()),
            Vector2(640, 402), 17, Color("#f2ce78"), true)
        _draw_button(BTN_PRIMARY, _tr("ابدأ اللعب", "NEW GAME"), Color("#b17a3d"))
        _draw_button(BTN_SECONDARY, _tr("متابعة المرحلة %02d" % best_level,
            "CONTINUE — LEVEL %02d" % best_level), Color("#376d68"))
        _draw_text(_tr("اللغة: العربية / English  •  اضغط للتغيير",
            "LANGUAGE: English / العربية  •  TAP TO SWITCH"), Vector2(640, 638), 16, Color("#d2c59f"), true)
        return
    draw_rect(Rect2(0, 0, W, H), Color(0.02, 0.04, 0.08, 0.78))
    draw_rect(Rect2(340, 110, 600, 500), Color("#1d3038"), true, 28.0)
    draw_rect(Rect2(352, 122, 576, 476), Color("#c9a45b"), false, 2.0)
    var heading := ""
    var sub := ""
    if state == "paused":
        heading = _tr("اللعبة متوقفة", "PAUSED")
        sub = _tr("خذ وقتك ثم أكمل السرقة", "Take a breath, then continue")
    elif state == "won":
        heading = _tr("هربت بالغنيمة!", "CLEAN GETAWAY!")
        sub = _tr("غنيمتك %d$ في %s" % [loot_value, _format_time(elapsed)],
            "You stole $%d in %s" % [loot_value, _format_time(elapsed)])
    elif state == "caught":
        heading = _tr("تم كشفك!", "YOU WERE SPOTTED")
        sub = _tr("ابتعد عن مخاريط الرؤية والكاميرات", "Avoid vision cones and cameras")
    _draw_text(heading, Vector2(640, 225), 42, Color("#f5d58b"), true)
    _draw_text(sub, Vector2(640, 275), 20, Color("#d2ded8"), true)
    if state == "paused":
        _draw_button(BTN_PRIMARY, _tr("متابعة اللعب", "RESUME"), Color("#39786c"))
        _draw_button(BTN_SECONDARY, _tr("القائمة الرئيسية", "MAIN MENU"), Color("#59636a"))
    elif state == "won":
        for i in range(3):
            _draw_star(Vector2(550 + i * 90, 370), 40.0, i < stars_earned)
        _draw_text(_tr("أعلى كشف: %d%%" % int(max_detection * 100.0),
            "PEAK DETECTION: %d%%" % int(max_detection * 100.0)),
            Vector2(640, 455), 18, Color("#91aaa0"), true)
        _draw_button(BTN_OVERLAY, _tr("البيت التالي", "NEXT HOUSE"), Color("#b17a3d"))
    else:
        _draw_button(BTN_OVERLAY, _tr("إعادة المحاولة", "TRY AGAIN"), Color("#a34f45"))

func _draw_actor_screen(tex_name: String, pos: Vector2, scale_factor: float) -> void:
    var t: Texture2D = tex.get(tex_name, null)
    if t:
        var size := Vector2(58, 76) * scale_factor
        draw_circle(pos + Vector2(0, size.y * 0.42), size.x * 0.42, Color(0, 0, 0, 0.35))
        draw_set_transform(pos, -PI / 2.0, Vector2.ONE)
        draw_texture_rect(t, Rect2(-size.x / 2.0, -size.y / 2.0, size.x, size.y), false)
        draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_button(r: Rect2, label: String, color: Color) -> void:
    draw_rect(Rect2(r.position + Vector2(0, 7), r.size), Color(0, 0, 0, 0.35), true, 18.0)
    draw_rect(r, color, true, 18.0)
    draw_rect(r.grow(-3), color.lightened(0.15), false, 2.0)
    _draw_text(label, r.get_center() + Vector2(0, 9), 27, Color("#fff8e8"), true)

func _draw_text(value: String, pos: Vector2, size: int, color: Color, centered := true) -> void:
    var font := ThemeDB.fallback_font
    var width := 900.0
    var x := pos.x - width * 0.5 if centered else pos.x
    draw_string(font, Vector2(x, pos.y), value,
        HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT,
        width, size, color)
