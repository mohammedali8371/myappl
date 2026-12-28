extends Control
## HUD + menus drawn in code (1280x720 design space), Arabic / English.

var game: Node

func _draw() -> void:
	if game == null:
		return
	var vp := size
	var sx := vp.x / 1280.0
	var sy := vp.y / 720.0
	draw_set_transform(Vector2.ZERO, 0, Vector2(sx, sy))
	if game.state == "playing" or game.state == "paused":
		_draw_hud()
	if game.state != "playing":
		_draw_overlay()

func _text(value: String, pos: Vector2, font_size: int, color: Color, centered := true, width := 900.0) -> void:
	var font := ThemeDB.fallback_font
	var x := pos.x - width * 0.5 if centered else pos.x
	# shadow
	draw_string(font, Vector2(x + 2, pos.y + 2), value,
		HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT,
		width, font_size, Color(0, 0, 0, 0.65))
	draw_string(font, Vector2(x, pos.y), value,
		HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT,
		width, font_size, color)

func _panel(r: Rect2, color: Color, radius := 18) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.corner_radius_top_left = radius
	sb.corner_radius_top_right = radius
	sb.corner_radius_bottom_left = radius
	sb.corner_radius_bottom_right = radius
	sb.border_color = Color(1, 1, 1, 0.14)
	sb.set_border_width_all(2)
	draw_style_box(sb, r)

func _draw_hud() -> void:
	# top bar
	_panel(Rect2(18, 14, 470, 92), Color(0.04, 0.07, 0.11, 0.72))
	_text("SMART THIEF 3D", Vector2(42, 52), 30, Color("#f6e7bd"), false, 430)
	_text(game._tr("المرحلة %02d / 20" % game.level, "LEVEL %02d / 20" % game.level),
		Vector2(42, 90), 22, Color("#cfe0d8"), false, 430)
	# loot + timer
	_panel(Rect2(505, 14, 300, 92), Color(0.04, 0.07, 0.11, 0.72))
	_text("$%d / $%d" % [game.loot, game.loot_target], Vector2(655, 56), 34,
		Color("#8fe388") if game.loot >= game.loot_target else Color("#ffd98a"))
	var t := int(game.elapsed)
	_text("%02d:%02d" % [t / 60, t % 60], Vector2(655, 94), 22, Color("#d8e4ea"))
	# pause button
	draw_circle(Vector2(1215, 62), 40, Color(0.04, 0.07, 0.11, 0.75))
	draw_arc(Vector2(1215, 62), 40, 0, TAU, 40, Color(1, 1, 1, 0.35), 2.5)
	_text("❚❚", Vector2(1215, 74), 30, Color.WHITE)
	# detection meter
	if game.detection > 0.02:
		_panel(Rect2(440, 122, 400, 34), Color(0, 0, 0, 0.6), 12)
		var w: float = 384.0 * game.detection
		var col := Color("#ffb84d").lerp(Color("#ff3b30"), game.detection)
		_panel(Rect2(448, 130, w, 18), col, 8)
		_text(game._tr("👁 يُكشف أمرك!", "👁 BEING SPOTTED!"), Vector2(640, 108), 24, Color("#ff8a80"))
	# toast
	if game.toast_time > 0 and game.toast != "":
		_panel(Rect2(340, 168, 600, 52), Color(0.05, 0.12, 0.12, 0.82), 14)
		_text(game.toast, Vector2(640, 203), 25, Color("#f4e6bd"))
	# search progress
	if game.searching >= 0:
		_panel(Rect2(490, 560, 300, 30), Color(0, 0, 0, 0.65), 10)
		_panel(Rect2(496, 566, 288.0 * game.search_progress, 18), Color("#ffd98a"), 8)
		_text(game._tr("جارٍ التفتيش…", "SEARCHING…"), Vector2(640, 548), 22, Color("#ffe9b8"))
	# joystick
	var joy_base := Vector2(150, 560)
	if game.joy_id != -1:
		var vp := size
		joy_base = Vector2(game.joy_origin.x * 1280.0 / vp.x, game.joy_origin.y * 720.0 / vp.y)
	draw_circle(joy_base, 78, Color(1, 1, 1, 0.10))
	draw_arc(joy_base, 78, 0, TAU, 48, Color(1, 1, 1, 0.35), 3.0)
	# direction arrows so stick directions are unambiguous
	for a in [Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0)]:
		var tip: Vector2 = joy_base + a * 66.0
		var side := Vector2(-a.y, a.x) * 10.0
		draw_colored_polygon(PackedVector2Array([tip, tip - a * 18.0 + side, tip - a * 18.0 - side]),
			Color(1, 1, 1, 0.45))
	draw_circle(joy_base + game.joy_vec * 46.0, 36, Color(1, 1, 1, 0.30))
	_draw_objective()
	# action buttons
	_action_button(Vector2(1150, 590), 58, game._tr("سرقة", "STEAL"), Color("#b17a3d"))
	var hide_col := Color("#2e7d6b") if game.hide_cooldown <= 0 else Color("#4a555e")
	_action_button(Vector2(1015, 625), 50,
		game._tr("اختباء", "HIDE") if game.hide_cooldown <= 0 else "%d" % int(ceil(game.hide_cooldown)), hide_col)
	if game.hide_timer > 0:
		_text(game._tr("🫥 مختبئ", "🫥 HIDDEN"), Vector2(640, 250), 26, Color("#9fe8c9"))

