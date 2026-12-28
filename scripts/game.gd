extends Node2D

# Smart Thief v1.2.0 — lightweight 2D stealth game.
# All scenery is drawn procedurally to keep the APK asset-light.
const W := 720.0
const H := 1280.0
const PLAYER_SPEED := 270.0
const GUARD_BASE_SPEED := 72.0
const SAVE_PATH := "user://smart_thief_save.cfg"
const EXIT_POS := Vector2(360, 176)
const START_POS := Vector2(360, 1060)
const HIDE_DURATION := 2.5
const HIDE_COOLDOWN := 6.0
const VISION_HALF_ANGLE := 0.62
const TOUCH_CATCH_DIST := 28.0

# Single source of truth for every drawn button and its touch area,
# so what the player sees is exactly what responds to taps.
const BTN_PRIMARY := Rect2(118, 690, 484, 112)
const BTN_SECONDARY := Rect2(118, 830, 484, 96)
const BTN_LANGUAGE := Rect2(118, 962, 484, 64)
const BTN_OVERLAY := Rect2(118, 750, 484, 112)
const BTN_HIDE := Rect2(36, 1170, 190, 76)
const PAUSE_CENTER := Vector2(640, 58)
const PAUSE_RADIUS := 29.0

var player := START_POS
var target := START_POS
var guards: Array[Vector2] = []
var guard_origins: Array[Vector2] = []
var guard_dirs: Array[Vector2] = []
var guard_spans: Array[float] = []
var guard_phases: Array[float] = []
var guard_seeing: Array[bool] = []
var coins: Array[Vector2] = []
var buildings: Array[Rect2] = []
var obstacles: Array[Rect2] = []
var particles: Array[Dictionary] = []
var collected := 0
var level := 1
var best_level := 1
var total_coins := 5
var state := "menu"
var language := "ar"
var hide_timer := 0.0
var hide_cooldown := 0.0
var detection := 0.0
var elapsed := 0.0
var toast := ""
var toast_time := 0.0
var pulse := 0.0
var facing := Vector2.DOWN
var walk_phase := 0.0
var walking := false
var key_required := false
var has_key := false
var key_pos := Vector2.ZERO
var stars_earned := 0
var best_stars: Dictionary = {}
var best_times: Dictionary = {}
var locked_toast_cooldown := 0.0

func _ready() -> void:
    _load_progress()
    _setup_level()
    state = "menu"
    set_process(true)
    set_process_input(true)

func _load_progress() -> void:
    var cfg := ConfigFile.new()
    if cfg.load(SAVE_PATH) == OK:
        best_level = clampi(int(cfg.get_value("progress", "best_level", 1)), 1, 20)
        language = str(cfg.get_value("settings", "language", "ar"))
        # v1.2.0 additions; older saves simply have no stars/times sections.
        for lv in range(1, 21):
            var s := int(cfg.get_value("stars", "level_%d" % lv, 0))
            if s > 0:
                best_stars[lv] = clampi(s, 1, 3)
            var t := float(cfg.get_value("times", "level_%d" % lv, 0.0))
            if t > 0.0:
                best_times[lv] = t

func _save_progress() -> void:
    var cfg := ConfigFile.new()
    cfg.set_value("progress", "best_level", best_level)
    cfg.set_value("settings", "language", language)
    for lv in best_stars.keys():
        cfg.set_value("stars", "level_%d" % int(lv), int(best_stars[lv]))
    for lv in best_times.keys():
        cfg.set_value("times", "level_%d" % int(lv), float(best_times[lv]))
    cfg.save(SAVE_PATH)

func _point_clear(p: Vector2, margin: float) -> bool:
    for b in buildings:
        if b.grow(margin).has_point(p):
            return false
    for o in obstacles:
        if o.grow(margin).has_point(p):
            return false
    return p.x > 70.0 and p.x < 650.0 and p.y > 165.0 and p.y < 1125.0

