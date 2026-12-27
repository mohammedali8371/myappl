extends Node2D

const W := 720.0
const H := 1280.0
const PLAYER_SPEED := 300.0
const GUARD_SPEED := 90.0

var player := Vector2(360, 1040)
var target := Vector2(360, 1040)
var guards: Array[Vector2] = []
var guard_dirs: Array[Vector2] = []
var coins: Array[Vector2] = []
var collected := 0
var level := 1
var total_coins := 5
var state := "menu"
var language := "en"
var message := ""
var message_time := 0.0
var elapsed := 0.0
var hide_timer := 0.0

func _ready() -> void:
    _new_level()
    state = "menu"

func _new_level() -> void:
    player = Vector2(360, 1080)
    target = player
    collected = 0
    elapsed = 0.0
    total_coins = 4 + mini(level, 6)
    coins.clear()
    guards.clear()
    guard_dirs.clear()
    for i in range(total_coins):
        coins.append(Vector2(120 + float((i * 113 + level * 37) % 480), 260 + float((i * 173 + level * 59) % 650)))
    var count := mini(1 + int(level / 3), 4)
    for i in range(count):
        guards.append(Vector2(150 + float((i * 157 + level * 31) % 420), 300 + float((i * 211 + level * 47) % 520)))
        guard_dirs.append(Vector2.RIGHT if i % 2 == 0 else Vector2.LEFT)
    state = "playing"
    message = ""

func _process(delta: float) -> void:
    if state == "playing":
        elapsed += delta
        if hide_timer > 0.0:
            hide_timer = maxf(0.0, hide_timer - delta)
        var offset := target - player
        if offset.length() > 8.0:
            player += offset.normalized() * PLAYER_SPEED * delta
        for i in range(guards.size()):
            var g := guards[i]
            g += guard_dirs[i] * GUARD_SPEED * (1.0 + float(level) * 0.025) * delta
            if g.x < 95 or g.x > 625:
                guard_dirs[i] = -guard_dirs[i]
            guards[i] = g
            if hide_timer <= 0.0 and g.distance_to(player) < 42.0:
                state = "caught"
                message = "Caught! Try again."
        for i in range(coins.size() - 1, -1, -1):
            if coins[i].distance_to(player) < 34.0:
                coins.remove_at(i)
                collected += 1
        if player.distance_to(Vector2(360, 150)) < 58.0 and collected >= total_coins:
            state = "won"
            message = "Level complete!"
    if message_time > 0:
        message_time -= delta
    queue_redraw()

func _input(event: InputEvent) -> void:
    if event is InputEventScreenTouch and event.pressed:
        _handle_tap(event.position)
    elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
        _handle_tap(event.position)
    elif event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_SPACE and state == "playing":
            hide_timer = 2.0
        elif event.keycode == KEY_ENTER:
            _handle_tap(Vector2(360, 640))

func _handle_tap(pos: Vector2) -> void:
    var p := Vector2(pos.x * W / get_viewport_rect().size.x, pos.y * H / get_viewport_rect().size.y)
    if state == "menu":
        _new_level()
    elif state == "playing":
        if p.y < 150 and p.x > 560:
            state = "paused"
        elif p.y > 1140 and p.x < 180:
            hide_timer = 2.0
        else:
            target = Vector2(clampf(p.x, 70, 650), clampf(p.y, 190, 1130))
    elif state == "paused":
        if p.y > 700:
            state = "playing"
        else:
            state = "menu"
    elif state == "won":
        if level < 20:
            level += 1
            _new_level()
        else:
            level = 1
            state = "menu"
    elif state == "caught":
        _new_level()

