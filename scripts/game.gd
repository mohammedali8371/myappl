extends Node2D

# Smart Thief — polished lightweight 2D stealth game.
# All scenery is drawn procedurally to keep the APK asset-light.
const W := 720.0
const H := 1280.0
const PLAYER_SPEED := 270.0
const GUARD_BASE_SPEED := 72.0
const SAVE_PATH := "user://smart_thief_save.cfg"

var player := Vector2(360, 1060)
var target := Vector2(360, 1060)
var guards: Array[Vector2] = []
var guard_origins: Array[Vector2] = []
var guard_dirs: Array[Vector2] = []
var coins: Array[Vector2] = []
var buildings: Array[Rect2] = []
var collected := 0
var level := 1
var best_level := 1
var total_coins := 5
var state := "menu"
var language := "ar"
var hide_timer := 0.0
var elapsed := 0.0
var sound_on := true
var toast := ""
var toast_time := 0.0
var pulse := 0.0
var facing := Vector2.DOWN
var walk_phase := 0.0
var walking := false
var obstacles: Array[Rect2] = []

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

func _save_progress() -> void:
    var cfg := ConfigFile.new()
    cfg.set_value("progress", "best_level", best_level)
    cfg.set_value("settings", "language", language)
    cfg.save(SAVE_PATH)

func _setup_level() -> void:
    player = Vector2(360, 1060)
    target = player
    collected = 0
    elapsed = 0.0
    hide_timer = 0.0
    total_coins = 4 + mini(int((level - 1) / 4), 3)
    obstacles = [Rect2(95, 610, 82, 39), Rect2(543, 610, 82, 39), Rect2(314, 1000, 92, 40), Rect2(278, 606, 42, 42), Rect2(400, 606, 42, 42)]
    buildings = [
        Rect2(92, 260, 190, 154),
        Rect2(438, 248, 190, 172),
        Rect2(92, 820, 190, 164),
        Rect2(438, 812, 190, 172),
        Rect2(296, 492, 128, 104),
        Rect2(296, 690, 128, 104)
    ]
    coins.clear()
    var coin_spots := [
        Vector2(360, 220), Vector2(190, 470), Vector2(530, 470),
        Vector2(190, 730), Vector2(530, 730), Vector2(360, 900),
        Vector2(360, 610)
    ]
    for i in range(total_coins):
        coins.append(coin_spots[(i + level - 1) % coin_spots.size()])
    guards.clear()
    guard_origins.clear()
    guard_dirs.clear()
    var guard_count := mini(1 + int((level - 1) / 3), 5)
    var patrols := [
        Vector2(360, 390), Vector2(360, 640), Vector2(360, 860),
        Vector2(190, 600), Vector2(530, 600)
    ]
    for i in range(guard_count):
        var origin: Vector2 = patrols[i]
        guards.append(origin)
        guard_origins.append(origin)
        guard_dirs.append(Vector2.RIGHT if i % 2 == 0 else Vector2.LEFT)
    state = "playing"
    toast = ""

func _process(delta: float) -> void:
    pulse += delta
    if toast_time > 0.0:
        toast_time = maxf(0.0, toast_time - delta)
    if state == "playing":
        elapsed += delta
        hide_timer = maxf(0.0, hide_timer - delta)
        _move_player(delta)
        _move_guards(delta)
        _collect_coins()
        if player.distance_to(Vector2(360, 176)) < 54.0 and collected >= total_coins:
            state = "won"
            best_level = maxi(best_level, mini(level + 1, 20))
            _save_progress()
    queue_redraw()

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
        var origin: Vector2 = guard_origins[i]
        var span := 92.0 + float((i + level) % 3) * 24.0
        if absf(g.x - origin.x) > span:
            guard_dirs[i] = -guard_dirs[i]
        guards[i] = g
        if hide_timer <= 0.0 and g.distance_to(player) < 36.0:
            state = "caught"
            toast = _tr("تم كشفك! حاول مرة أخرى", "Caught! Try again")
            return