func _setup_level() -> void:
    player = START_POS
    target = player
    collected = 0
    elapsed = 0.0
    hide_timer = 0.0
    hide_cooldown = 0.0
    detection = 0.0
    stars_earned = 0
    has_key = false
    key_required = level % 3 == 0
    particles.clear()
    total_coins = 4 + mini(int((level - 1) / 4), 3)

    # Deterministic per-level layout: buildings shift/resize by formula,
    # so every level differs yet stays reproducible and playable.
    var base_buildings := [
        Rect2(92, 260, 190, 154), Rect2(438, 248, 190, 172),
        Rect2(92, 820, 190, 164), Rect2(438, 812, 190, 172),
        Rect2(296, 492, 128, 104), Rect2(296, 690, 128, 104)
    ]
    buildings.clear()
    for i in range(base_buildings.size()):
        var r: Rect2 = base_buildings[i]
        var dx := float(((level * 17 + i * 29) % 29) - 14)
        var dy := float(((level * 11 + i * 19) % 25) - 12)
        var dw := float(((level + i * 7) % 17) - 8)
        var dh := float(((level * 3 + i * 5) % 13) - 6)
        buildings.append(Rect2(r.position + Vector2(dx, dy), r.size + Vector2(dw, dh)))

    var shift := float(((level * 13) % 41) - 20)
    var shift2 := float(((level * 7) % 31) - 15)
    obstacles = [
        Rect2(95 + shift, 610, 82, 39), Rect2(543 - shift, 610, 82, 39),
        Rect2(314 + shift2, 1000, 92, 40),
        Rect2(278, 606, 42, 42), Rect2(400, 606, 42, 42)
    ]

    # Coins: rotated candidate order with deterministic offsets, filtered so
    # no coin can ever spawn inside a building/obstacle or on start/exit.
    coins.clear()
    var candidates := [
        Vector2(360, 220), Vector2(190, 470), Vector2(530, 470),
        Vector2(190, 730), Vector2(530, 730), Vector2(360, 900),
        Vector2(360, 610), Vector2(120, 455), Vector2(600, 455),
        Vector2(120, 985), Vector2(600, 985), Vector2(360, 455),
        Vector2(190, 610), Vector2(530, 610), Vector2(360, 760)
    ]
    for pass_i in range(2):
        var margin := 24.0 if pass_i == 0 else 16.0
        var min_gap := 85.0 if pass_i == 0 else 58.0
        var start_i := (level * 3) % candidates.size()
        for k in range(candidates.size()):
            if coins.size() >= total_coins:
                break
            var i := (start_i + k) % candidates.size()
            var c: Vector2 = candidates[i]
            var p := Vector2(
                clampf(c.x + float(((level * 29 + i * 17) % 61) - 30), 100.0, 620.0),
                clampf(c.y + float(((level * 13 + i * 23) % 41) - 20), 205.0, 1080.0))
            if not _point_clear(p, margin):
                continue
            if p.distance_to(EXIT_POS) < 80.0 or p.distance_to(START_POS) < 80.0:
                continue
            var too_close := false
            for other in coins:
                if p.distance_to(other) < min_gap:
                    too_close = true
                    break
            if not too_close:
                coins.append(p)
        if coins.size() >= total_coins:
            break

    # Key (every third level): same clearance rules, away from coins.
    key_pos = Vector2.ZERO
    if key_required:
        var key_candidates := [
            Vector2(360, 455), Vector2(120, 610), Vector2(600, 610),
            Vector2(190, 220), Vector2(530, 220), Vector2(360, 985),
            Vector2(120, 875), Vector2(600, 875), Vector2(190, 470),
            Vector2(530, 730), Vector2(360, 640)
        ]
        for pass_i in range(2):
            var margin := 24.0 if pass_i == 0 else 14.0
            var min_gap := 75.0 if pass_i == 0 else 45.0
            var start_i := level % key_candidates.size()
            for k in range(key_candidates.size()):
                var i := (start_i + k) % key_candidates.size()
                var c: Vector2 = key_candidates[i]
                var p := c + Vector2(
                    float(((level * 19 + i * 11) % 41) - 20),
                    float(((level * 7 + i * 13) % 31) - 15))
                if not _point_clear(p, margin):
                    continue
                var too_close := false
                for coin in coins:
                    if p.distance_to(coin) < min_gap:
                        too_close = true
                        break
                if not too_close:
                    key_pos = p
                    break
            if key_pos != Vector2.ZERO:
                break
        if key_pos == Vector2.ZERO:
            key_required = false

    # Guards patrol safe corridors; origin/span vary deterministically.
    guards.clear()
    guard_origins.clear()
    guard_dirs.clear()
    guard_spans.clear()
    guard_phases.clear()
    guard_seeing.clear()
    var guard_count := mini(1 + int((level - 1) / 3), 5)
    var patrols := [
        Vector3(360, 455, 150), Vector3(360, 640, 150),
        Vector3(360, 875, 35), Vector3(190, 640, 70), Vector3(530, 640, 70)
    ]
    for i in range(guard_count):
        var patrol: Vector3 = patrols[i]
        var origin := Vector2(
            patrol.x + float(((level * 5 + i * 9) % 11) - 5),
            patrol.y + float(((level + i) % 3) - 1) * 8.0)
        var span := patrol.z - 10.0 + float((level + i) % 3) * 10.0
        guards.append(origin)
        guard_origins.append(origin)
        guard_dirs.append(Vector2.RIGHT if i % 2 == 0 else Vector2.LEFT)
        guard_spans.append(span)
        guard_phases.append(float(i) * 1.7)
        guard_seeing.append(false)
    state = "playing"
    toast = ""
    toast_time = 0.0

func _par_time() -> float:
    return 40.0 + float(level) * 3.0 + float(total_coins) * 4.0

func _stars_for_time(t: float) -> int:
    if t <= _par_time():
        return 3
    if t <= _par_time() * 1.7:
        return 2
    return 1

func _process(delta: float) -> void:
    pulse += delta
    if toast_time > 0.0:
        toast_time = maxf(0.0, toast_time - delta)
    locked_toast_cooldown = maxf(0.0, locked_toast_cooldown - delta)
    _update_particles(delta)
    if state == "playing":
        elapsed += delta
        hide_timer = maxf(0.0, hide_timer - delta)
        if hide_timer <= 0.0:
            hide_cooldown = maxf(0.0, hide_cooldown - delta)
        _move_player(delta)
        _move_guards(delta)
        _update_detection(delta)
        if state == "playing":
            _collect_items()
            _check_exit()
    queue_redraw()