func _draw_objective() -> void:
	# Golden objective compass: arrow + distance to door / escape car.
	if game.state != "playing":
		return
	var goal: Vector3 = game.objective_pos()
	var to_goal: Vector3 = goal - game.player_pos
	to_goal.y = 0
	var dist := to_goal.length()
	var label: String
	if game.loot >= game.loot_target:
		label = game._tr("اهرب إلى السيارة", "ESCAPE CAR")
	elif game._inside_house(game.player_pos):
		label = game._tr("اجمع الغنيمة", "STEAL LOOT")
	else:
		label = game._tr("باب البيت المستهدف", "TARGET HOUSE DOOR")
	_panel(Rect2(830, 14, 300, 92), Color(0.04, 0.07, 0.11, 0.72))
	_text(label, Vector2(1028, 52), 21, Color("#ffd98a"), true, 200.0)
	_text("%dm" % int(round(dist)), Vector2(1028, 90), 24, Color("#e8f0e8"), true, 200.0)
	# arrow rotated relative to camera view (up = straight ahead on screen)
	var look := Vector3(-sin(game.cam_yaw), 0, -cos(game.cam_yaw))
	var right := Vector3(-look.z, 0, look.x)
	var ang := atan2(to_goal.normalized().dot(right), to_goal.normalized().dot(look))
	var centre := Vector2(880, 60)
	var dir2 := Vector2(sin(ang), -cos(ang))
	var side2 := Vector2(-dir2.y, dir2.x)
	draw_circle(centre, 34, Color(1, 0.78, 0.25, 0.16))
	draw_arc(centre, 34, 0, TAU, 40, Color(1, 0.78, 0.25, 0.6), 2.5)
	draw_colored_polygon(PackedVector2Array([
		centre + dir2 * 26.0,
		centre - dir2 * 14.0 + side2 * 13.0,
		centre - dir2 * 14.0 - side2 * 13.0]), Color("#ffd24d"))

func _action_button(center: Vector2, radius: float, label: String, color: Color) -> void:
	draw_circle(center + Vector2(0, 5), radius, Color(0, 0, 0, 0.4))
	draw_circle(center, radius, Color(color, 0.92))
	draw_arc(center, radius, 0, TAU, 48, Color(1, 1, 1, 0.5), 3.0)
	_text(label, center + Vector2(0, 10), 27, Color("#fff8e8"))