func _draw() -> void:
    # Night-time city district: layered streets, sidewalks and detailed building roofs.
    draw_rect(Rect2(0, 0, W, H), Color("#101b24"))
    draw_rect(Rect2(42, 170, 636, 970), Color("#303b3d"))
    # Asphalt texture and lane markings.
    for y in range(190, 1130, 54):
        draw_line(Vector2(50, y), Vector2(670, y), Color("#394648"), 1.0)
    for x in range(70, 670, 92):
        draw_line(Vector2(x, 178), Vector2(x, 1132), Color("#394648"), 1.0)
    # Sidewalk strips around the playable block.
    draw_rect(Rect2(42, 170, 636, 48), Color("#777b73"))
    draw_rect(Rect2(42, 1090, 636, 50), Color("#777b73"))
    draw_rect(Rect2(42, 170, 42, 970), Color("#777b73"))
    draw_rect(Rect2(636, 170, 42, 970), Color("#777b73"))
    for x in range(92, 635, 82):
        draw_line(Vector2(x, 194), Vector2(x + 34, 194), Color("#c5c3ad"), 3.0)
        draw_line(Vector2(x, 1115), Vector2(x + 34, 1115), Color("#c5c3ad"), 3.0)

    # Realistic-looking building footprints with roof details and lit windows.
    _draw_building(Rect2(96, 260, 184, 150), Color("#555b60"), "MARKET")
    _draw_building(Rect2(438, 250, 170, 176), Color("#4b555c"), "CAFE")
    _draw_building(Rect2(100, 790, 190, 170), Color("#50585b"), "HOTEL")
    _draw_building(Rect2(430, 820, 178, 150), Color("#555b60"), "SHOP")
    # Small service buildings and alley details.
    _draw_building(Rect2(300, 470, 118, 96), Color("#454f53"), "")
    _draw_building(Rect2(300, 690, 118, 96), Color("#454f53"), "")
    _draw_car(Rect2(105, 600, 92, 42), Color("#8c4e43"))
    _draw_car(Rect2(515, 590, 92, 42), Color("#416b78"))
    _draw_car(Rect2(310, 1000, 92, 42), Color("#a28a55"))
    # Street lamps and pools of light.
    for lamp in [Vector2(315, 245), Vector2(410, 920), Vector2(590, 500), Vector2(130, 730)]:
        draw_circle(lamp, 30, Color(1.0, 0.78, 0.38, 0.08))
        draw_circle(lamp, 5, Color("#f8d88b"))
        draw_line(lamp + Vector2(0, 5), lamp + Vector2(0, 22), Color("#b7b9ad"), 3.0)
    # Hiding spots: dumpsters and crates, clearly distinguished from buildings.
    _draw_dumpster(Rect2(285, 600, 42, 34))
    _draw_dumpster(Rect2(390, 600, 42, 34))
    draw_rect(Rect2(75, 470, 180, 45), Color("#8b6848"))
    draw_rect(Rect2(465, 690, 180, 45), Color("#8b6848"))
    draw_rect(Rect2(270, 870, 180, 42), Color("#8b6848"))
    # Exit marker and collectible coins.
    draw_circle(Vector2(360, 150), 42, Color("#e2b84f"))
    _draw_label("EXIT", Vector2(360, 158), 25, Color("#263238"), true)
    for c in coins:
        draw_circle(c, 19, Color(1.0, 0.78, 0.25, 0.18))
        draw_circle(c, 12, Color("#ffd45c"))
        draw_circle(c + Vector2(-3, -3), 4, Color("#fff5c8"))
    # Guards and player with shadow/highlight treatment.
    for g in guards:
        draw_circle(g + Vector2(3, 7), 25, Color(0, 0, 0, 0.25))
        draw_circle(g, 25, Color("#a94443"))
        draw_circle(g + Vector2(0, -5), 17, Color("#e07b68"))
        draw_circle(g + Vector2(-7, -8), 4, Color.WHITE)
        draw_circle(g + Vector2(7, -8), 4, Color.WHITE)
        draw_line(g + Vector2(-26, 10), g + Vector2(26, 10), Color("#f5a08a"), 3)
    draw_circle(player + Vector2(3, 7), 25, Color(0, 0, 0, 0.25))
    draw_circle(player, 24, Color("#247b91") if hide_timer > 0.0 else Color("#269fbd"))
    draw_circle(player + Vector2(-7, -5), 5, Color.WHITE)
    draw_circle(player + Vector2(7, -5), 5, Color.WHITE)
    draw_arc(player, 27, 0.0, TAU, 32, Color("#8de5f2"), 2.0)

    # Premium compact HUD with bilingual labels.
    draw_rect(Rect2(0, 0, W, 135), Color("#101820"))
    draw_line(Vector2(0, 134), Vector2(W, 134), Color("#d4ad5a"), 2.0)
    _draw_label("SMART THIEF  |  اللص الذكي", Vector2(28, 52), 28, Color("#f4f0df"), false, HORIZONTAL_ALIGNMENT_LEFT)
    _draw_label("LEVEL %02d  •  COINS %d/%d  |  المرحلة" % [level, collected, total_coins], Vector2(28, 101), 20, Color("#f4cf70"), false, HORIZONTAL_ALIGNMENT_LEFT)
    _draw_label("HIDE  |  اختباء", Vector2(80, 1215), 22, Color("#f4f0df"), true)
    _draw_label("PAUSE  |  إيقاف", Vector2(620, 65), 18, Color("#f4f0df"), true)
    if hide_timer > 0.0:
        _draw_label("HIDDEN  |  مختبئ", Vector2(360, 230), 20, Color("#7ee0b0"), true)
    if state != "playing":
        draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.78))
        var heading := "SMART THIEF" if state == "menu" else ("PAUSED" if state == "paused" else ("YOU WIN!" if state == "won" else "CAUGHT!"))
        var sub := "Tap anywhere to start" if state == "menu" else ("Tap lower area to resume" if state == "paused" else ("Tap to continue" if state == "won" else "Tap to retry"))
        _draw_label(heading, Vector2(360, 520), 46, Color("#ffe08a"), true)
        _draw_label(sub, Vector2(360, 610), 23, Color.WHITE, true)
        _draw_label("Collect every coin, avoid guards, reach the exit.", Vector2(360, 680), 17, Color("#d8e4df"), true)