func _check_exit() -> void:
    if player.distance_to(EXIT_POS) >= 54.0:
        return
    if collected < total_coins:
        return
    if key_required and not has_key:
        if locked_toast_cooldown <= 0.0:
            toast = _tr("المخرج مقفل! اجلب المفتاح أولاً", "Exit locked! Get the key first")
            toast_time = 1.6
            locked_toast_cooldown = 2.5
        return
    state = "won"
    stars_earned = _stars_for_time(elapsed)
    best_level = maxi(best_level, mini(level + 1, 20))
    if stars_earned > int(best_stars.get(level, 0)):
        best_stars[level] = stars_earned
    if not best_times.has(level) or elapsed < float(best_times[level]):
        best_times[level] = elapsed
    _spawn_particles(EXIT_POS, Color("#ffd15c"), 26)
    _save_progress()

func _move_player(delta: float) -> void:
    var offset := target - player
    walking = offset.length() > 5.0
    if not walking:
        return
    facing = offset.normalized()
    walk_phase += delta * 11.0
    var step := offset.normalized() * PLAYER_SPEED * delta
    if step.length() > offset.length():
        step = offset
    var next_x := player + Vector2(step.x, 0)
    if not _blocked(next_x):
        player.x = next_x.x
    var next_y := player + Vector2(0, step.y)
    if not _blocked(next_y):
        player.y = next_y.y

func _blocked(point: Vector2) -> bool:
    var body := Rect2(point - Vector2(17, 17), Vector2(34, 34))
    for b in buildings:
        if body.intersects(b.grow(-5)):
            return true
    for obstacle in obstacles:
        if body.intersects(obstacle.grow(-3)):
            return true
    return point.x < 62 or point.x > 658 or point.y < 150 or point.y > 1138

func _move_guards(delta: float) -> void:
    for i in range(guards.size()):
        var g: Vector2 = guards[i]
        var speed := GUARD_BASE_SPEED + float(level) * 3.0
        g.x += guard_dirs[i].x * speed * delta
        guard_phases[i] += delta * speed * 0.11
        if absf(g.x - guard_origins[i].x) > guard_spans[i]:
            guard_dirs[i] = -guard_dirs[i]
            g.x = guard_origins[i].x + signf(g.x - guard_origins[i].x) * guard_spans[i]
        guards[i] = g

func _line_of_sight(a: Vector2, b: Vector2) -> bool:
    var steps := int(a.distance_to(b) / 18.0)
    for s in range(1, steps):
        var p := a.lerp(b, float(s) / float(maxi(steps, 1)))
        for building in buildings:
            if building.grow(-4).has_point(p):
                return false
    return true

func _update_detection(delta: float) -> void:
    var seen := false
    var fastest_rate := 0.0
    var vision_range := minf(190.0 + float(level) * 2.0, 232.0)
    for i in range(guards.size()):
        var g: Vector2 = guards[i]
        var dist := g.distance_to(player)
        guard_seeing[i] = false
        if dist < TOUCH_CATCH_DIST:
            _caught()
            return
        if hide_timer > 0.0 or dist > vision_range:
            continue
        var to_player := (player - g).normalized()
        var in_cone := guard_dirs[i].dot(to_player) > cos(VISION_HALF_ANGLE)
        var close_by := dist < 72.0
        if (in_cone or close_by) and _line_of_sight(g, player):
            guard_seeing[i] = true
            seen = true
            var closeness := 1.0 - clampf(dist / vision_range, 0.0, 1.0)
            var rate := lerpf(0.5, 1.5, closeness)
            if close_by:
                rate = maxf(rate, 1.15)
            fastest_rate = maxf(fastest_rate, rate)
    if seen:
        detection = minf(1.0, detection + fastest_rate * delta)
    else:
        detection = maxf(0.0, detection - 0.35 * delta)
    if detection >= 1.0:
        _caught()

func _caught() -> void:
    state = "caught"
    detection = 1.0
    toast = _tr("تم كشفك! حاول مرة أخرى", "Caught! Try again")
    toast_time = 1.6

func _collect_items() -> void:
    for i in range(coins.size() - 1, -1, -1):
        if coins[i].distance_to(player) < 30.0:
            _spawn_particles(coins[i], Color("#ffd15c"), 14)
            coins.remove_at(i)
            collected += 1
            toast = _tr("رائع! حصلت على قطعة نقدية", "Nice! Coin collected")
            toast_time = 1.2
    if key_required and not has_key and key_pos.distance_to(player) < 34.0:
        has_key = true
        _spawn_particles(key_pos, Color("#ffe8a5"), 20)
        toast = _tr("وجدت المفتاح! توجه إلى المخرج", "Key found! Head to the exit")
        toast_time = 1.8

func _spawn_particles(pos: Vector2, color: Color, count: int) -> void:
    for n in range(count):
        var angle := TAU * float(n) / float(count) + pulse
        var speed := 55.0 + float((n * 37) % 70)
        particles.append({
            "pos": pos,
            "vel": Vector2(cos(angle), sin(angle)) * speed,
            "life": 0.65,
            "color": color
        })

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