func _draw_overlay() -> void:
	draw_rect(Rect2(0, 0, 1280, 720), Color(0.02, 0.04, 0.08, 0.62))
	_panel(Rect2(340, 62, 600, 596), Color(0.07, 0.12, 0.17, 0.94), 28)
	var heading: String = game._tr("اللص الذكي 3D", "SMART THIEF 3D")
	var sub: String = game._tr("اسرق البيوت… واهرب دون أن تُكشف", "Rob the houses… escape unseen")
	match game.state:
		"paused":
			heading = game._tr("إيقاف مؤقت", "PAUSED")
			sub = game._tr("خذ نفساً ثم أكمل المهمة", "Take a breath, then continue")
		"won":
			heading = game._tr("هربت بالغنيمة! 🎉", "CLEAN GETAWAY! 🎉")
			sub = "★".repeat(game.stars) + "☆".repeat(3 - game.stars) + "   $%d" % game.loot
		"caught":
			heading = game._tr("تم كشفك! 🚨", "YOU WERE SPOTTED! 🚨")
			sub = game._tr("ابتعد عن مخاريط رؤية الحراس والكاميرات", "Stay out of guard and camera vision")
	_text(heading, Vector2(640, 168), 52, Color("#f5d58b"))
	_text(sub, Vector2(640, 224), 27, Color("#d8e6de"))
	if game.state == "menu":
		_text(game._tr("عصا يسار للتحرك • اسحب يميناً للكاميرا • زر سرقة للتفتيش والجمع",
			"Left stick to move • drag right for camera • STEAL to search & grab"),
			Vector2(640, 282), 21, Color("#a9c4b8"))
		_text("⭐ %d / 60" % game.total_stars(), Vector2(640, 330), 26, Color("#ffd98a"))
		_button(Rect2(450, 362, 380, 84), game._tr("▶ ابدأ اللعب", "▶ NEW GAME"), Color("#b17a3d"))
		_button(Rect2(450, 464, 380, 76),
			game._tr("متابعة — المرحلة %02d" % game.best_level, "CONTINUE — LEVEL %02d" % game.best_level),
			Color("#2e7d6b"))
		_text(game._tr("🌐 اللغة: العربية / English — اضغط للتغيير", "🌐 LANGUAGE: English / العربية — TAP"),
			Vector2(640, 600), 22, Color("#d8c9a0"))
	elif game.state == "paused":
		_button(Rect2(450, 330, 380, 84), game._tr("▶ متابعة", "▶ RESUME"), Color("#2e7d6b"))
		_button(Rect2(450, 440, 380, 76), game._tr("القائمة الرئيسية", "MAIN MENU"), Color("#59636a"))
	elif game.state == "won":
		_button(Rect2(450, 360, 380, 84),
			game._tr("المرحلة التالية ▶", "NEXT LEVEL ▶") if game.level < 20 else game._tr("العب من جديد", "PLAY AGAIN"),
			Color("#b17a3d"))
		_button(Rect2(450, 466, 380, 76), game._tr("القائمة الرئيسية", "MAIN MENU"), Color("#59636a"))
	else: # caught
		_button(Rect2(450, 360, 380, 84), game._tr("إعادة المحاولة", "TRY AGAIN"), Color("#a34f45"))
		_button(Rect2(450, 466, 380, 76), game._tr("القائمة الرئيسية", "MAIN MENU"), Color("#59636a"))

func _button(r: Rect2, label: String, color: Color) -> void:
	_panel(Rect2(r.position + Vector2(0, 6), r.size), Color(0, 0, 0, 0.4), 18)
	_panel(r, color, 18)
	_text(label, r.get_center() + Vector2(0, 11), 30, Color("#fff8e8"))

func handle_menu_tap(p: Vector2) -> void:
	match game.state:
		"menu":
			if Rect2(450, 362, 380, 84).has_point(p):
				game._setup_level(1)
			elif Rect2(450, 464, 380, 76).has_point(p):
				game._setup_level(game.best_level)
			elif p.y > 560 and p.y < 640:
				game.language = "en" if game.language == "ar" else "ar"
				game._save_progress()
		"paused":
			if Rect2(450, 330, 380, 84).has_point(p):
				game.state = "playing"
			elif Rect2(450, 440, 380, 76).has_point(p):
				game.state = "menu"
		"won":
			if Rect2(450, 360, 380, 84).has_point(p):
				game._setup_level(game.level + 1 if game.level < 20 else 1)
			elif Rect2(450, 466, 380, 76).has_point(p):
				game.state = "menu"
		"caught":
			if Rect2(450, 360, 380, 84).has_point(p):
				game._setup_level(game.level)
			elif Rect2(450, 466, 380, 76).has_point(p):
				game.state = "menu"
