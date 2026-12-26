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
    draw_rect(Rect2(0, 0, W, H), Color("#17252b"))
    draw_rect(Rect2(42, 170, 636, 970), Color("#263b3b"))
    # Decorative floor tiles
    for x in range(55, 680, 80):
        for y in range(185, 1140, 80):
            draw_rect(Rect2(x, y, 72, 72), Color("#2d4743"), false, 2.0)
    # Walls and hiding spots
    draw_rect(Rect2(75, 470, 180, 45), Color("#8b6848"))
    draw_rect(Rect2(465, 690, 180, 45), Color("#8b6848"))
    draw_rect(Rect2(270, 870, 180, 42), Color("#8b6848"))
    draw_rect(Rect2(42, 170, 636, 970), Color("#a7b7a3"), false, 8.0)
    draw_circle(Vector2(360, 150), 42, Color("#e2b84f"))
    _draw_label("EXIT", Vector2(360, 158), 25, Color("#263238"), true)
    for c in coins:
        draw_circle(c, 15, Color("#ffd45c"))
        draw_circle(c, 7, Color("#fff0a6"))
    for g in guards:
        draw_circle(g, 27, Color("#d85b55"))
        draw_circle(g + Vector2(-8, -4), 5, Color.WHITE)
        draw_circle(g + Vector2(8, -4), 5, Color.WHITE)
        draw_line(g + Vector2(-30, 0), g + Vector2(30, 0), Color("#ff9a86"), 4)
    draw_circle(player, 25, Color("#62c6e8", 0.35 if hide_timer > 0.0 else 1.0))
    draw_circle(player + Vector2(-7, -4), 5, Color.WHITE)
    draw_circle(player + Vector2(7, -4), 5, Color.WHITE)
    draw_rect(Rect2(0, 0, W, 135), Color("#101b20"))
    _draw_label("SMART THIEF", Vector2(34, 55), 32, Color("#f4f0df"), true, HORIZONTAL_ALIGNMENT_LEFT)
    _draw_label("LEVEL %02d   •   COINS %d/%d" % [level, collected, total_coins], Vector2(34, 105), 23, Color("#f4cf70"), true, HORIZONTAL_ALIGNMENT_LEFT)
    _draw_label("HIDE", Vector2(80, 1215), 24, Color("#f4f0df"), true)
    _draw_label("PAUSE", Vector2(620, 65), 22, Color("#f4f0df"), true)
    if hide_timer > 0:
        _draw_label("HIDDEN", Vector2(360, 205), 22, Color("#7ee0b0"), true)
    if state != "playing":
        draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.72))
        var heading := "SMART THIEF" if state == "menu" else ("PAUSED" if state == "paused" else ("YOU WIN!" if state == "won" else "CAUGHT!"))
        _draw_label(heading, Vector2(360, 520), 48, Color("#ffe08a"), true)
        var sub := "Tap anywhere to start" if state == "menu" else ("Tap lower area to resume" if state == "paused" else ("Tap to continue" if state == "won" else "Tap to retry"))
        _draw_label(sub, Vector2(360, 610), 25, Color.WHITE, true)
        _draw_label("Collect every coin, avoid guards, reach the exit.", Vector2(360, 680), 19, Color("#d8e4df"), false)

func _draw_label(value: String, pos: Vector2, size: int, color: Color, centered := true, align := HORIZONTAL_ALIGNMENT_CENTER) -> void:
    var font := ThemeDB.fallback_font
    var width := 650.0 if centered else 650.0
    var x := pos.x - width * 0.5 if centered else pos.x
    draw_string(font, Vector2(x, pos.y), value, align, width, size, color)