func _try_hide() -> void:
    if hide_timer > 0.0 or hide_cooldown > 0.0:
        return
    hide_timer = HIDE_DURATION
    hide_cooldown = HIDE_COOLDOWN
    toast = _tr("اختباء مؤقت", "Temporary hiding")
    toast_time = 1.0

func _input(event: InputEvent) -> void:
    if event is InputEventScreenTouch and event.pressed:
        _handle_tap(event.position)
    elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
        _handle_tap(event.position)
    elif event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_SPACE and state == "playing":
            _try_hide()
        elif event.keycode == KEY_ESCAPE:
            if state == "playing":
                state = "paused"
            elif state == "paused":
                state = "playing"

func _handle_tap(screen_pos: Vector2) -> void:
    var p := Vector2(screen_pos.x * W / get_viewport_rect().size.x, screen_pos.y * H / get_viewport_rect().size.y)
    if state == "menu":
        if BTN_PRIMARY.has_point(p):
            level = 1
            _setup_level()
        elif BTN_SECONDARY.has_point(p):
            level = clampi(best_level, 1, 20)
            _setup_level()
        elif BTN_LANGUAGE.has_point(p):
            language = "en" if language == "ar" else "ar"
            _save_progress()
    elif state == "playing":
        if p.distance_to(PAUSE_CENTER) <= PAUSE_RADIUS:
            state = "paused"
        elif BTN_HIDE.has_point(p):
            _try_hide()
        elif p.y > 132.0 and p.y < 1150.0:
            target = Vector2(clampf(p.x, 70, 650), clampf(p.y, 190, 1110))
    elif state == "paused":
        if BTN_PRIMARY.has_point(p):
            state = "playing"
        elif BTN_SECONDARY.has_point(p):
            state = "menu"
    elif state == "won":
        if BTN_OVERLAY.has_point(p):
            if level < 20:
                level += 1
                _setup_level()
            else:
                level = 1
                _setup_level()
                state = "menu"
    elif state == "caught":
        if BTN_OVERLAY.has_point(p):
            _setup_level()

func _tr(ar: String, en: String) -> String:
    return ar if language == "ar" else en

func _format_time(t: float) -> String:
    var total := int(t)
    return "%d:%02d" % [int(total / 60), total % 60]

func _draw() -> void:
    _draw_city()
    _draw_vision_cones()
    _draw_game_objects()
    _draw_particles()
    _draw_hud()
    if state == "playing" and detection > 0.6:
        var alpha := 0.10 + 0.10 * sin(pulse * 10.0)
        draw_rect(Rect2(0, 0, W, 10), Color(0.9, 0.2, 0.2, alpha))
        draw_rect(Rect2(0, H - 10, W, 10), Color(0.9, 0.2, 0.2, alpha))
        draw_rect(Rect2(0, 0, 10, H), Color(0.9, 0.2, 0.2, alpha))
        draw_rect(Rect2(W - 10, 0, 10, H), Color(0.9, 0.2, 0.2, alpha))
    if state != "playing":
        _draw_overlay()

func _draw_city() -> void:
    draw_rect(Rect2(0, 0, W, H), Color("#111b24"))
    draw_rect(Rect2(42, 150, 636, 990), Color("#303b40"))
    for y in range(160, 1140, 42):
        draw_line(Vector2(45, y), Vector2(675, y), Color(0.75, 0.82, 0.78, 0.045), 1.0)
    for x in range(60, 680, 54):
        draw_line(Vector2(x, 152), Vector2(x, 1140), Color(0.75, 0.82, 0.78, 0.035), 1.0)
    draw_rect(Rect2(42, 150, 636, 42), Color("#777c76"))
    draw_rect(Rect2(42, 1095, 636, 45), Color("#777c76"))
    draw_rect(Rect2(42, 150, 34, 990), Color("#777c76"))
    draw_rect(Rect2(644, 150, 34, 990), Color("#777c76"))
    for x in range(86, 640, 68):
        draw_line(Vector2(x, 171), Vector2(x + 28, 171), Color("#d3cbb1"), 3.0)
        draw_line(Vector2(x, 1117), Vector2(x + 28, 1117), Color("#d3cbb1"), 3.0)
    var signs := [_tr("السوق", "MARKET"), _tr("المقهى", "CAFE"), _tr("الفندق", "HOTEL"), _tr("المتجر", "STORE"), "", ""]
    var walls := [Color("#53636a"), Color("#495c67"), Color("#59615e"), Color("#4e5c62"), Color("#485458"), Color("#485458")]
    var accents := [Color("#d19a53"), Color("#c47c59"), Color("#8caa9b"), Color("#d1ad65"), Color("#9caa9e"), Color("#9caa9e")]
    for i in range(buildings.size()):
        _draw_building(buildings[i], walls[i], signs[i], accents[i])
    _draw_car(obstacles[0], Color("#9a5147"))
    _draw_car(obstacles[1], Color("#426e7a"))
    _draw_car(obstacles[2], Color("#a18b55"))
    _draw_bin(obstacles[3])
    _draw_bin(obstacles[4])
    _draw_lamp(Vector2(310, 225))
    _draw_lamp(Vector2(410, 925))
    _draw_lamp(Vector2(590, 500))
    _draw_lamp(Vector2(130, 750))
    for pos in [Vector2(88, 455), Vector2(632, 455), Vector2(88, 760), Vector2(632, 760)]:
        draw_rect(Rect2(pos - Vector2(12, 9), Vector2(24, 18)), Color("#72583e"), true, 3.0)
        draw_circle(pos + Vector2(0, -9), 13, Color("#4b7959"))
        draw_circle(pos + Vector2(-5, -13), 6, Color("#6e9b68"))
    # Exit arch; locked until the key is held on key levels.
    var locked := key_required and not has_key
    var glow := 0.13 + 0.05 * sin(pulse * 3.0)
    draw_circle(EXIT_POS, 46, Color(0.95, 0.72, 0.28, glow))
    draw_circle(EXIT_POS, 30, Color("#8a8f8c") if locked else Color("#e7bd62"))
    draw_circle(EXIT_POS, 22, Color("#293c3b"))
    if locked:
        draw_rect(Rect2(EXIT_POS + Vector2(-10, -2), Vector2(20, 17)), Color("#d8b45c"), true, 3.0)
        draw_arc(EXIT_POS + Vector2(0, -2), 8.0, PI, TAU, 14, Color("#d8b45c"), 3.5)
        draw_circle(EXIT_POS + Vector2(0, 6), 3.5, Color("#293c3b"))
    else:
        _draw_text(_tr("مخرج", "EXIT"), EXIT_POS + Vector2(0, 6), 15, Color("#ffe8a5"), true)