func _collect_coins() -> void:
    for i in range(coins.size() - 1, -1, -1):
        if coins[i].distance_to(player) < 30.0:
            coins.remove_at(i)
            collected += 1
            toast = _tr("رائع! حصلت على قطعة نقدية", "Nice! Coin collected")
            toast_time = 1.2

func _input(event: InputEvent) -> void:
    if event is InputEventScreenTouch and event.pressed:
        _handle_tap(event.position)
    elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
        _handle_tap(event.position)
    elif event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_SPACE and state == "playing":
            hide_timer = 2.5
        elif event.keycode == KEY_ESCAPE:
            if state == "playing":
                state = "paused"
            elif state == "paused":
                state = "playing"

func _handle_tap(screen_pos: Vector2) -> void:
    var p := Vector2(screen_pos.x * W / get_viewport_rect().size.x, screen_pos.y * H / get_viewport_rect().size.y)
    if state == "menu":
        if p.y > 690 and p.y < 860:
            level = 1
            _setup_level()
        elif p.y > 870 and p.y < 1010:
            level = clampi(best_level, 1, 20)
            _setup_level()
        elif p.y > 1030:
            language = "en" if language == "ar" else "ar"
            _save_progress()
    elif state == "playing":
        if p.y < 145 and p.x > 560:
            state = "paused"
        elif p.y > 1120 and p.x < 230:
            hide_timer = 2.5
            toast = _tr("اختباء مؤقت", "Temporary hiding")
            toast_time = 1.0
        else:
            target = Vector2(clampf(p.x, 70, 650), clampf(p.y, 190, 1110))
    elif state == "paused":
        if p.y > 690 and p.y < 850:
            state = "playing"
        elif p.y > 860:
            state = "menu"
    elif state == "won":
        if level < 20:
            level += 1
            _setup_level()
        else:
            level = 1
            state = "menu"
    elif state == "caught":
        _setup_level()

func _tr(ar: String, en: String) -> String:
    return ar if language == "ar" else en

func _draw() -> void:
    _draw_city()
    _draw_game_objects()
    _draw_hud()
    if state != "playing":
        _draw_overlay()

func _draw_city() -> void:
    draw_rect(Rect2(0, 0, W, H), Color("#111b24"))
    # Deep blue city blocks and a textured asphalt courtyard.
    draw_rect(Rect2(42, 150, 636, 990), Color("#303b40"))
    for y in range(160, 1140, 42):
        draw_line(Vector2(45, y), Vector2(675, y), Color(0.75, 0.82, 0.78, 0.045), 1.0)
    for x in range(60, 680, 54):
        draw_line(Vector2(x, 152), Vector2(x, 1140), Color(0.75, 0.82, 0.78, 0.035), 1.0)
    # Sidewalks, curb stones and road paint.
    draw_rect(Rect2(42, 150, 636, 42), Color("#777c76"))
    draw_rect(Rect2(42, 1095, 636, 45), Color("#777c76"))
    draw_rect(Rect2(42, 150, 34, 990), Color("#777c76"))
    draw_rect(Rect2(644, 150, 34, 990), Color("#777c76"))
    for x in range(86, 640, 68):
        draw_line(Vector2(x, 171), Vector2(x + 28, 171), Color("#d3cbb1"), 3.0)
        draw_line(Vector2(x, 1117), Vector2(x + 28, 1117), Color("#d3cbb1"), 3.0)
    # Building shells, rooftop details and glowing windows.
    _draw_building(buildings[0], Color("#53636a"), _tr("السوق", "MARKET"), Color("#d19a53"))
    _draw_building(buildings[1], Color("#495c67"), _tr("المقهى", "CAFE"), Color("#c47c59"))
    _draw_building(buildings[2], Color("#59615e"), _tr("الفندق", "HOTEL"), Color("#8caa9b"))
    _draw_building(buildings[3], Color("#4e5c62"), _tr("المتجر", "STORE"), Color("#d1ad65"))
    _draw_building(buildings[4], Color("#485458"), "", Color("#9caa9e"))
    _draw_building(buildings[5], Color("#485458"), "", Color("#9caa9e"))
    # Alley props and parked vehicles.
    _draw_car(Rect2(95, 610, 82, 39), Color("#9a5147"))
    _draw_car(Rect2(543, 610, 82, 39), Color("#426e7a"))
    _draw_car(Rect2(314, 1000, 92, 40), Color("#a18b55"))
    _draw_bin(Rect2(280, 610, 38, 34))
    _draw_bin(Rect2(402, 610, 38, 34))
    _draw_lamp(Vector2(310, 225))
    _draw_lamp(Vector2(410, 925))
    _draw_lamp(Vector2(590, 500))
    _draw_lamp(Vector2(130, 750))
    # Decorative planters.
    for pos in [Vector2(88, 455), Vector2(632, 455), Vector2(88, 760), Vector2(632, 760)]:
        draw_rect(Rect2(pos - Vector2(12, 9), Vector2(24, 18)), Color("#72583e"), true, 3.0)
        draw_circle(pos + Vector2(0, -9), 13, Color("#4b7959"))
        draw_circle(pos + Vector2(-5, -13), 6, Color("#6e9b68"))
    # Exit arch.
    draw_circle(Vector2(360, 176), 42, Color(0.95, 0.72, 0.28, 0.16))
    draw_circle(Vector2(360, 176), 30, Color("#e7bd62"))
    draw_circle(Vector2(360, 176), 22, Color("#293c3b"))
    _draw_text(_tr("مخرج", "EXIT"), Vector2(360, 182), 15, Color("#ffe8a5"), true)