func _draw_building(rect: Rect2, roof: Color, sign_text: String) -> void:
    # Drop shadow, outer walls, inner roof panel and architectural seams.
    draw_rect(Rect2(rect.position + Vector2(7, 9), rect.size), Color(0, 0, 0, 0.30))
    draw_rect(rect, Color("#252d31"))
    draw_rect(Rect2(rect.position + Vector2(5, 5), rect.size - Vector2(10, 10)), roof)
    draw_rect(Rect2(rect.position + Vector2(12, 12), rect.size - Vector2(24, 24)), Color("#62696a"), false, 2.0)
    for wx in range(int(rect.position.x + 22), int(rect.end.x - 18), 38):
        for wy in range(int(rect.position.y + 28), int(rect.end.y - 18), 42):
            draw_rect(Rect2(wx, wy, 18, 23), Color("#273b43"))
            draw_rect(Rect2(wx + 2, wy + 2, 14, 17), Color("#d4b77a"))
            draw_line(Vector2(wx + 9, wy + 2), Vector2(wx + 9, wy + 19), Color("#5c625f"), 1.0)
    draw_rect(Rect2(rect.position.x + 8, rect.end.y - 24, rect.size.x - 16, 5), Color("#30383b"))
    if sign_text != "":
        draw_rect(Rect2(rect.position.x + 18, rect.position.y + 8, rect.size.x - 36, 22), Color("#263b40"))
        _draw_label(sign_text, Vector2(rect.get_center().x, rect.position.y + 25), 12, Color("#f2d59a"), true)

func _draw_car(rect: Rect2, body: Color) -> void:
    draw_rect(Rect2(rect.position + Vector2(3, 5), rect.size), Color(0, 0, 0, 0.3), true, 8.0)
    draw_rect(rect, body, true, 9.0)
    draw_rect(Rect2(rect.position + Vector2(18, 6), Vector2(rect.size.x - 36, rect.size.y - 12)), Color("#25363d"), true, 6.0)
    draw_rect(Rect2(rect.position + Vector2(22, 9), Vector2(rect.size.x - 44, 9)), Color("#8da6a8"), true, 3.0)
    draw_circle(rect.position + Vector2(13, 7), 4, Color("#e8d7a3"))
    draw_circle(rect.position + Vector2(rect.size.x - 13, 7), 4, Color("#e8d7a3"))

func _draw_dumpster(rect: Rect2) -> void:
    draw_rect(Rect2(rect.position + Vector2(3, 4), rect.size), Color(0, 0, 0, 0.25))
    draw_rect(rect, Color("#344f4b"), true, 4.0)
    draw_rect(Rect2(rect.position.x - 2, rect.position.y - 4, rect.size.x + 4, 7), Color("#789087"), true, 2.0)
    draw_line(rect.position + Vector2(8, 8), rect.position + Vector2(8, rect.size.y - 4), Color("#8ca59a"), 2.0)

func _draw_label(value: String, pos: Vector2, size: int, color: Color, centered := true, align := HORIZONTAL_ALIGNMENT_CENTER) -> void:
    var font := ThemeDB.fallback_font
    var width := 650.0
    var x := pos.x - width * 0.5 if centered else pos.x
    draw_string(font, Vector2(x, pos.y), value, align, width, size, color)