func _draw_building(r: Rect2, wall: Color, sign: String, accent: Color) -> void:
    draw_rect(Rect2(r.position + Vector2(8, 10), r.size), Color(0, 0, 0, 0.30))
    draw_rect(r, Color("#222b30"))
    draw_rect(Rect2(r.position + Vector2(5, 5), r.size - Vector2(10, 10)), wall)
    draw_rect(Rect2(r.position + Vector2(13, 13), r.size - Vector2(26, 26)), wall.lightened(0.12), false, 2.0)
    draw_rect(Rect2(r.position + Vector2(16, 38), Vector2(25, 18)), Color("#35434a"), true, 3.0)
    draw_rect(Rect2(r.end - Vector2(43, 61), Vector2(27, 20)), Color("#35434a"), true, 3.0)
    draw_line(r.position + Vector2(12, r.size.y - 32), r.end - Vector2(12, 32), Color(0.9, 0.9, 0.8, 0.15), 2.0)
    for wx in range(int(r.position.x + 24), int(r.end.x - 20), 42):
        for wy in range(int(r.position.y + 66), int(r.end.y - 28), 45):
            draw_rect(Rect2(wx, wy, 21, 27), Color("#263941"))
            draw_rect(Rect2(wx + 3, wy + 3, 15, 19), accent.darkened(0.18))
            draw_line(Vector2(wx + 10, wy + 3), Vector2(wx + 10, wy + 22), Color("#5a6867"), 1.0)
    if sign != "":
        draw_rect(Rect2(r.position.x + 17, r.position.y + 8, r.size.x - 34, 27), Color("#263b40"), true, 4.0)
        _draw_text(sign, Vector2(r.get_center().x, r.position.y + 27), 13, accent, true)

func _draw_car(r: Rect2, body: Color) -> void:
    draw_rect(Rect2(r.position + Vector2(3, 6), r.size), Color(0, 0, 0, 0.3), true, 10.0)
    draw_rect(r, body, true, 10.0)
    draw_rect(Rect2(r.position + Vector2(17, 6), Vector2(r.size.x - 34, r.size.y - 12)), Color("#253740"), true, 6.0)
    draw_rect(Rect2(r.position + Vector2(23, 9), Vector2(r.size.x - 46, 8)), Color("#91a9aa"), true, 3.0)
    draw_circle(r.position + Vector2(12, 8), 4, Color("#f4dfa0"))
    draw_circle(r.position + Vector2(r.size.x - 12, 8), 4, Color("#f4dfa0"))
    draw_circle(r.position + Vector2(12, r.size.y - 7), 4, Color("#262b2d"))
    draw_circle(r.position + Vector2(r.size.x - 12, r.size.y - 7), 4, Color("#262b2d"))

func _draw_bin(r: Rect2) -> void:
    draw_rect(Rect2(r.position + Vector2(3, 4), r.size), Color(0, 0, 0, 0.24))
    draw_rect(r, Color("#36554e"), true, 4.0)
    draw_rect(Rect2(r.position.x - 2, r.position.y - 4, r.size.x + 4, 7), Color("#91a69a"), true, 2.0)
    draw_line(r.position + Vector2(10, 7), r.position + Vector2(10, r.size.y - 3), Color("#a1b3a6"), 2.0)