func _draw_building(r: Rect2, wall: Color, sign: String, accent: Color) -> void:
    draw_rect(Rect2(r.position + Vector2(8, 10), r.size), Color(0, 0, 0, 0.30))
    draw_rect(r, Color("#222b30"))
    draw_rect(Rect2(r.position + Vector2(5, 5), r.size - Vector2(10, 10)), wall)
    draw_rect(Rect2(r.position + Vector2(13, 13), r.size - Vector2(26, 26)), wall.lightened(0.12), false, 2.0)
    # Roof ventilation units and skylights.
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
    draw_circle(p, 32, Color(1.0, 0.77, 0.38, 0.07))
    draw_circle(p, 18, Color(1.0, 0.77, 0.38, 0.05))
    draw_line(p + Vector2(0, 5), p + Vector2(0, 29), Color("#aeb7ad"), 4.0)
    draw_circle(p, 6, Color("#ffe3a1"))

func _draw_game_objects() -> void:
    for c in coins:
        var bob := sin(pulse * 3.0 + c.x) * 3.0
        draw_circle(c + Vector2(0, bob), 21, Color(1.0, 0.78, 0.25, 0.13))
        draw_circle(c + Vector2(0, bob), 12, Color("#ffd15c"))
        draw_circle(c + Vector2(-3, bob - 4), 4, Color("#fff4c5"))
    for g in guards:
        draw_circle(g + Vector2(2, 8), 23, Color(0, 0, 0, 0.28))
        draw_circle(g, 21, Color("#842f37"))
        draw_circle(g + Vector2(0, -5), 15, Color("#d16a60"))
        draw_circle(g + Vector2(-6, -8), 3, Color.WHITE)
        draw_circle(g + Vector2(6, -8), 3, Color.WHITE)
        draw_arc(g, 23, 0.0, TAU, 24, Color("#f0a08b"), 2.0)
    # Detailed animated player with articulated limbs.
    _draw_person(player, facing, Color("#238ca4") if hide_timer <= 0.0 else Color("#17677b"))
    if hide_timer > 0.0:
        draw_circle(player, 34, Color(0.25, 0.9, 0.65, 0.10))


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
    draw_colored_polygon(PackedVector2Array([p + Vector2(-10,-7), p + Vector2(10,-7), p + Vector2(12,10), p + Vector2(-12,10)]), shirt)
    draw_line(p - side * 9.0, p - side * 13.0 + forward * swing * 0.45, Color("#d7a77e"), 5.0)
    draw_line(p + side * 9.0, p + side * 13.0 - forward * swing * 0.45, Color("#d7a77e"), 5.0)
    draw_circle(p - forward * 10.0, 10.0, Color("#c58e68"))
    draw_arc(p - forward * 10.0, 10.0, PI, TAU, 18, Color("#25272a"), 5.0)
    draw_circle(p - forward * 11.0 - side * 3.0, 1.5, Color("#242a2c"))
    draw_circle(p - forward * 11.0 + side * 3.0, 1.5, Color("#242a2c"))
    draw_arc(p, 18.0, 0.0, TAU, 24, Color("#b9e8e3"), 1.5)