func _draw_lamp(p: Vector2) -> void:
    draw_circle(p, 44, Color(1.0, 0.77, 0.38, 0.055))
    draw_circle(p, 30, Color(1.0, 0.77, 0.38, 0.07))
    draw_circle(p, 17, Color(1.0, 0.77, 0.38, 0.06))
    draw_line(p + Vector2(0, 5), p + Vector2(0, 29), Color("#aeb7ad"), 4.0)
    draw_circle(p, 6, Color("#ffe3a1"))

func _draw_vision_cones() -> void:
    if state == "menu":
        return
    var vision_range := minf(190.0 + float(level) * 2.0, 232.0)
    for i in range(guards.size()):
        var g: Vector2 = guards[i]
        var base_angle := guard_dirs[i].angle()
        var points := PackedVector2Array()
        points.append(g)
        var segments := 18
        for s in range(segments + 1):
            var a := base_angle - VISION_HALF_ANGLE + 2.0 * VISION_HALF_ANGLE * float(s) / float(segments)
            points.append(g + Vector2(cos(a), sin(a)) * vision_range)
        var seeing := i < guard_seeing.size() and guard_seeing[i]
        var color := Color(0.95, 0.25, 0.2, 0.20) if seeing else Color(1.0, 0.82, 0.35, 0.10)
        draw_colored_polygon(points, color)

func _draw_key_icon(center: Vector2, scale_factor: float, color: Color) -> void:
    draw_arc(center + Vector2(-8, 0) * scale_factor, 8.0 * scale_factor, 0.0, TAU, 20, color, 4.0 * scale_factor)
    draw_line(center, center + Vector2(20, 0) * scale_factor, color, 4.0 * scale_factor)
    draw_line(center + Vector2(14, 0) * scale_factor, center + Vector2(14, 8) * scale_factor, color, 4.0 * scale_factor)
    draw_line(center + Vector2(20, 0) * scale_factor, center + Vector2(20, 10) * scale_factor, color, 4.0 * scale_factor)

func _draw_game_objects() -> void:
    for c in coins:
        var bob := sin(pulse * 3.0 + c.x) * 3.0
        draw_circle(c + Vector2(0, bob + 5), 12, Color(0, 0, 0, 0.25))
        draw_circle(c + Vector2(0, bob), 21, Color(1.0, 0.78, 0.25, 0.13))
        draw_circle(c + Vector2(0, bob), 12, Color("#ffd15c"))
        draw_arc(c + Vector2(0, bob), 8.0, 0.0, TAU, 20, Color("#c9932e"), 2.0)
        draw_circle(c + Vector2(-3, bob - 4), 4, Color("#fff4c5"))
    if key_required and not has_key and key_pos != Vector2.ZERO:
        var bob := sin(pulse * 3.5) * 3.0
        draw_circle(key_pos + Vector2(0, bob), 30, Color(1.0, 0.85, 0.4, 0.16 + 0.06 * sin(pulse * 4.0)))
        _draw_key_icon(key_pos + Vector2(0, bob), 1.15, Color("#ffd76a"))
    for i in range(guards.size()):
        _draw_guard(i)
    _draw_person(player, facing, Color("#238ca4") if hide_timer <= 0.0 else Color("#17677b"))
    if hide_timer > 0.0:
        draw_circle(player, 34, Color(0.25, 0.9, 0.65, 0.10))
        draw_arc(player, 34.0, -PI / 2.0, -PI / 2.0 + TAU * hide_timer / HIDE_DURATION, 32, Color("#57d9a3"), 3.0)

func _draw_guard(i: int) -> void:
    var g: Vector2 = guards[i]
    var dir := guard_dirs[i]
    var phase := guard_phases[i]
    var bob := absf(sin(phase)) * 3.0
    var body := g + Vector2(0, -bob)
    draw_circle(g + Vector2(2, 14), 20, Color(0, 0, 0, 0.30))
    var swing := sin(phase) * 9.0
    draw_line(body + Vector2(-5, 12), body + Vector2(-5 + swing, 24), Color("#2b2f36"), 6.0)
    draw_line(body + Vector2(5, 12), body + Vector2(5 - swing, 24), Color("#3a3f47"), 6.0)
    draw_circle(body, 21, Color("#842f37"))
    draw_line(body + Vector2(-16, 2), body + Vector2(-22, 10 - swing * 0.5), Color("#d7a77e"), 5.0)
    draw_line(body + Vector2(16, 2), body + Vector2(22, 10 + swing * 0.5), Color("#d7a77e"), 5.0)
    draw_circle(body + Vector2(dir.x * 3.0, -6), 14, Color("#d16a60"))
    draw_arc(body + Vector2(dir.x * 3.0, -8), 14.0, PI, TAU, 18, Color("#3a3f47"), 6.0)
    draw_circle(body + Vector2(dir.x * 7.0 - 5.0, -8), 3, Color.WHITE)
    draw_circle(body + Vector2(dir.x * 7.0 + 5.0, -8), 3, Color.WHITE)
    draw_circle(body + Vector2(dir.x * 9.0 - 5.0, -8), 1.5, Color("#242a2c"))
    draw_circle(body + Vector2(dir.x * 9.0 + 5.0, -8), 1.5, Color("#242a2c"))
    var seeing := i < guard_seeing.size() and guard_seeing[i]
    draw_arc(body, 23.0, 0.0, TAU, 24, Color("#ff5a4d") if seeing else Color("#f0a08b"), 2.5 if seeing else 2.0)
    if seeing:
        _draw_text("!", body + Vector2(0, -34), 30, Color("#ff6b5e"), true)

func _draw_person(p: Vector2, direction: Vector2, shirt: Color) -> void:
    var angle := direction.angle()
    var side := Vector2(-sin(angle), cos(angle))
    var forward := direction.normalized()
    var swing := sin(walk_phase) * 7.0 if walking else 0.0
    draw_circle(p + Vector2(2, 12), 17.0, Color(0, 0, 0, 0.30))
    var leg_a := p + side * 5.0 - forward * swing * 0.55
    var leg_b := p - side * 5.0 + forward * swing * 0.55
    draw_line(leg_a + Vector2(0, 5), leg_a + forward * 12.0 + Vector2(0, 5), Color("#202b32"), 6.0)
    draw_line(leg_b + Vector2(0, 5), leg_b - forward * 8.0 + Vector2(0, 5), Color("#303a40"), 6.0)
    draw_colored_polygon(PackedVector2Array([p + Vector2(-10, -7), p + Vector2(10, -7), p + Vector2(12, 10), p + Vector2(-12, 10)]), shirt)
    draw_line(p - side * 9.0, p - side * 13.0 + forward * swing * 0.45, Color("#d7a77e"), 5.0)
    draw_line(p + side * 9.0, p + side * 13.0 - forward * swing * 0.45, Color("#d7a77e"), 5.0)
    draw_circle(p - forward * 10.0, 10.0, Color("#c58e68"))
    draw_arc(p - forward * 10.0, 10.0, PI, TAU, 18, Color("#25272a"), 5.0)
    draw_circle(p - forward * 11.0 - side * 3.0, 1.5, Color("#242a2c"))
    draw_circle(p - forward * 11.0 + side * 3.0, 1.5, Color("#242a2c"))
    draw_arc(p, 18.0, 0.0, TAU, 24, Color("#b9e8e3"), 1.5)

func _draw_particles() -> void:
    for p in particles:
        var life := float(p["life"])
        var color: Color = p["color"]
        color.a = clampf(life / 0.65, 0.0, 1.0)
        draw_circle(p["pos"], 3.5, color)