func _draw_hud() -> void:
    draw_rect(Rect2(0, 0, W, 132), Color("#101820"))
    draw_line(Vector2(0, 131), Vector2(W, 131), Color("#c9a45b"), 2.0)
    _draw_text("SMART THIEF", Vector2(26, 48), 27, Color("#f6f0df"), false)
    _draw_text(_tr("اللص الذكي", "CITY HEIST"), Vector2(28, 82), 17, Color("#c6b98f"), false)
    _draw_text("%02d / 20" % level, Vector2(360, 49), 24, Color("#f2ce78"), true)
    _draw_text("%d / %d  ◈" % [collected, total_coins], Vector2(360, 91), 19, Color("#f4e1aa"), true)
    draw_circle(Vector2(640, 58), 29, Color("#273a40"))
    _draw_text("Ⅱ", Vector2(640, 67), 27, Color.WHITE, true)
    # Bottom action bar.
    draw_rect(Rect2(0, 1150, W, 130), Color("#101820"))
    draw_line(Vector2(0, 1150), Vector2(W, 1150), Color("#c9a45b"), 2.0)
    draw_rect(Rect2(36, 1170, 190, 76), Color("#245a56"), true, 16.0)
    _draw_text(_tr("اختباء", "HIDE"), Vector2(131, 1218), 23, Color.WHITE, true)
    _draw_text(_tr("المس الطريق للتحرك", "TAP TO MOVE"), Vector2(468, 1212), 17, Color("#c5d2ca"), true)
    if toast_time > 0.0:
        draw_rect(Rect2(120, 145, 480, 48), Color("#1b3436"), true, 12.0)
        _draw_text(toast, Vector2(360, 176), 17, Color("#f4e6bd"), true)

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
        sub = _tr("ابتعد عن مجال رؤية الحراس", "Stay away from the guards")
    _draw_text(heading, Vector2(360, 465), 36, Color("#f5d58b"), true)
    _draw_text(sub, Vector2(360, 520), 18, Color("#d2ded8"), true)
    if state == "menu":
        _draw_text(_tr("اجمع العملات وتجنب الحراس", "COLLECT LOOT. AVOID GUARDS."), Vector2(360, 610), 17, Color("#b9c9c1"), true)
        _draw_button(Rect2(118, 690, 484, 112), _tr("ابدأ اللعب", "NEW GAME"), Color("#b17a3d"))
        _draw_button(Rect2(118, 830, 484, 96), _tr("متابعة المرحلة %02d" % best_level, "CONTINUE — LEVEL %02d" % best_level), Color("#376d68"))
        _draw_text(_tr("اللغة: العربية / English  •  اضغط للتغيير", "LANGUAGE: English / العربية  •  TAP TO SWITCH"), Vector2(360, 1000), 15, Color("#d2c59f"), true)
        _draw_text("20 " + _tr("مرحلة", "LEVELS") + "  •  " + _tr("تعمل دون إنترنت", "OFFLINE PLAY"), Vector2(360, 1070), 16, Color("#91aaa0"), true)
    elif state == "paused":
        _draw_button(Rect2(118, 690, 484, 112), _tr("متابعة اللعب", "RESUME"), Color("#39786c"))
        _draw_button(Rect2(118, 830, 484, 96), _tr("القائمة الرئيسية", "MAIN MENU"), Color("#59636a"))
    elif state == "won":
        _draw_button(Rect2(118, 750, 484, 112), _tr("المرحلة التالية", "NEXT LEVEL"), Color("#b17a3d"))
    else:
        _draw_button(Rect2(118, 750, 484, 112), _tr("إعادة المحاولة", "TRY AGAIN"), Color("#a34f45"))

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