func _draw_hud() -> void:
    draw_rect(Rect2(0, 0, W, 132), Color("#101820"))
    draw_line(Vector2(0, 131), Vector2(W, 131), Color("#c9a45b"), 2.0)
    _draw_text("SMART THIEF", Vector2(26, 48), 27, Color("#f6f0df"), false)
    _draw_text(_tr("اللص الذكي", "CITY HEIST"), Vector2(28, 82), 17, Color("#c6b98f"), false)
    _draw_text("%02d / 20" % level, Vector2(330, 49), 24, Color("#f2ce78"), true)
    _draw_text("%d / %d  ◈" % [collected, total_coins], Vector2(330, 91), 19, Color("#f4e1aa"), true)
    _draw_text(_format_time(elapsed), Vector2(495, 49), 22, Color("#d2ded8"), true)
    if key_required:
        _draw_key_icon(Vector2(482, 84), 0.85, Color("#ffd76a") if has_key else Color("#6d7a7d"))
    draw_circle(PAUSE_CENTER, PAUSE_RADIUS, Color("#273a40"))
    _draw_text("Ⅱ", PAUSE_CENTER + Vector2(0, 9), 27, Color.WHITE, true)
    # Detection meter directly under the HUD bar.
    if state == "playing" or state == "caught":
        draw_rect(Rect2(42, 138, 636, 12), Color(0, 0, 0, 0.45), true, 6.0)
        if detection > 0.0:
            var fill := Color("#ffd15c").lerp(Color("#e83a30"), detection)
            draw_rect(Rect2(42, 138, 636.0 * detection, 12), fill, true, 6.0)
        _draw_text(_tr("الكشف", "DETECTION"), Vector2(48, 168), 13, Color(1, 1, 1, 0.55), false)
    # Bottom action bar with hide cooldown state.
    draw_rect(Rect2(0, 1150, W, 130), Color("#101820"))
    draw_line(Vector2(0, 1150), Vector2(W, 1150), Color("#c9a45b"), 2.0)
    var hide_color := Color("#245a56")
    var hide_label := _tr("اختباء", "HIDE")
    if hide_timer > 0.0:
        hide_color = Color("#2e8a6e")
        hide_label = _tr("مختبئ %.0f" % ceilf(hide_timer), "HIDDEN %.0f" % ceilf(hide_timer))
    elif hide_cooldown > 0.0:
        hide_color = Color("#3c464c")
        hide_label = _tr("اختباء %.0f" % ceilf(hide_cooldown), "HIDE %.0f" % ceilf(hide_cooldown))
    draw_rect(BTN_HIDE, hide_color, true, 16.0)
    if hide_cooldown > 0.0 and hide_timer <= 0.0:
        var frac := 1.0 - hide_cooldown / HIDE_COOLDOWN
        draw_rect(Rect2(BTN_HIDE.position, Vector2(BTN_HIDE.size.x * frac, BTN_HIDE.size.y)), Color(0.25, 0.75, 0.6, 0.35), true, 16.0)
    _draw_text(hide_label, BTN_HIDE.get_center() + Vector2(0, 8), 23, Color.WHITE, true)
    _draw_text(_tr("المس الطريق للتحرك", "TAP TO MOVE"), Vector2(468, 1212), 17, Color("#c5d2ca"), true)
    if toast_time > 0.0:
        draw_rect(Rect2(120, 180, 480, 48), Color("#1b3436"), true, 12.0)
        _draw_text(toast, Vector2(360, 211), 17, Color("#f4e6bd"), true)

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
    draw_rect(Rect2(0, 0, W, H), Color(0.025, 0.055, 0.075, 0.86))
    draw_rect(Rect2(48, 330, 624, 620), Color("#1d3038"), true, 28.0)
    draw_rect(Rect2(58, 340, 604, 600), Color("#263c43"), false, 2.0)
    var heading := _tr("اللص الذكي", "SMART THIEF")
    var sub := _tr("مغامرة التسلل في المدينة", "A CITY STEALTH ADVENTURE")
    if state == "paused":
        heading = _tr("اللعبة متوقفة", "PAUSED")
        sub = _tr("خذ وقتك ثم أكمل المهمة", "Take a breath, then continue")
    elif state == "won":
        heading = _tr("أحسنت! المهمة اكتملت", "MISSION COMPLETE!")
        sub = _tr("جمعت كل القطع ووصلت للمخرج", "All loot collected. Exit reached.")
    elif state == "caught":
        heading = _tr("تم كشفك!", "YOU WERE SPOTTED")
        sub = _tr("ابتعد عن مخاريط رؤية الحراس", "Stay out of the vision cones")
    _draw_text(heading, Vector2(360, 465), 36, Color("#f5d58b"), true)
    _draw_text(sub, Vector2(360, 520), 18, Color("#d2ded8"), true)
    if state == "menu":
        _draw_text(_tr("اجمع العملات وتجنب الحراس", "COLLECT LOOT. AVOID GUARDS."), Vector2(360, 590), 17, Color("#b9c9c1"), true)
        _draw_text(_tr("نجومك: %d / 60" % _total_stars(), "YOUR STARS: %d / 60" % _total_stars()), Vector2(360, 632), 17, Color("#f2ce78"), true)
        _draw_button(BTN_PRIMARY, _tr("ابدأ اللعب", "NEW GAME"), Color("#b17a3d"))
        _draw_button(BTN_SECONDARY, _tr("متابعة المرحلة %02d" % best_level, "CONTINUE — LEVEL %02d" % best_level), Color("#376d68"))
        _draw_text(_tr("اللغة: العربية / English  •  اضغط للتغيير", "LANGUAGE: English / العربية  •  TAP TO SWITCH"), Vector2(360, 1000), 15, Color("#d2c59f"), true)
        _draw_text("20 " + _tr("مرحلة", "LEVELS") + "  •  " + _tr("تعمل دون إنترنت", "OFFLINE PLAY"), Vector2(360, 1070), 16, Color("#91aaa0"), true)
    elif state == "paused":
        _draw_button(BTN_PRIMARY, _tr("متابعة اللعب", "RESUME"), Color("#39786c"))
        _draw_button(BTN_SECONDARY, _tr("القائمة الرئيسية", "MAIN MENU"), Color("#59636a"))
    elif state == "won":
        for i in range(3):
            _draw_star(Vector2(270 + i * 90, 610), 36.0, i < stars_earned)
        _draw_text(_tr("وقتك: %s" % _format_time(elapsed), "YOUR TIME: %s" % _format_time(elapsed)), Vector2(360, 690), 20, Color("#d2ded8"), true)
        if best_times.has(level):
            _draw_text(_tr("أفضل وقت: %s" % _format_time(float(best_times[level])), "BEST TIME: %s" % _format_time(float(best_times[level]))), Vector2(360, 726), 16, Color("#91aaa0"), true)
        _draw_button(BTN_OVERLAY, _tr("المرحلة التالية", "NEXT LEVEL"), Color("#b17a3d"))
    else:
        _draw_button(BTN_OVERLAY, _tr("إعادة المحاولة", "TRY AGAIN"), Color("#a34f45"))

func _draw_button(r: Rect2, label: String, color: Color) -> void:
    draw_rect(Rect2(r.position + Vector2(0, 7), r.size), Color(0, 0, 0, 0.28), true, 18.0)
    draw_rect(r, color, true, 18.0)
    draw_rect(r.grow(-3), color.lightened(0.12), false, 2.0)
    _draw_text(label, r.get_center() + Vector2(0, 9), 25, Color("#fff8e8"), true)

func _draw_text(value: String, pos: Vector2, size: int, color: Color, centered := true) -> void:
    var font := ThemeDB.fallback_font
    var width := 650.0
    var x := pos.x - width * 0.5 if centered else pos.x
    draw_string(font, Vector2(x, pos.y), value, HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT, width, size, color)
