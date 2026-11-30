extends Control

const Sim = preload("res://scripts/core/simulation.gd")
const Catalog = preload("res://scripts/core/catalog.gd")
const Store = preload("res://scripts/core/save_store.gd")
const ChapterProgress = preload("res://scripts/core/chapter_progress.gd")
const Grid = preload("res://scripts/core/layout.gd")
const Decor = preload("res://scripts/core/decoration_effects.gd")
const Style = preload("res://scripts/ui/style.gd")
const Icon = preload("res://scripts/ui/ui_icon.gd")
const World = preload("res://scripts/ui/world_view.gd")
const DayBadge = preload("res://scripts/ui/day_badge.gd")
const Actor = preload("res://scripts/visuals/actor_view.gd")
const ModalFrame = preload("res://scripts/ui/modal_frame.gd")
const ServiceFeedback = preload("res://scripts/ui/service_feedback.gd")
const Guide = preload("res://scripts/ui/restaurant_guide.gd")
const ReportPanel = preload("res://scripts/ui/report_panel.gd")
const ReservationBoard = preload("res://scripts/ui/reservation_board.gd")
const ReportHistory = preload("res://scripts/ui/report_history.gd")
const GuestProfile = preload("res://scripts/ui/guest_profile.gd")
const InspectorBonuses = preload("res://scripts/ui/inspector_bonuses.gd")
const MajorEventPanel = preload("res://scripts/ui/major_event_panel.gd")
const KeyBindings = preload("res://scripts/ui/key_bindings.gd")
const BuildCatalog = preload("res://scripts/ui/build_catalog.gd")
const Trophies = preload("res://scripts/core/trophies.gd")
const TrophyArt = preload("res://scripts/visuals/trophy_art.gd")
const TrophyBox = preload("res://scripts/ui/trophy_box.gd")
const ManagementCard = preload("res://scripts/ui/management_card.gd")

signal return_to_title

var chapter_id = Catalog.DEFAULT_CHAPTER
var sim:
	set(value):
		if sim == value: return
		if sim != null:
			sim.payment_received.disconnect(_on_guest_payment)
			sim.guest_moment.disconnect(_on_guest_moment)
		sim = value
		if sim != null:
			sim.payment_received.connect(_on_guest_payment)
			sim.guest_moment.connect(_on_guest_moment)
var world
var service_feedback
var ui: Dictionary = {}
var accumulator = 0.0
var refresh_timer = 0.0
var opening_check_revision := -1
var opening_issue := ""
var reservation_conflict := {}
var reservation_board: ReservationBoard
var status_timer = 0.0
var fast_forward = false
var report_shown_day = -1
var modal_layer: CanvasLayer
var modal_kind = ""
var modal_frame
var trophy_box: TrophyBox
var modal_opener: Control
var fading_modal: CanvasLayer
var save_path = ""
var testing = false
var inspected: Dictionary = {}
var guide
var tutorial_path := ""
var keys
var binding_action := ""
var binding_buttons: Dictionary = {}
var major_notice: Dictionary = {}
var major_notice_state := ""
var major_notice_pulse: Tween
var pending_major_event := ""
var major_event_delay := 0.0
const MAJOR_EVENT_DELAY := 3.0
const SPECIAL_NOTICE_SECONDS := 4.5
const MAX_SIM_TICKS_PER_FRAME := 12
const SIM_FRAME_BUDGET_US := 4800
var special_notice_motion: Tween

func _ready() -> void:
	theme = Style.theme()
	if not OS.has_feature("web"):
		DisplayServer.window_set_min_size(Vector2i(1100, 720))
	sim = Sim.new(Catalog.load_all(chapter_id))
	if not sim.catalog.errors.is_empty():
		var box = _new_modal("config_error", "无法载入章节", 640)
		box.add_child(Style.text("\n".join(sim.catalog.errors), 16, Style.INK, true))
		var leave = Style.button("返回章节", true)
		leave.pressed.connect(_return_to_title)
		box.add_child(leave)
		set_process(false)
		sim = null
		return
	testing = "--ui-test" in OS.get_cmdline_user_args()
	keys = KeyBindings.new(Store.default_path("keyboard_bindings", testing))
	save_path = Store.default_path(chapter_id, testing)
	var saved = Store.read_checkpoint(save_path)
	var load_message = ""
	if not saved.is_empty():
		var result = sim.restore_state(saved)
		if not result.ok: load_message = result.error
	_build_interface()
	guide = Guide.new()
	add_child(guide)
	if tutorial_path.is_empty(): tutorial_path = Store.default_path("tutorial_progress", testing)
	guide.setup(self, tutorial_path)
	get_window().focus_exited.connect(_on_focus_lost)
	if load_message.is_empty(): _save()
	_refresh_all()
	if load_message.is_empty():
		guide.start_visit()
		if sim.phase == "REPORT": _show_report()
	if not load_message.is_empty():
		var box = _new_modal("restore_error", "无法恢复旧检查点", 650)
		box.add_child(Style.text(load_message + "\n旧存档不会自动迁移或覆盖。",16,Style.MUTED,true))
		var restart = Style.button("建立新局（旧档留作备份）",true)
		restart.pressed.connect(func(): _restart_run(int(Time.get_ticks_usec() % 1000000000)))
		box.add_child(restart)
		var leave = Style.button("暂不更改，返回主界面")
		leave.pressed.connect(_return_to_title)
		box.add_child(leave)

func _fill(control: Control) -> void:
	control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _rect(control: Control, left: float, top: float, right: float, bottom: float, ax: float = 0, ay: float = 0) -> void:
	control.anchor_left = ax
	control.anchor_right = ax
	control.anchor_top = ay
	control.anchor_bottom = ay
	control.offset_left = left
	control.offset_top = top
	control.offset_right = right
	control.offset_bottom = bottom

func _icon_button(glyph: String, description: String) -> Button:
	var button = Style.button("")
	button.tooltip_text = description
	button.accessibility_name = description
	Icon.center_in(button, glyph, Style.INK, 21.0)
	return button

func _build_interface() -> void:
	world = World.new()
	world.sim = sim
	add_child(world)
	_fill(world)
	world.move_requested.connect(_move_facility)
	world.wall_requested.connect(_place_wall)
	world.drag_started.connect(func():
		ui.info_panel.hide()
		_sync_build_tools()
	)
	world.inspect_requested.connect(_inspect)
	world.follow_changed.connect(_sync_follow_button)
	var hud = CanvasLayer.new()
	hud.layer = 1
	add_child(hud)
	var overlay = Control.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(overlay)
	_fill(overlay)
	overlay.theme = theme
	ui.overlay = overlay
	ui.rent_card = Style.card()
	ui.rent_card.add_theme_stylebox_override("panel", Style.surface(Style.GREEN, 8))
	overlay.add_child(ui.rent_card)
	_rect(ui.rent_card, 14, 14, 184, 61)
	var rent_row = HBoxContainer.new()
	ui.rent_card.add_child(rent_row)
	ui.rent_label = Style.readout(rent_row, "rent", "", "下次房租")
	ui.rent_days = Style.readout(rent_row, "clock", "", "离下次缴租的天数", Style.MUTED, 14)
	ui.peak_card = Style.card()
	ui.peak_card.add_theme_stylebox_override("panel", Style.surface(Style.GOLD, 8))
	overlay.add_child(ui.peak_card)
	_rect(ui.peak_card, 14, 70, 203, 112)
	ui.peak_label = Style.readout(ui.peak_card, "crowd", "", "客流高峰", Style.GOLD, 14)
	ui.peak_card.hide()
	ui.diagnostic_card = Style.card()
	ui.diagnostic_card.add_theme_stylebox_override("panel", Style.surface(Style.GOLD, 8))
	overlay.add_child(ui.diagnostic_card)
	_rect(ui.diagnostic_card, 14, 123, 240, 207)
	var diagnostic_body = VBoxContainer.new()
	ui.diagnostic_card.add_child(diagnostic_body)
	ui.diagnostic_label = Style.text("", 15, Style.GOLD)
	diagnostic_body.add_child(ui.diagnostic_label)
	ui.diagnostic_button = Style.button("")
	ui.diagnostic_button.pressed.connect(_dismiss_diagnostic)
	diagnostic_body.add_child(ui.diagnostic_button)
	ui.diagnostic_card.hide()
	var top_center = CenterContainer.new()
	top_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(top_center)
	_rect(top_center, -272, 8, 272, 72, .5, 0)
	var top_row = HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_center.add_child(top_row)
	ui.badge = DayBadge.new()
	top_row.add_child(ui.badge)
	var time_card = Style.card()
	time_card.custom_minimum_size.y = 45
	time_card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	time_card.add_theme_stylebox_override("panel", Style.surface(Style.MUTED, 7))
	top_row.add_child(time_card)
	var time_row = HBoxContainer.new()
	time_card.add_child(time_row)
	ui.clock = Style.readout(time_row, "clock", "09:00", "")
	ui.cleanup = Icon.make("door", Style.GOLD, 18.0)
	time_row.add_child(ui.cleanup)
	ui.cleanup.hide()
	var resources = Style.card()
	resources.custom_minimum_size.y = 45
	resources.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	resources.add_theme_stylebox_override("panel", Style.surface(Style.MUTED, 8))
	top_row.add_child(resources)
	var resources_row = HBoxContainer.new()
	resources_row.add_theme_constant_override("separation", 13)
	resources.add_child(resources_row)
	ui.income_label = Style.readout(resources_row, "income", "0$", "今日收入")
	ui.gold_label = Style.readout(resources_row, "coins", "0$", "持有金币")
	ui.rep_label = Style.readout(resources_row, "reputation", "0", "声望", Style.GREEN)
	ui.star_label = Style.readout(resources_row, "star", "0", "闪星 · 开放地块与购买装饰")
	ui.gear = _icon_button("settings", "设置")
	overlay.add_child(ui.gear)
	_rect(ui.gear, -61, 14, -14, 61, 1, 0)
	ui.gear.pressed.connect(_show_settings)
	ui.history = _icon_button("history", "历史日报")
	ui.history.name = "OpenReportHistory"
	overlay.add_child(ui.history)
	_rect(ui.history, -232, 14, -179, 61, 1, 0)
	ui.history.pressed.connect(_show_report_history)
	ui.district = _icon_button("district", "街区全景 · F 返回餐厅")
	ui.district.name = "DistrictOverview"
	overlay.add_child(ui.district)
	_rect(ui.district, -290, 14, -237, 61, 1, 0)
	ui.district.pressed.connect(world.focus_district)
	ui.major_event = Style.button("")
	ui.major_event.name = "MajorEventNotice"
	ui.major_event.add_theme_stylebox_override("normal", Style.box(Color("953f36"), Style.GOLD, 9, 6))
	ui.major_event.add_theme_stylebox_override("hover", Style.box(Color("b15846"), Color("ffd597"), 9, 6))
	ui.major_event.add_theme_stylebox_override("pressed", Style.box(Color("7c382f"), Style.GOLD, 9, 6))
	overlay.add_child(ui.major_event)
	_rect(ui.major_event, -201, 77, -17, 133, 1, 0)
	ui.major_event.pivot_offset = Vector2(92, 28)
	ui.major_event.pressed.connect(_show_major_event)
	ui.major_event.hide()
	_build_special_notice(overlay)
	ui.fast = Style.button("8×")
	overlay.add_child(ui.fast)
	_rect(ui.fast, -174, 14, -120, 61, 1, 0)
	ui.fast.pressed.connect(_toggle_fast)
	ui.pause = Style.button("")
	ui.pause_icon = Icon.center_in(ui.pause, "pause", Style.INK, 20.0)
	overlay.add_child(ui.pause)
	_rect(ui.pause, -112, 14, -65, 61, 1, 0)
	ui.pause.pressed.connect(_toggle_pause)
	ui.open = Style.button("开店",true)
	ui.open.add_theme_font_size_override("font_size",21)
	overlay.add_child(ui.open)
	_rect(ui.open, -104, -67, 104, -19, .5, 1)
	ui.open.pressed.connect(_open_day)
	ui.menu = _icon_button("recipe", "菜谱")
	overlay.add_child(ui.menu)
	_rect(ui.menu, -65, -67, -18, -19, 1, 1)
	ui.menu.pressed.connect(_show_menu_page)
	ui.reservations = Style.button("预约")
	ui.reservations.name = "OpenReservations"
	overlay.add_child(ui.reservations)
	_rect(ui.reservations, -272, -67, -195, -19, 1, 1)
	ui.reservations.pressed.connect(_show_reservations)
	ui.reservations.hide()
	ui.build = _icon_button("build", "建造")
	ui.build.name = "OpenBuildInventory"
	overlay.add_child(ui.build)
	_rect(ui.build, -124, -67, -77, -19, 1, 1)
	ui.build.pressed.connect(_show_build_page)
	ui.trophy_bag = _icon_button("bag", "奖杯背包")
	ui.trophy_bag.name = "OpenTrophyBag"
	overlay.add_child(ui.trophy_bag)
	ui.trophy_bag.pressed.connect(_show_trophy_bag)
	ui.trophy_bag.hide()
	ui.build_catalog = BuildCatalog.new()
	ui.build_catalog.name = "BuildCatalog"
	overlay.add_child(ui.build_catalog)
	ui.build_catalog.anchor_right = 1
	ui.build_catalog.anchor_top = 1
	ui.build_catalog.anchor_bottom = 1
	ui.build_catalog.offset_left = 14
	ui.build_catalog.offset_right = -14
	ui.build_catalog.offset_top = -BuildCatalog.HEIGHT - 12
	ui.build_catalog.offset_bottom = -12
	ui.build_catalog.item_picked.connect(_pick_catalog_item)
	ui.build_catalog.closed.connect(_close_build_page)
	ui.build_catalog.hide()
	ui.toast_card = Style.card()
	ui.toast_card.add_theme_stylebox_override("panel", Style.surface(Style.GREEN, 10))
	overlay.add_child(ui.toast_card)
	_rect(ui.toast_card, 14, -77, 399, -19, 0, 1)
	ui.toast_label = Style.text("",14,Style.INK,true)
	var toast_row = HBoxContainer.new()
	ui.toast_card.add_child(toast_row)
	ui.toast_glyph = Icon.make("check", Style.GREEN, 18)
	toast_row.add_child(ui.toast_glyph)
	ui.toast_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toast_row.add_child(ui.toast_label)
	ui.toast_card.visible = false
	ui.info_panel = Style.card()
	ui.info_panel.add_theme_stylebox_override("panel",Style.surface(Style.GREEN, 15))
	overlay.add_child(ui.info_panel)
	_rect(ui.info_panel,-360,145,-18,369,1,0)
	var panel_body = VBoxContainer.new()
	ui.info_panel.add_child(panel_body)
	var info_header = HBoxContainer.new()
	panel_body.add_child(info_header)
	ui.info_title = Style.text("",20,Style.GOLD)
	ui.info_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ui.info_glyph = Icon.make("table", Style.GREEN, 22)
	info_header.add_child(ui.info_glyph)
	info_header.add_child(ui.info_title)
	ui.info_follow = _icon_button("follow", "镜头跟随")
	ui.info_follow.name = "FollowNpc"
	ui.info_follow.custom_minimum_size.x = 40
	info_header.add_child(ui.info_follow)
	ui.info_follow.pressed.connect(_follow_inspected)
	ui.info_follow.hide()
	var close = _icon_button("close", "关闭")
	close.custom_minimum_size.x = 40
	close.pressed.connect(_clear_inspector)
	info_header.add_child(close)
	ui.info_body = Style.text("",15,Style.INK,true)
	ui.info_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var details = ScrollContainer.new()
	ui.info_scroll = details
	details.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel_body.add_child(details)
	ui.info_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ui.info_body.add_theme_constant_override("line_spacing", 4)
	var profile_body = VBoxContainer.new()
	profile_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	details.add_child(profile_body)
	profile_body.add_child(ui.info_body)
	ui.guest_profile = GuestProfile.new()
	profile_body.add_child(ui.guest_profile)
	ui.guest_profile.hide()
	ui.info_bonuses = InspectorBonuses.new()
	profile_body.add_child(ui.info_bonuses)
	ui.action_bar = HBoxContainer.new()
	ui.action_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.action_bar.alignment = BoxContainer.ALIGNMENT_END
	ui.action_bar.add_theme_constant_override("separation", 6)
	overlay.add_child(ui.action_bar)
	_rect(ui.action_bar, -272, -119, -18, -73, 1, 1)
	for tool in [
		["move", "move", "移动", _begin_move],
		["rotate", "rotate", "旋转", _rotate_selection],
		["split", "split", "拆分餐桌", _split_selection],
		["store", "store", "收起", _store_selection],
		["cancel_placement", "close", "取消布置 [Esc]", _cancel_placement],
	]:
		var button = _icon_button(tool[1], tool[2])
		button.custom_minimum_size = Vector2(44, 44)
		button.pressed.connect(tool[3])
		ui.action_bar.add_child(button)
		ui[tool[0]] = button
		button.hide()
	ui.info_panel.visible = false
	service_feedback = ServiceFeedback.new()
	service_feedback.wallet = ui.gold_label
	service_feedback.z_index = 2
	overlay.add_child(service_feedback)
	_fill(service_feedback)
	for label in [ui.income_label, ui.gold_label, ui.rep_label, ui.star_label]:
		service_feedback.attach_counter(label)

func _process(delta: float) -> void:
	if sim == null: return
	if status_timer > 0: status_timer -= delta
	_advance_major_event_popup(delta)
	var tick_seconds = float(sim.tick_ms) / 1000.0
	var clock_held = sim.paused or guide.blocks_clock or modal_kind == "report_history"
	if sim.phase == "DAY" and not clock_held:
		var speed = float(sim.chapter.fast_forward_multiplier) if fast_forward else 1.0
		accumulator = minf(accumulator + delta * speed, tick_seconds * MAX_SIM_TICKS_PER_FRAME)
		var started = Time.get_ticks_usec()
		var count = 0
		while accumulator >= tick_seconds and sim.phase == "DAY" and count < MAX_SIM_TICKS_PER_FRAME:
			accumulator -= tick_seconds
			sim.step()
			guide.after_step()
			count += 1
			if guide.blocks_clock or Time.get_ticks_usec() - started >= SIM_FRAME_BUDGET_US: break
	world.set_render_clock(sim.tick, clampf(accumulator / tick_seconds, 0.0, 1.0), clock_held or guide.blocks_clock)
	if sim.phase == "REPORT" and report_shown_day != sim.day:
		_save()
		_refresh_all()
		_show_report(true)
	refresh_timer += delta
	if refresh_timer >= 0.15:
		refresh_timer = 0
		_update_hud()

func _refresh_all() -> void:
	if sim == null: return
	var night = sim.phase == "NIGHT"
	if not night and ui.build_catalog.visible: _close_build_page()
	_sync_build_dock()
	ui.fast.visible = sim.phase == "DAY"
	if sim.phase != "DAY": _hide_special_notice()
	ui.pause.visible = sim.phase == "DAY"
	if not night:
		ui.info_panel.hide()
	_update_hud()

func _update_hud() -> void:
	if sim == null: return
	if sim.phase == "NIGHT" and opening_check_revision != sim.revision:
		var errors = sim.opening_errors()
		opening_issue = "" if errors.is_empty() else str(errors[0])
		var conflicts = sim.reservations.conflicts(sim)
		reservation_conflict = {} if conflicts.is_empty() else conflicts[0]
		opening_check_revision = sim.revision
	var has_conflict = sim.phase == "NIGHT" and not reservation_conflict.is_empty()
	ui.reservations.text = "预约  !" if has_conflict else "预约"
	ui.reservations.tooltip_text = reservation_conflict.message if has_conflict else "查看早晚席与包间"
	if is_instance_valid(reservation_board): reservation_board.refresh_live()
	ui.open.disabled = sim.phase != "NIGHT" or not opening_issue.is_empty()
	ui.history.disabled = sim.reports.is_empty()
	ui.history.tooltip_text = "历史日报" if not ui.history.disabled else "完成首日营业后可查看历史日报"
	if sim.phase == "NIGHT":
		var expected_groups = ["开店 [%s]" % keys.text("open")]
		var seats = Grid.facilities(sim.layout, "table")
		for group in sim.chapter.guest_groups:
			var size = int(group.size)
			if not seats.any(func(f): return Grid.table_size(f) == size):
				expected_groups.append("第 %d 天起可能到店 %d 人组，需要%s" % [int(group.from_day), size, Grid.table_label(size)])
		ui.open.tooltip_text = opening_issue if not opening_issue.is_empty() else "\n".join(expected_groups)
	var weather = sim.weather_for().preset
	ui.badge.set_state(sim.day,sim.phase,clampf(float(sim.tick)/maxi(1,sim.day_ticks),0,1))
	ui.badge.set_weather(float(weather.rain) > 0.0, weather.has("thunder"))
	service_feedback.show_resource(ui.income_label, int(sim.stats.get("income", 0)), "$")
	service_feedback.show_resource(ui.gold_label, int(sim.gold), "$")
	service_feedback.show_resource(ui.rep_label, int(sim.reputation))
	service_feedback.show_resource(ui.star_label, int(sim.stars))
	var rent = sim.next_rent()
	ui.rent_label.text = "$%d" % int(rent.amount) if not rent.is_empty() else "已付清"
	ui.rent_days.get_parent().visible = not rent.is_empty()
	ui.rent_days.text = "%d天" % maxi(0, int(rent.get("day", sim.day)) - sim.day)
	var event_names = []
	for event in sim.events_for(): event_names.append(str(event.name))
	_sync_major_notice()
	ui.rent_card.tooltip_text = ("房租 · 第 %d 天缴 %d 金币" % [int(rent.day), int(rent.amount)] if not rent.is_empty() else "本章房租已全部缴清") + ("\n" + "、".join(event_names) if not event_names.is_empty() else "")
	ui.rent_label.tooltip_text = ui.rent_card.tooltip_text
	ui.rent_label.get_parent().tooltip_text = ui.rent_card.tooltip_text
	var peak = _peak_forecast(sim.day, true)
	ui.peak_card.visible = not peak.is_empty() and sim.phase in ["NIGHT", "DAY"]
	ui.peak_label.text = peak
	ui.peak_label.tooltip_text = _peak_forecast(sim.day)
	ui.peak_label.get_parent().tooltip_text = ui.peak_label.tooltip_text
	ui.clock.text = sim.clock_text() if sim.phase == "DAY" else ("09:00" if sim.phase == "NIGHT" else "00:00")
	ui.cleanup.visible = sim.phase == "DAY" and sim.tick >= sim.day_ticks
	ui.clock.tooltip_text = "午夜解散队伍，已入座客人继续用餐" if ui.cleanup.visible else "09:00–21:00 接客，00:00 解散队伍"
	ui.clock.get_parent().tooltip_text = ui.clock.tooltip_text
	ui.pause_icon.set_glyph("play" if sim.paused else "pause", Style.INK)
	ui.fast.text = "%d×" % int(sim.chapter.fast_forward_multiplier) if fast_forward else "1×"
	ui.fast.tooltip_text = ("当前8倍速 · 点击恢复正常" if fast_forward else "当前正常速度 · 点击快进") + " [%s]" % keys.text("fast")
	if bool(ui.fast.get_meta("active_visual", false)) != fast_forward:
		ui.fast.set_meta("active_visual", fast_forward)
		if fast_forward:
			ui.fast.add_theme_stylebox_override("normal", Style.box(Style.GOLD, Color("f6d28c"), 9, 7))
			ui.fast.add_theme_color_override("font_color", Color("233729"))
		else:
			ui.fast.remove_theme_stylebox_override("normal")
			ui.fast.remove_theme_color_override("font_color")
	ui.pause.tooltip_text = ("继续营业" if sim.paused else "暂停观察") + " [%s]" % keys.text("pause")
	ui.menu.tooltip_text = "菜谱 [%s]" % keys.text("menu")
	ui.build.tooltip_text = "建造 [%s]" % keys.text("build")
	ui.trophy_bag.tooltip_text = "奖杯背包 [%s]" % keys.text("trophy_bag")
	ui.rotate.tooltip_text = "顺时针旋转 [%s]" % keys.text("rotate")
	ui.split.tooltip_text = "拆分餐桌 [%s]" % keys.text("split")
	ui.store.tooltip_text = "收起 [%s]" % keys.text("store")
	_sync_build_tools()
	if sim.phase == "DAY" and sim.tick >= sim.day_ticks:
		ui.badge.tooltip_text = "21:00 停止新客到店 · 00:00 解散排队 · 等店内客人离开后结算"
	else:
		ui.badge.tooltip_text = "夜晚规划" if sim.phase == "NIGHT" else "营业接客中"
	ui.badge.tooltip_text += " · " + str(weather.name)
	ui.toast_card.modulate.a = clampf(status_timer / 0.4, 0, 1) if status_timer > 0 else 1.0
	if sim.phase == "NIGHT" and not opening_issue.is_empty() and status_timer <= 0:
		ui.toast_card.show()
		_set_toast_text("开店前需要处理：" + opening_issue, true)
	elif status_timer <= 0:
		ui.toast_card.hide()
	if not inspected.is_empty() and ui.info_panel.visible:
		_update_inspector()

func _build_special_notice(overlay: Control) -> void:
	var notice = Style.card()
	notice.name = "SpecialGuestNotice"
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var skin = Style.surface(Color("e2a78e"), 10)
	skin.bg_color = Color("3b363b")
	skin.border_color = Color("a77b67")
	notice.add_theme_stylebox_override("panel", skin)
	overlay.add_child(notice)
	_rect(notice, -326, 75, -17, 139, 1, 0)
	var row = HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notice.add_child(row)
	row.add_child(Icon.make("crowd", Color("f2bd91"), 29))
	var copy = VBoxContainer.new()
	copy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	copy.add_theme_constant_override("separation", 2)
	row.add_child(copy)
	copy.add_child(Style.text("特别来客", 12, Color("ebbe9d")))
	ui.special_caption = Style.text("", 17, Style.INK)
	copy.add_child(ui.special_caption)
	ui.special_notice = notice
	notice.hide()

func _on_guest_moment(id: int, moment: StringName) -> void:
	if moment != &"arrival" or not ui.has("special_notice"): return
	var customer = sim.active_customers.get(id, {})
	if customer.is_empty(): return
	var profile = sim.guest_defs[customer.type]
	if profile.rarity != "special": return
	var size = int(customer.party_size)
	if customer.has("booking") and size > 1:
		ui.special_caption.text = "%s与同行者到店" % profile.name
	else:
		ui.special_caption.text = "%s 到店" % profile.name if size == 1 else "%d 位%s同行到店" % [size, profile.name]
	world.follow_actor("g_%d" % id, SPECIAL_NOTICE_SECONDS)
	_hide_special_notice()
	var notice = ui.special_notice
	notice.show()
	notice.modulate.a = 0.0
	notice.offset_right = 9
	notice.offset_left = -300
	special_notice_motion = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	special_notice_motion.tween_property(notice, "modulate:a", 1.0, .24)
	special_notice_motion.tween_property(notice, "offset_right", -17.0, .24)
	special_notice_motion.tween_property(notice, "offset_left", -326.0, .24)
	special_notice_motion.chain().tween_interval(SPECIAL_NOTICE_SECONDS - .48)
	special_notice_motion.chain().tween_property(notice, "modulate:a", 0.0, .24)
	special_notice_motion.chain().tween_callback(notice.hide)

func _hide_special_notice() -> void:
	if is_instance_valid(special_notice_motion) and special_notice_motion.is_valid(): special_notice_motion.kill()
	if ui.has("special_notice"): ui.special_notice.hide()

func _on_guest_payment(cell: Vector2, amount: int) -> void:
	if service_feedback == null: return
	var point = world.get_global_transform_with_canvas() * world.screen_point(cell + Vector2(0, -.2))
	service_feedback.add_payment(point, amount)

func _save() -> String:
	if sim.phase not in ["NIGHT","REPORT"]: return ""
	var checkpoint = sim.export_state()
	var error = Store.write_checkpoint(checkpoint, save_path)
	if error.is_empty() and sim.phase == "REPORT" and sim.last_report.get("result", "") == "WIN":
		error = ChapterProgress.record_win(checkpoint, testing)
	if not error.is_empty(): _notice(error,true)
	return error

func _notice(message: String, error: bool = false) -> void:
	if not ui.has("toast_label"): return
	status_timer = 6.0
	ui.toast_card.show()
	_set_toast_text(message, error)

func _set_toast_text(message: String, error: bool) -> void:
	if error and modal_frame != null: modal_frame.show_error(message)
	ui.toast_glyph.set_glyph("alert" if error else "check", Style.RED if error else Style.GREEN)
	ui.toast_label.text = message
	ui.toast_label.add_theme_color_override("font_color",Style.RED if error else Style.INK)
	var width = Style.font().get_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	ui.toast_card.offset_right = ui.toast_card.offset_left + clampf(width + 54.0, 100.0, 385.0)

func _command(result: Dictionary, message: String = "已更新") -> bool:
	if not result.ok:
		_notice(result.get("error","操作失败"),true)
		return false
	var previous_conflict = reservation_conflict
	_save()
	_refresh_all()
	if sim.phase == "NIGHT" and not reservation_conflict.is_empty() and reservation_conflict != previous_conflict:
		_notice(str(reservation_conflict.message), true)
	else:
		_notice(message)
	return true

func _open_day() -> void:
	if sim.phase != "NIGHT" or modal_layer != null or ui.build_catalog.visible: return
	_save()
	if _command(sim.start_day(), "已开店"):
		guide.opened()
		_clear_diagnostic()
		accumulator = 0
		fast_forward = false
		world.cancel_placement()
		ui.info_panel.hide()
		_refresh_all()

func _on_focus_lost() -> void:
	if is_instance_valid(world):
		world.stop_follow()
		world.cancel_drag()
	if sim != null and sim.phase == "DAY":
		sim.paused = true
		accumulator = minf(accumulator, float(sim.tick_ms) / 1000.0)
		_update_hud()
		_notice("窗口失去焦点，营业已暂停。")

func _toggle_pause() -> void:
	if sim.phase != "DAY": return
	sim.paused = not sim.paused
	_update_hud()

func _toggle_fast() -> void:
	if sim.phase != "DAY": return
	fast_forward = not fast_forward
	_update_hud()

func _inspect(kind: String, id: String) -> void:
	if kind == "facility":
		world.selected_id = id
		_sync_build_tools()
		match id:
			"cashier":
				_show_cashier_front()
				return
			"slot":
				_show_purchase_page()
				return
			"trophy_shop":
				_show_trophy_shop()
				return
			"decor_shop":
				_show_decoration_shop()
				return
	if kind == "plot":
		_show_plot_confirmation(id)
		return
	if kind == "customer" and not sim.customers.has(int(id)): return
	if kind == "staff" and (sim.phase != "DAY" or sim.staff_member(int(id)).is_empty()): return
	if kind == "preview" and sim.phase != "NIGHT": return
	if kind == "preview": world.selected_id = id
	elif kind in ["customer", "staff"]: world.selected_id = ""
	var changed = kind != inspected.get("kind") or id != inspected.get("id") or not ui.info_panel.visible
	inspected = {"kind":kind,"id":id}
	_update_inspector(changed)
	ui.info_panel.show()
	_sync_build_tools()

func _clear_inspector() -> void:
	ui.info_panel.hide()
	inspected = {}
	if not world.editing and not world.drag_active: world.selected_id = ""
	_sync_build_tools()

func _inspected_actor() -> String:
	var id = str(inspected.get("id", ""))
	match str(inspected.get("kind", "")):
		"preview": return id
		"customer": return "g_" + id
		"staff": return "s_" + id if sim.phase == "DAY" and not sim.staff_member(int(id)).is_empty() else ""
	return ""

func _follow_inspected() -> void:
	world.follow_actor(_inspected_actor())

func _sync_follow_button(_actor_id := "") -> void:
	if not ui.has("info_follow"): return
	var following = not world.follow_actor_id.is_empty() and _inspected_actor() == world.follow_actor_id
	ui.info_follow.tooltip_text = "跟随中 · 点击场景或按键退出" if following else "镜头跟随"
	ui.info_follow.get_child(0).set_glyph("follow", Style.GOLD if following else Style.INK)

func _update_inspector(reveal := false) -> void:
	var id = str(inspected.get("id",""))
	var kind = str(inspected.get("kind", ""))
	var f = Grid.find(sim.layout, id) if kind == "facility" else {}
	var glyph = "crowd"
	if kind == "facility":
		var type = f.get("type", "")
		glyph = type if type in BuildCatalog.CATEGORIES else "recipe"
	ui.info_glyph.set_glyph(glyph, Style.GREEN)
	var is_guest = kind == "customer"
	ui.guest_profile.visible = is_guest
	ui.info_body.visible = not is_guest
	if reveal: ui.info_scroll.scroll_vertical = 0
	ui.info_follow.visible = not _inspected_actor().is_empty() and (not is_guest or sim.active_customers.has(int(id)))
	_sync_follow_button()
	var bonus_target = str(f.get("type", "")) if kind == "facility" else kind
	var guest_definition: Dictionary = {}
	match kind:
		"preview":
			bonus_target = id.get_slice("_", 1)
			var role = "厨师" if bonus_target == "chef" else "服务员"
			ui.info_title.text = "%s %d · 预备中" % [role, int(id.get_slice("_", 2)) + 1]
			var count = int(sim.attributes.chefs if role == "厨师" else sim.attributes.waiters)
			ui.info_body.text = "已雇佣 %d 位 · 可拖动调整开店站位" % count
		"facility":
			if f.is_empty(): ui.info_panel.hide(); return
			ui.info_title.text = f.name
			var detail = ""
			match str(f.type):
				"table":
					var size = Grid.table_size(f)
					detail = "%s · %d 座" % [Grid.table_label(size), size]
					if sim.phase == "NIGHT" and size < 4:
						detail += "\n长按拖到同规格餐桌可合成%s。" % Grid.table_label(size * 2)
					if size > 1: detail += "\n为 %d 人组整桌留座。" % size
				"stove": detail = "厨师在此烹饪，做好后把菜搬到出餐口。"
				"order": detail = "服务员交单，厨师接单。四面可操作。"
				"pass": detail = "厨师放餐，服务员取餐。四面可操作。"
				"wall": detail = "隔开走道与用餐区域。可移动或收起。"
				"decoration":
					var definition = sim.decoration_defs[f.decoration_id]
					detail = Decor.description(definition)
					if definition.effect != "waiter_speed":
						var cells = Decor.coverage(f, definition, sim.layout)
						var affected = sim.layout.facilities.filter(func(target): return Grid.placed(target) and Decor.affects(target, definition, cells))
						detail += "\n当前覆盖 %d 处" % affected.size()
				"trophy":
					var relic = sim.relic_defs[str(f.relic_id)]
					detail = "%s品质 · %s\n已展示 %d / %d" % [Trophies.grade_name(int(relic.rarity)), Trophies.description(relic), Grid.facilities(sim.layout,"trophy").size(), int(sim.attributes.relic_slots)]
					if sim.displayed_trophy_effects().get(relic.effect_type, {}).get("id") != relic.id:
						detail += "\n同类高品质奖杯正在生效"
			ui.info_body.text = detail
		"staff":
			var person = sim.staff_member(int(id))
			if person.is_empty():
				_clear_inspector()
				return
			bonus_target = str(person.role)
			var chef = bonus_target == "chef"
			ui.info_glyph.set_glyph("stove" if chef else "crowd", Style.GREEN)
			ui.info_title.text = "%s #%d" % ["厨师" if chef else "服务员", person.id]
			var actions = {"ORDER":"给客人点单","SUBMIT":"送订单到厨房","COOK":"正在烹饪","COLLECT":"领取灶台食物","TRANSFER":"搬运到出餐口","PICKUP":"取餐","DELIVER":"给客人上菜","RETURN":"返还食物"}
			ui.info_body.text = "当前：%s\n手持食物：%d 份" % [person.reason if person.task.is_empty() else actions.get(person.task.kind,"正在工作"), person.carry_food.size()]
			if not chef and not person.carry_orders.is_empty():
				ui.info_body.text += " · 手持订单 %d 单" % person.carry_orders.size()
		"customer":
			var customer_id = int(id)
			var customer = sim.customers.get(customer_id, {})
			if customer.is_empty():
				_clear_inspector()
				return
			var profile = sim.guest_defs[customer.type]
			guest_definition = profile
			ui.info_title.text = str(profile.name)
			var traits = _guest_effect(profile) if profile.rarity != "normal" else ""
			if profile.get("unlimited_food_wait", false):
				traits = "会一直等到上菜 · 每轮扣 %d 声望" % int(profile.food_penalty_per_cycle)
			elif customer.type == "food_inspector":
				traits = "用餐时间为平时的 %d 倍 · 会评价餐品品质" % int(profile.eat_time_multiplier)
			ui.guest_profile.present(sim, customer, traits, reveal)
	var rows = ui.info_bonuses.present(sim, bonus_target, guest_definition)
	var extra = minf(32.0 + rows * 23.0, 200.0) if rows > 0 else 0.0
	var base_bottom = 483.0 if is_guest else 369.0
	ui.info_panel.offset_bottom = minf(base_bottom + extra, maxf(369.0, size.y - world.bottom_inset - 78.0))

func _guest_effect(guest: Dictionary) -> String:
	var parts = []
	if guest.get("payment_override", "") == "ZERO":
		parts.append("结账金币为0")
	elif not is_equal_approx(float(guest.type_payment_multiplier),1.0):
		parts.append("金币倍率 ×%.1f" % float(guest.type_payment_multiplier))
	if not is_equal_approx(float(guest.get("choose_time_multiplier",1)),1.0):
		parts.append("选菜时间 ×%.1f" % float(guest.choose_time_multiplier))
	if not is_equal_approx(float(guest.get("eat_time_multiplier",1)),1.0):
		parts.append("用餐时间 ×%.1f" % float(guest.eat_time_multiplier))
	if not is_equal_approx(float(guest.get("food_cycle_multiplier",1)),1.0):
		parts.append("等餐扣分周期 ×%.1f" % float(guest.food_cycle_multiplier))
	if guest.get("unlimited_food_wait", false):
		parts.append("等餐耐心无限")
	elif not is_equal_approx(float(guest.get("food_max_multiplier",1)),1.0):
		parts.append("等餐耐心 ×%.1f" % float(guest.food_max_multiplier))
	parts.append("基础声望 %d" % int(guest.base_reputation))
	return " · ".join(parts)

func _begin_move() -> void:
	var id = world.selected_id
	if sim.phase != "NIGHT" or (not id.begins_with("preview_") and _selected_fixture().is_empty()): return
	world.cancel_placement()
	world.editing = true
	world.selected_id = id
	ui.info_panel.hide()
	_sync_build_tools()
	var rotation_hint = " · %s 旋转" % keys.text("rotate") if Grid.can_rotate(Grid.find(sim.layout, world.selected_id)) else ""
	_notice("点击空格放置" + rotation_hint + " · Esc 取消")

func _move_facility(id: String, cell: Vector2i) -> void:
	if id.begins_with("preview_"):
		var role = id.get_slice("_", 1)
		var index = int(id.get_slice("_", 2))
		if _command(sim.move_staff(role, index, cell), "员工开店站位已调整。"):
			world.cancel_placement()
			_inspect("preview", id)
		return
	var result = sim.move_facility(id, cell, world.decor_preview_turns)
	var merged_size = int(result.get("merged_size", 0))
	var message = "已合成%s。" % Grid.table_label(merged_size) if merged_size > 0 else "设施位置已调整。"
	if _command(result, message):
		world.cancel_placement()
		if id in ["cashier", "slot", "trophy_shop", "decor_shop"]:
			_sync_build_tools()
			return
		_inspect("facility", str(result.get("facility_id", id)))
		if merged_size > 0: guide.table_merged(merged_size)

func _selected_fixture() -> Dictionary:
	if sim.phase != "NIGHT" or world.placing_wall or world.drag_active: return {}
	return Grid.find(sim.layout, world.selected_id)

func _rotate_selection() -> void:
	if sim.phase == "NIGHT" and world.placing_wall:
		world.rotate_wall_brush()
		_notice("墙体方向已调整 · 松开左键铺设")
		return
	var fixture = _selected_fixture()
	if fixture.get("type") == "decoration" and world.editing:
		var current = Grid.rotation(fixture) if world.decor_preview_turns < 0 else world.decor_preview_turns
		world.decor_preview_turns = (current + 1) % 4
		_notice("装饰朝向已调整")
	elif Grid.can_rotate(fixture):
		_command(sim.rotate_facility(fixture.id), "设施朝向已调整。")

func _split_selection() -> void:
	var fixture = _selected_fixture()
	if not Grid.can_split(fixture): return
	var result = sim.split_facility(fixture.id)
	var message = "已拆为两张%s。" % Grid.table_label(result.size) if result.ok else ""
	if _command(result, message) and not world.editing: _inspect("facility", fixture.id)

func _store_selection() -> void:
	var fixture = _selected_fixture()
	if not Grid.can_store(fixture): return
	var message = "隔墙已收起。" if fixture.type == "wall" else "设施已收起，可从建造目录重新放置。"
	if _command(sim.store_facility(fixture.id), message):
		world.cancel_placement()
		_clear_inspector()

func _select_pending(id: String) -> void:
	var facility = Grid.find(sim.layout, id)
	if sim.phase != "NIGHT" or facility.is_empty(): return
	world.cancel_placement()
	world.editing = true
	world.selected_id = id
	ui.info_panel.hide()
	_sync_build_tools()
	var hint = " · %s 旋转" % keys.text("rotate") if Grid.can_rotate(facility) else ""
	if facility.type == "trophy":
		_notice("在展廊内亮起的格子放置 " + str(facility.name))
	else:
		_notice("放置 %s · 点击空格%s" % [facility.name, hint])

func _start_wall_placement() -> void:
	if sim.phase != "NIGHT": return
	_close_modal()
	world.cancel_placement()
	_clear_inspector()
	world.placing_wall = true
	_sync_build_tools()
	_notice("按住左键拖铺 · %s 转向 · Esc 退出" % keys.text("rotate"))

func _place_wall(cells: Array, turns: int) -> void:
	_command(sim.place_wall_row(cells, turns), "已铺设 %d 格隔墙 · Esc 退出" % cells.size())

func _show_plot_confirmation(id: String) -> void:
	if sim.phase != "NIGHT": return
	var plot = sim.next_land_plot()
	if plot.is_empty() or str(plot.id) != id: return
	ui.info_panel.hide()
	var box = _new_modal("plot_unlock", str(plot.name), 430)
	var status = sim.land_plot_status(id)
	var waiting_for_date = sim.day < int(plot.unlock_day)
	var conditions = HBoxContainer.new()
	conditions.add_theme_constant_override("separation", 20)
	box.add_child(conditions)
	Style.readout(conditions, "clock", "第 %d 天开放" % int(plot.unlock_day), "开放日", Style.MUTED)
	if int(plot.star_cost) > 0:
		Style.readout(conditions, "star", str(int(plot.star_cost)), "费用 %d 闪星 · 持有 %d" % [int(plot.star_cost), sim.stars])
	else:
		Style.readout(conditions, "check", "自动开放", "按章节日程开放")
	var gifts = HBoxContainer.new()
	gifts.add_theme_constant_override("separation", 16)
	box.add_child(gifts)
	if int(plot.grant_chefs) > 0:
		Style.readout(gifts, "chef", "+%d" % int(plot.grant_chefs), "赠送厨师", Style.GREEN)
	var counts := {}
	for fixture in plot.fixtures:
		if fixture.type == "trophy":
			Style.readout(gifts, "trophy", str(fixture.name), "赠送奖杯", Style.GREEN)
		elif fixture.type in ["slot", "trophy_shop", "decor_shop"]:
			Style.readout(gifts, "coins", str(fixture.name), "解锁商店", Style.GREEN)
		else:
			counts[fixture.type] = int(counts.get(fixture.type, 0)) + 1
	for type in counts:
		Style.readout(gifts, str(type), "+%d" % int(counts[type]), "赠送灶台" if type == "stove" else "赠送餐桌", Style.GREEN)
	if not status.ok and not waiting_for_date:
		box.add_child(Style.text(str(status.error), 15, Style.MUTED, true))
	guide.plot_note(box, id)
	var confirm = Style.button("确认解锁", true)
	confirm.name = "ConfirmLandUnlock"
	confirm.disabled = not status.ok
	confirm.pressed.connect(_unlock_land.bind(id))
	box.add_child(confirm)

func _sync_major_notice() -> void:
	var upcoming = sim.major_events_for() if sim.phase == "NIGHT" else []
	major_notice = upcoming[0] if not upcoming.is_empty() else {}
	for event in upcoming:
		if event.id not in sim.major_event_claims:
			major_notice = event
			break
	var eligible = not major_notice.is_empty() and int(major_notice.from_day) == sim.day and not major_notice.id in sim.major_event_views and not major_notice.id in sim.major_event_claims
	var scheduled = str(major_notice.id) if eligible else ""
	if scheduled != pending_major_event:
		pending_major_event = scheduled
		major_event_delay = MAJOR_EVENT_DELAY
	var fresh = not major_notice.is_empty() and major_notice.id not in sim.major_event_claims
	var state = "%s/%s" % [major_notice.id, fresh] if not major_notice.is_empty() else ""
	if state == major_notice_state: return
	major_notice_state = state
	if major_notice_pulse != null and major_notice_pulse.is_valid(): major_notice_pulse.kill()
	ui.major_event.scale = Vector2.ONE
	ui.major_event.visible = not major_notice.is_empty()
	if major_notice.is_empty(): return
	ui.major_event.text = "！重大事件\n" + str(major_notice.name)
	ui.major_event.tooltip_text = "查看公告与生效规则"
	if fresh:
		major_notice_pulse = ui.major_event.create_tween().set_loops().set_trans(Tween.TRANS_SINE)
		major_notice_pulse.tween_property(ui.major_event, "scale", Vector2.ONE * 1.06, .43)
		major_notice_pulse.tween_property(ui.major_event, "scale", Vector2.ONE, .60)

func _advance_major_event_popup(delta: float) -> void:
	if pending_major_event.is_empty() or sim.phase != "NIGHT": return
	major_event_delay = maxf(0.0, major_event_delay - delta)
	if major_event_delay > 0 or modal_layer != null or fading_modal != null: return
	if ui.build_catalog.visible or world.editing or world.placing_wall or not world.pressed_entity.is_empty(): return
	_show_major_event()

func _show_major_event() -> void:
	if sim.phase != "NIGHT" or major_notice.is_empty(): return
	var event = major_notice
	pending_major_event = ""
	if event.id not in sim.major_event_views:
		sim.major_event_views.append(event.id)
		_save()
	guide.event_opened()
	var box = _new_modal("major_event", str(event.name), 916)
	var notice = MajorEventPanel.new()
	box.add_child(notice)
	notice.populate(event, sim.event_challenge(event), event.id in sim.major_event_claims, sim.guest_defs.get(event.get("special_guest", ""), {}))
	notice.confirmed.connect(_confirm_major_event.bind(str(event.id)))

func _confirm_major_event(id: String) -> void:
	var result = sim.confirm_major_event(id)
	var grant = result.get("grant", {})
	var message = "已查看重大事件" if grant.is_empty() else "收到 " + MajorEventPanel.reward_text(grant)
	if _command(result, message): _close_modal(true, true)

func _unlock_land(id: String) -> void:
	if _command(sim.unlock_land_plot(id), "地块已解锁"):
		_close_modal(true, true)
		match id:
			"purchase_annex": guide.show_new_shop("slot")
			"trophy_gallery": guide.show_gallery()
			"decor_studio": guide.show_new_shop("decor_shop")

func _show_cashier_front() -> void:
	ui.info_panel.hide()
	var box = _new_modal("cashier_front","收银台",550)
	box.add_child(Style.text("升级同时花费声望与金币。",16,Style.MUTED,true))
	var upgrades = Style.button("招聘与改造", true)
	upgrades.pressed.connect(_show_cashier_page)
	box.add_child(upgrades)
	var bonuses = InspectorBonuses.new()
	box.add_child(bonuses)
	bonuses.present(sim, "cashier")

func _upgrade(key: String) -> void:
	var result = sim.upgrade(key)
	var id = str(result.get("facility_id", ""))
	var message = "已完成。"
	if result.ok and key == "tables":
		message = "新餐桌已摆好。" if Grid.placed(Grid.find(sim.layout, id)) else "没有合适空位，新餐桌已放入建造背包。"
	if _command(result, message):
		if key == "chefs" and not id.is_empty():
			_close_modal()
			_select_pending(id)
			guide.placement()
		else:
			_show_cashier_page()

func _rent_budget_text() -> String:
	var rent = sim.next_rent()
	if rent.is_empty(): return "本章房租已全部缴清"
	var missing = maxi(0, int(rent.amount) - sim.gold)
	var balance = "当前余额距房租还差 %d$" % missing if missing > 0 else "当前余额可覆盖房租"
	return "第 %d 天房租 %d$ · %s" % [int(rent.day), int(rent.amount), balance]

func _management_header(box: VBoxContainer, summary := "", hiring := false) -> void:
	var strip = Style.card()
	strip.add_theme_stylebox_override("panel", Style.box(ManagementCard.INSET, ManagementCard.EDGE, 9, 9))
	box.add_child(strip)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	strip.add_child(row)
	if not hiring:
		var portrait := Control.new()
		portrait.custom_minimum_size = Vector2(59, 50)
		portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(portrait)
		var chef = Actor.new()
		chef.name = "PurchaseChef"
		chef.position = Vector2(28, 39)
		chef.z_index = 2
		portrait.add_child(chef)
		chef.set_visual("chef")
		chef.set_display_zoom(1.50)
		chef.present("idle")
	var coins = Style.readout(row, "coins", "%d 金币" % sim.gold, _rent_budget_text())
	coins.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if hiring:
		Style.readout(row, "reputation", "%d 声望" % sim.reputation, "可用于招聘与改造的声望", Style.GREEN)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	if not summary.is_empty():
		var state = Style.text(summary, 15, Style.GREEN if not sim.purchase_spent() else Style.MUTED)
		state.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(state)

func _show_cashier_page() -> void:
	ui.info_panel.hide()
	var box = _new_modal("cashier", "招聘与改造", 746)
	_management_header(box, "", true)
	var entries = {"waiters": ["服务员", "crowd"], "chefs": ["厨师与灶台", "chef"], "tables": ["桌位", "table"],
		"menu_slots": ["菜单上架槽", "recipe"], "queue_capacity": ["排队容量", "door"], "relic_slots": ["奖杯展示位", "trophy"]}
	var progression = sim.upgrade_progression()
	for key in progression.unlocked:
		box.add_child(_upgrade_card(key, entries[key]))
	if not progression.next_key.is_empty():
		var key = progression.next_key
		box.add_child(_upgrade_card(key, entries[key], int(progression.next_day)))
	var waiting = sim.stored_facilities().filter(func(f): return f.type in ["table", "stove"])
	if sim.phase == "NIGHT" and not waiting.is_empty():
		box.add_child(Style.text("待放置", 15, Style.GOLD))
		var row = HFlowContainer.new()
		box.add_child(row)
		for f in waiting:
			var button = Style.button("放置 " + f.name)
			button.pressed.connect(_pick_pending.bind(str(f.id)))
			row.add_child(button)

func _upgrade_card(key: String, entry: Array, unlock_day := 0) -> Control:
	var card = ManagementCard.new()
	card.name = "Upgrade_" + key
	var locked = unlock_day > 0
	card.build(entry[1], entry[0], Style.GREEN, locked)
	var count = int(sim.attributes[key])
	var cap = int(sim.chapter.attribute_caps[key])
	var count_label = Style.text("%d / %d" % [count, cap], 14, ManagementCard.GRAY_TEXT if locked else Style.MUTED)
	card.heading.add_child(count_label)
	var capacity := ProgressBar.new()
	capacity.show_percentage = false
	capacity.custom_minimum_size.y = 5
	capacity.max_value = cap
	capacity.value = count
	capacity.add_theme_stylebox_override("background", Style.box(Color("23292a") if locked else ManagementCard.INSET, Color.TRANSPARENT, 2, 0))
	capacity.add_theme_stylebox_override("fill", Style.box(ManagementCard.GRAY_MUTED if locked else Style.GREEN, Color.TRANSPARENT, 2, 0))
	card.body.add_child(capacity)
	var status = sim.upgrade_status(key)
	var increase = mini(int(sim.chapter.upgrade_rules[key].get("step", 1)), cap - count)
	var caption = "+%d · %d 声望 + %d$" % [increase, sim.upgrade_cost(key), sim.upgrade_gold_cost(key)]
	if locked: caption = "第 %d 天解锁" % unlock_day
	elif increase <= 0: caption = "已达上限"
	var hint = "招聘" if key in ["chefs", "waiters"] else "改造"
	var button = card.action(caption, status.ok, hint if status.ok else str(status.error))
	button.name = "ApplyUpgrade"
	button.pressed.connect(_upgrade.bind(key))
	return card

func _show_build_page() -> void:
	if sim.phase != "NIGHT": return
	if ui.build_catalog.visible:
		_close_build_page()
		return
	ui.info_panel.hide()
	ui.build_catalog.show()
	_sync_build_dock()
	_sync_build_tools()
	guide.build_opened()

func _close_build_page() -> void:
	ui.build_catalog.hide()
	_cancel_placement()
	_sync_build_dock()

func _sync_build_dock() -> void:
	var night = sim.phase == "NIGHT"
	var building = ui.build_catalog.visible
	world.bottom_inset = BuildCatalog.HEIGHT + 18 if building else 0.0
	ui.open.visible = night and not building
	ui.menu.visible = night and not building
	ui.build.visible = night and not building
	ui.reservations.visible = sim.reservations.enabled() and sim.phase in ["NIGHT", "DAY"] and not building
	ui.trophy_bag.visible = sim.trophy_shop_unlocked() and sim.phase != "REPORT"
	var bag_left = -330 if building else -183
	var bag_bottom = -21 - world.bottom_inset if building else -19.0
	_rect(ui.trophy_bag, bag_left, bag_bottom - 47, bag_left + 47, bag_bottom, 1, 1)
	var toolbar_bottom = -21 - world.bottom_inset if building else -73.0
	_rect(ui.action_bar, -272, toolbar_bottom - 46, -18, toolbar_bottom, 1, 1)
	ui.toast_card.offset_top = -77 - world.bottom_inset
	ui.toast_card.offset_bottom = -19 - world.bottom_inset

func _sync_build_tools() -> void:
	var night = sim.phase == "NIGHT" and not world.drag_active
	var fixture = _selected_fixture()
	var placing = world.editing or world.placing_wall
	ui.move.visible = night and not placing and (world.selected_id.begins_with("preview_") or (not fixture.is_empty() and Grid.placed(fixture)))
	ui.rotate.visible = night and (world.placing_wall or Grid.can_rotate(fixture))
	ui.split.visible = night and not placing and Grid.can_split(fixture)
	ui.store.visible = night and not placing and Grid.can_store(fixture)
	ui.cancel_placement.visible = night and placing
	if ui.build_catalog.visible:
		var current = ""
		var status = "选一件物件，再到地图上放置"
		if world.placing_wall:
			current = "@wall"
			status = "按住左键拖铺隔墙"
		elif world.editing:
			current = world.selected_id
			status = "点击空格放置 " + str(fixture.get("name", ""))
		ui.build_catalog.refresh(sim, current, status)

func _cancel_placement() -> void:
	world.cancel_placement()
	_clear_inspector()

func _pick_catalog_item(id: String) -> void:
	if id == "@wall":
		_start_wall_placement()
	else:
		_select_pending(id)

func _pick_pending(id: String) -> void:
	_close_modal()
	_select_pending(id)

func _show_trophy_shop() -> void:
	if sim.phase != "NIGHT" or modal_kind == "trophy_shop": return
	if not sim.trophy_shop_unlocked():
		_notice("解锁奖杯展廊后即可打开奖杯盲盒。")
		return
	ui.info_panel.hide()
	guide.trophy_shop_opened()
	var box = _new_modal("trophy_shop", "奖杯盲盒", 910)
	trophy_box = TrophyBox.new()
	box.add_child(trophy_box)
	trophy_box.configure(sim)
	trophy_box.draw_requested.connect(_open_trophy_box)
	trophy_box.bag_requested.connect(_show_trophy_bag)
	trophy_box.place_requested.connect(_pick_pending)

func _open_trophy_box() -> void:
	if modal_kind != "trophy_shop" or not is_instance_valid(trophy_box) or trophy_box.opening: return
	var offer = sim.trophy_box_offer()
	var checkpoint = sim.export_state()
	var result = sim.draw_trophy()
	if not result.ok:
		_notice(result.error, true)
		trophy_box.refresh()
		return
	if not _save().is_empty():
		sim.restore_state(checkpoint)
		_refresh_all()
		trophy_box.refresh()
		return
	if modal_frame != null: modal_frame.show_error("")
	_refresh_all()
	trophy_box.animate_opening(result, offer)

func _show_trophy_bag() -> void:
	if not sim.trophy_shop_unlocked():
		_notice("解锁奖杯展廊后开放奖杯背包。")
		return
	var box = _new_modal("trophy_bag", "奖杯背包", 710)
	var displayed = sim.displayed_trophy_effects()
	var placed_count = Grid.facilities(sim.layout, "trophy").size()
	box.add_child(Style.text("已展示 %d / %d 件 · 同类奖杯只生效最高档" % [placed_count, int(sim.attributes.relic_slots)], 15, Style.GOLD))
	if sim.owned_relics.is_empty():
		box.add_child(Style.text("打开盲盒后，可从这里取出奖杯。", 15, Style.MUTED))
		return
	var search := LineEdit.new()
	search.placeholder_text = "搜索名称、品质或效果"
	search.visible = sim.owned_relics.size() > 7
	box.add_child(search)
	var entries = []
	for id in sim.owned_relics:
		var definition = sim.relic_defs[id]
		var fixture = Grid.find(sim.layout, "trophy_" + str(id))
		entries.append({"item": definition, "id": fixture.id, "placed": Grid.placed(fixture)})
	entries.sort_custom(func(a, b): return a.placed if a.placed != b.placed else int(a.item.rarity) > int(b.item.rarity))
	var rows := VBoxContainer.new()
	box.add_child(rows)
	for entry in entries:
		var tile = _trophy_bag_row(entry, displayed, placed_count)
		rows.add_child(tile)
	search.text_changed.connect(func(query):
		var term = query.strip_edges()
		for row in rows.get_children():
			row.visible = term.is_empty() or str(row.get_meta("search")).contains(term)
	)

func _trophy_bag_row(entry: Dictionary, displayed: Dictionary, placed_count: int) -> Control:
	var relic = entry.item
	var grade = int(relic.rarity)
	var tint = Trophies.grade_color(grade)
	var row_wrap = Style.card()
	row_wrap.add_theme_stylebox_override("panel", Style.box(Color("223138"), Color("465b5c").lerp(tint, .30), 8, 8))
	var row := HBoxContainer.new()
	row_wrap.add_child(row)
	row.add_child(TrophyArt.thumbnail(relic, Vector2(52, 47)))
	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)
	var state = ""
	if entry.placed:
		state = " · 生效中" if displayed.get(relic.effect_type, {}).get("id") == relic.id else " · 已展示"
	var label = "%s · %s品质%s" % [relic.name, Trophies.grade_name(grade), state]
	var description = Trophies.description(relic)
	row_wrap.set_meta("search", label + description)
	info.add_child(Style.text(label, 16, tint, true))
	info.add_child(Style.text(description, 14, Style.MUTED, true))
	var action = _icon_button("move", "移动奖杯" if entry.placed else "摆放奖杯")
	action.custom_minimum_size.x = 42
	action.disabled = sim.phase != "NIGHT" or (not entry.placed and placed_count >= int(sim.attributes.relic_slots))
	action.tooltip_text = "夜晚可布置" if sim.phase != "NIGHT" else ("展示位已满，请先收起一件" if action.disabled else action.tooltip_text)
	action.pressed.connect(_pick_pending.bind(entry.id))
	row.add_child(action)
	if entry.placed:
		var store = _icon_button("store", "收起奖杯")
		store.custom_minimum_size.x = 42
		store.disabled = sim.phase != "NIGHT"
		store.pressed.connect(_store_trophy.bind(entry.id))
		row.add_child(store)
	return row_wrap

func _store_trophy(id: String) -> void:
	if _command(sim.store_facility(id),"奖杯已收起，常驻效果停止生效。"):
		_show_trophy_bag()

func _show_decoration_shop() -> void:
	if sim.phase != "NIGHT" or not sim.decoration_shop_unlocked(): return
	ui.info_panel.hide()
	guide.shop_opened("decor_shop")
	var box = _new_modal("decor_shop", "装饰商店", 908)
	var summary = HBoxContainer.new()
	box.add_child(summary)
	Style.readout(summary, "star", "%d 闪星" % sim.stars, "持有闪星")
	summary.add_child(Style.text("同类效果覆盖时取最高值", 14, Style.MUTED))
	var offers = GridContainer.new()
	offers.columns = 2
	offers.add_theme_constant_override("h_separation", 8)
	offers.add_theme_constant_override("v_separation", 8)
	box.add_child(offers)
	for definition in sim.decoration_defs.values():
		var card = Style.card()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", Style.box(Style.BG, Color("4c6567"), 7, 9))
		offers.add_child(card)
		var row = HBoxContainer.new()
		card.add_child(row)
		var thumb = BuildCatalog.Thumbnail.new()
		thumb.kind = "decoration"
		thumb.decoration = definition
		thumb.custom_minimum_size = Vector2(65, 57)
		row.add_child(thumb)
		var details = VBoxContainer.new()
		details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		details.add_theme_constant_override("separation", 4)
		row.add_child(details)
		details.add_child(Style.text(definition.name, 16))
		details.add_child(Style.text(Decor.description(definition), 13, Style.MUTED, true))
		details.add_child(Style.text("%d×%d 格" % [definition.extent[0], definition.extent[1]], 12, Style.MUTED))
		var buy = Style.button("%d 闪星" % int(definition.star_cost))
		buy.name = "Buy_" + str(definition.id)
		buy.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		buy.disabled = sim.stars < int(definition.star_cost)
		buy.tooltip_text = "还差 %d 闪星" % (int(definition.star_cost) - sim.stars) if buy.disabled else "购买 " + str(definition.name)
		buy.pressed.connect(_buy_decoration.bind(str(definition.id)))
		row.add_child(buy)
	var bag = Style.button("打开建造背包")
	bag.pressed.connect(_open_decoration_inventory)
	box.add_child(bag)

func _buy_decoration(id: String) -> void:
	if _command(sim.buy_decoration(id), "装饰已放入建造背包。"):
		_show_decoration_shop()

func _open_decoration_inventory() -> void:
	_close_modal(false, true)
	if not ui.build_catalog.visible: _show_build_page()
	ui.build_catalog._select_category("decoration")

func _show_purchase_page() -> void:
	if sim.phase != "NIGHT": return
	if not sim.purchase_unlocked():
		_notice("解锁采购小厅后可采购", true)
		return
	ui.info_panel.hide()
	guide.shop_opened("slot")
	var box = _new_modal("purchase", "采购处", 746)
	_management_header(box, "今日已采购" if sim.purchase_spent() else "今日可购 1 件")
	guide.inline_note(box, "purchase_limit", "每天只能买一件，明晚换货。")
	var mods = sim.effective_modifiers()
	for index in sim.shop.size():
		box.add_child(_purchase_card(index, mods))
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(actions)
	var menu = Style.button("查看菜谱")
	menu.pressed.connect(_show_menu_page)
	actions.add_child(menu)

func _purchase_card(index: int, mods: Dictionary) -> Control:
	var offer = sim.shop[index]
	var card = ManagementCard.new()
	card.name = "PurchaseOffer_%d" % index
	if offer.type in ["empty", "empty_buff"]:
		var recipe_slot = offer.type == "empty"
		var recipe_status = "菜谱已集齐" if sim.owned_recipes.size() == sim.recipes.size() else "今日暂无菜谱"
		card.build("recipe" if recipe_slot else "star_outline", recipe_status if recipe_slot else "暂无增益", Style.MUTED)
		return card
	if offer.type == "recipe":
		var recipe = sim.recipes[offer.id]
		var quality = sim.preview_quality(offer.id)
		var price = sim.meal_price(str(offer.id), quality, mods)
		var seconds = float(recipe.cook_seconds) / (1.0 + float(mods.cook))
		card.build("recipe", recipe.name, Style.GOLD)
		card.heading.add_child(Style.text("菜谱", 13, Style.GOLD))
		var stats = Style.text("%d 金币/份 · %.1f 秒/锅 · %d 份/锅" % [price, seconds, int(recipe.batch_yield)], 14, Style.MUTED)
		stats.tooltip_text = "基础价值 %d 金币 · 当前品质 %d%%\n%s" % [int(recipe.base_value), roundi(quality * 100.0), recipe.description]
		stats.mouse_filter = Control.MOUSE_FILTER_PASS
		card.body.add_child(stats)
	else:
		var buff = sim.buff_defs[offer.id]
		var glyph = {"speed": "move", "cook": "stove", "patience": "clock", "quality": "star",
			"normal_arrivals": "crowd", "eat_time_reduction": "table", "flat_gold": "coins", "reputation": "reputation"}.get(buff.effect_type, "star")
		card.build(glyph, buff.name, Style.GREEN)
		card.heading.add_child(Style.text("%d★" % int(buff.level), 13, Style.GOLD))
		var summary = Style.text("%s · %d 天" % [buff.description, int(buff.duration_days)], 14, Style.MUTED, true)
		var active = sim.buff_states.get(offer.id, {})
		summary.tooltip_text = "当前 %d / %d 层" % [int(active.get("stack_count", 0)), int(buff.max_stacks)]
		summary.mouse_filter = Control.MOUSE_FILTER_PASS
		card.body.add_child(summary)
	var status = sim.purchase_offer_status(index)
	var buy = card.action("已采购" if offer.bought else "%d 金币" % int(offer.price), status.ok, "采购" if status.ok else str(status.error))
	buy.name = "PurchaseOfferAction"
	buy.pressed.connect(_buy.bind(index))
	return card

func _buy(index: int) -> void:
	var status = sim.purchase_offer_status(index)
	if not status.ok:
		_notice(status.error, true)
		return
	var offer = sim.shop[index]
	if offer.type == "buff":
		if _command(sim.buy_offer(index), "已采购，营业时生效。"):
			_show_purchase_page()
		return
	var recipe = sim.recipes[offer.id]
	var box = _new_modal("buy", "购买菜谱", 614)
	var card = ManagementCard.new()
	card.build("recipe", recipe.name, Style.GOLD)
	Style.readout(card.side, "coins", "%d 金币" % int(offer.price), "菜谱价格")
	box.add_child(card)
	if sim.menu.size() >= int(sim.attributes.menu_slots):
		guide.inline_note(box, "menu_full", "换下的菜谱会留在收藏，以后还能换回。")
		for index_to_replace in sim.menu.size():
			var replace = Style.button("替换 " + sim.recipes[sim.menu[index_to_replace]].name, true)
			var issue = sim.menu_slot_issue(index_to_replace, str(offer.id))
			replace.disabled = not issue.is_empty()
			replace.tooltip_text = issue
			replace.pressed.connect(_commit_purchase.bind(index, index_to_replace))
			box.add_child(replace)
		if sim.reservations.enabled():
			var collect = Style.button("购买并收入收藏")
			collect.pressed.connect(_commit_purchase.bind(index, -1, true))
			box.add_child(collect)
	else:
		var confirm = Style.button("购买并上架", true)
		confirm.pressed.connect(_commit_purchase.bind(index, -1))
		box.add_child(confirm)
	var back = Style.button("返回采购处")
	back.pressed.connect(_show_purchase_page)
	box.add_child(back)

func _commit_purchase(index: int, slot: int, collect := false) -> void:
	if _command(sim.buy_offer(index, slot, collect), "新菜谱已收入收藏。" if collect else "新菜谱已上架。"):
		_show_purchase_page()

func _show_reservations() -> void:
	if not sim.reservations.enabled() or sim.phase not in ["NIGHT", "DAY"]: return
	var box = _new_modal("reservations", "庭院晚宴 · 预约房态", 980)
	reservation_board = ReservationBoard.new()
	reservation_board.name = "ReservationBoard"
	box.add_child(reservation_board)
	var focus_day = int(reservation_conflict.get("day", sim.day)) if sim.phase == "NIGHT" else sim.day
	reservation_board.populate(sim, focus_day, guide)
	reservation_board.command_requested.connect(_booking_command)

func _booking_command(action: String, request: Dictionary) -> void:
	var book = sim.reservations
	var previous = book.export_state()
	var result: Dictionary
	match action:
		"plan": result = book.plan(sim, request.key, request.day, request.room, request.slot, request.recipe)
		"contract": result = book.confirm_contract(sim, request.key, request.tables)
		"cancel": result = book.cancel(sim, request.key)
		"walk_ins": result = book.set_walk_ins(sim, request.day, request.room, request.slot, request.allowed)
		_: return
	if not result.ok:
		_notice(str(result.error), true)
		return
	var error = _save()
	if not error.is_empty():
		book.load_state(previous)
		sim.revision += 1
		_refresh_all()
		return
	modal_frame.show_error("")
	_refresh_all()
	if result.get("negotiation", false):
		reservation_board.negotiation()
	else:
		reservation_board.refresh(action != "walk_ins")

func _show_menu_page() -> void:
	if sim.phase != "NIGHT": return
	var box = _new_modal("menu","当前菜单",780)
	box.add_child(Style.text("已上架 %d / %d 道菜。点击槽位换菜，新菜谱可在采购处购买。" % [sim.menu.size(),sim.attributes.menu_slots],15,Style.MUTED,true))
	for slot in range(int(sim.attributes.menu_slots)):
		var row = HBoxContainer.new()
		box.add_child(row)
		var name = sim.recipes[sim.menu[slot]].name if slot<sim.menu.size() else "空槽"
		var locked = slot < sim.menu.size() and not sim.reservations.locked_orders(str(sim.menu[slot])).is_empty()
		var button = Style.button("%d  ·  %s%s" % [slot + 1, name, "  ·  预约锁定" if locked else "    →  选择"])
		button.disabled = locked
		if locked: button.tooltip_text = sim.menu_slot_issue(slot)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_show_collection.bind(slot))
		row.add_child(button)
		if slot<sim.menu.size() and sim.menu.size()>1:
			var remove = Style.button("下架")
			var issue = sim.menu_slot_issue(slot)
			remove.disabled = not issue.is_empty()
			remove.tooltip_text = issue
			remove.pressed.connect(_remove_menu.bind(slot))
			row.add_child(remove)

func _show_collection(slot: int) -> void:
	if sim.phase != "NIGHT": return
	var box = _new_modal("collection","菜单槽 %d · 选择菜谱" % (slot+1),790)
	var hint = "散客按喜好点菜，纪念日客可能加点甜点。" if sim.reservations.enabled() else "更换已解锁菜谱免费。菜单多样性会影响客人的随机选菜。"
	box.add_child(Style.text(hint,14,Style.MUTED,true))
	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size.y = minf(420,get_viewport_rect().size.y-360)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for id in sim.owned_recipes:
		var r = sim.recipes[id]
		var row = HBoxContainer.new()
		list.add_child(row)
		var label = Style.text("%s\n%d 基础金币 · %.0f 秒 / 锅 · %d 份" % [r.name,r.base_value,r.cook_seconds,r.batch_yield],14,Style.INK,true)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var button = Style.button("已上架" if id in sim.menu else "换入",id not in sim.menu)
		var issue = sim.menu_slot_issue(slot, str(id))
		button.disabled = id in sim.menu or not issue.is_empty()
		button.tooltip_text = issue
		button.pressed.connect(_commit_menu.bind(slot,id))
		row.add_child(button)
	var back = Style.button("返回菜单")
	back.pressed.connect(_show_menu_page)
	box.add_child(back)

func _commit_menu(slot: int, id: String) -> void:
	if _command(sim.change_menu(slot,id),"菜单已更新。"):
		_show_menu_page()

func _remove_menu(slot: int) -> void:
	if _command(sim.remove_menu(slot),"这道菜已下架，仍在收藏中。"):
		_show_menu_page()

func _show_settings() -> void:
	var box = _new_modal("settings","设置",530)
	box.add_child(Style.text("%s  ·  第 %d 天" % [sim.chapter.title, sim.day], 17, Style.INK))
	box.add_child(Style.text("本章进度仅在夜晚与结算点存档", 15, Style.MUTED))
	if sim.phase == "DAY":
		var pause = Style.button("继续营业" if sim.paused else "暂停营业")
		pause.pressed.connect(func(): _toggle_pause(); _show_settings())
		box.add_child(pause)
	var focus = Style.button("复位视野 [%s]" % keys.text("focus"))
	focus.pressed.connect(func(): world.focus_restaurant(); _dismiss_modal())
	box.add_child(focus)
	var keyboard = Style.button("按键设置")
	keyboard.name = "OpenKeySettings"
	keyboard.pressed.connect(_show_key_settings)
	box.add_child(keyboard)
	var handbook = Style.button("玩法指南")
	handbook.pressed.connect(_show_handbook)
	box.add_child(handbook)
	var replay = Style.button("再听阿禾讲一遍")
	replay.pressed.connect(func(): _close_modal(); guide.replay())
	box.add_child(replay)
	if guide.mode != "off":
		var disable = Style.button("关闭阿禾引导")
		disable.pressed.connect(func(): guide.skip(); _dismiss_modal())
		box.add_child(disable)
	var restart = Style.button("重新开始本章")
	restart.pressed.connect(_confirm_restart)
	box.add_child(restart)
	var leave = Style.button("返回主界面")
	leave.pressed.connect(_return_to_title)
	box.add_child(leave)
	var done = Style.button("返回餐厅", true)
	done.pressed.connect(_dismiss_modal)
	box.add_child(done)

func _show_handbook() -> void:
	var box = _new_modal("handbook", "阿禾的玩法指南", 680)
	guide.populate_handbook(box)
	var actions = HFlowContainer.new()
	box.add_child(actions)
	if sim.phase == "NIGHT":
		var practice = Style.button("练习合桌", true)
		practice.pressed.connect(func(): _close_modal(); guide.teach_tables())
		actions.add_child(practice)
		if not major_notice.is_empty():
			var event = Style.button("查看重大事件")
			event.pressed.connect(_show_major_event)
			actions.add_child(event)
	var back = Style.button("返回设置")
	back.pressed.connect(_show_settings)
	actions.add_child(back)

func _show_key_settings() -> void:
	var box = _new_modal("key_settings", "按键设置", 720)
	box.add_child(Style.text("点按右侧键位，再按一个键。Esc 取消改键。", 15, Style.MUTED))
	var columns = HBoxContainer.new()
	box.add_child(columns)
	var grids = []
	for title in ["营业与布置", "打开页面"]:
		var card = Style.card()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", Style.box(Style.BG, Color("547071"), 8, 12))
		columns.add_child(card)
		var content = VBoxContainer.new()
		card.add_child(content)
		content.add_child(Style.text(title, 15, Style.GREEN))
		var grid = GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("v_separation", 5)
		grid.add_theme_constant_override("h_separation", 12)
		content.add_child(grid)
		grids.append(grid)
	for action in KeyBindings.ACTIONS:
		var rows = grids[1] if action in ["build", "menu", "upgrades", "trophy_bag", "trophy_shop", "purchase"] else grids[0]
		var label = Style.text(KeyBindings.ACTIONS[action][0], 15)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rows.add_child(label)
		var button = Style.button(keys.text(action))
		button.name = "KeyBind_" + action
		button.custom_minimum_size.x = 102
		button.pressed.connect(_begin_key_binding.bind(action))
		rows.add_child(button)
		binding_buttons[action] = button
	var footer = HBoxContainer.new()
	box.add_child(footer)
	var reset = Style.button("恢复默认")
	reset.name = "ResetKeyBindings"
	reset.pressed.connect(_reset_key_bindings)
	footer.add_child(reset)
	var back = Style.button("返回设置")
	back.pressed.connect(_show_settings)
	footer.add_child(back)

func _begin_key_binding(action: String) -> void:
	_end_key_binding()
	binding_action = action
	binding_buttons[action].text = "请按键"

func _end_key_binding() -> void:
	if binding_buttons.has(binding_action): binding_buttons[binding_action].text = keys.text(binding_action)
	binding_action = ""
	if modal_frame != null: modal_frame.show_error("")

func _reset_key_bindings() -> void:
	_end_key_binding()
	var error = keys.reset()
	if not error.is_empty():
		modal_frame.show_error(error)
		return
	for action in binding_buttons: binding_buttons[action].text = keys.text(action)
	_update_hud()

func _return_to_title() -> void:
	if sim != null and modal_kind != "restore_error": _save()
	if return_to_title.has_connections():
		return_to_title.emit()
	else:
		get_tree().change_scene_to_file("res://scenes/title.tscn")

func _new_modal(kind: String, title: String, width: int = 780) -> VBoxContainer:
	if world != null: world.stop_follow()
	var opener = modal_opener if modal_layer != null else get_viewport().gui_get_focus_owner()
	var previous_layer = modal_layer if modal_layer != null else fading_modal
	var backdrop_opacity = float(previous_layer.get_child(0).modulate.a) if previous_layer != null else 0.0
	_close_modal(false)
	_discard_fading_modal()
	modal_opener = opener
	modal_kind = kind
	if world != null:
		world.camera_input_enabled = false
		world.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
		ui.overlay.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	modal_layer = CanvasLayer.new()
	modal_layer.layer = 20
	add_child(modal_layer)
	var dark = ColorRect.new()
	dark.color = Color("142532", 0.70)
	modal_layer.add_child(dark)
	_fill(dark)
	modal_frame = ModalFrame.new()
	modal_frame.theme = theme
	modal_layer.add_child(modal_frame)
	_fill(modal_frame)
	modal_frame.build(kind, title, width, _dismiss_modal)
	modal_frame.animate_in(dark, backdrop_opacity)
	return modal_frame.body

func _discard_fading_modal() -> void:
	if fading_modal == null: return
	remove_child(fading_modal)
	fading_modal.queue_free()
	fading_modal = null

func _close_modal(restore_focus := true, animate := false) -> void:
	if modal_layer != null:
		binding_action = ""
		binding_buttons.clear()
		if animate:
			_discard_fading_modal()
			fading_modal = modal_layer
			modal_frame.animate_out(fading_modal.get_child(0), _discard_fading_modal)
		else:
			remove_child(modal_layer)
			modal_layer.queue_free()
		modal_layer = null
		modal_frame = null
		reservation_board = null
		trophy_box = null
		if world != null:
			ui.overlay.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
			world.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
		if restore_focus and is_instance_valid(modal_opener) and modal_opener.is_visible_in_tree():
			modal_opener.grab_focus()
		modal_opener = null
	modal_kind = ""
	if world != null: world.camera_input_enabled = true

func _dismiss_modal() -> void:
	_close_modal(true, sim.phase != "REPORT")
	if sim.phase == "REPORT": _show_report()

func _peak_forecast(for_day: int, compact := false) -> String:
	for event in sim.events_for(for_day):
		if not event.has("arrival_peak"): continue
		var peak = event.arrival_peak
		var period = MajorEventPanel.peak_time(peak)
		var share = roundi(float(peak.share) * 100)
		if compact: return "%s · %d%%" % [period, share]
		return "%s\n%s 集中约 %d%%" % [event.name, period, share]
	return ""

func _show_diagnostic_on_map(r: Dictionary) -> void:
	var key = str(r.diagnosis.focus)
	if key.is_empty(): return
	var description = ReportPanel.DIAGNOSTIC_TEXT[key]
	var facilities = description.facilities + r.diagnosis.stages[key].tables
	world.set_diagnostic_targets(facilities, key == "queue", true)
	ui.diagnostic_label.text = str(description.label)
	ui.diagnostic_button.text = "返回日报"
	ui.diagnostic_card.show()

func _preview_report_diagnosis() -> void:
	_close_modal(true, true)
	_show_diagnostic_on_map(sim.last_report)
	ui.diagnostic_button.grab_focus()

func _clear_diagnostic() -> void:
	world.set_diagnostic_targets([], false)
	ui.diagnostic_card.hide()

func _dismiss_diagnostic() -> void:
	if sim.phase == "REPORT":
		_show_report()
	else:
		_clear_diagnostic()

func _show_report(reveal_rewards := false) -> void:
	_clear_diagnostic()
	ui.info_panel.hide()
	status_timer = 0.0
	ui.toast_card.hide()
	report_shown_day = sim.day
	var report = sim.last_report.merged({
		"gold_after": sim.gold, "reputation_after": sim.reputation, "stars_after": sim.stars, "day": sim.day,
	}, true)
	var outcome = "营业复盘" if report.result == "CONTINUE" else ("章节胜利" if report.result == "WIN" else "房租不足")
	var box = _new_modal("report","第 %d 天 · %s" % [sim.day,outcome],920)
	var panel = ReportPanel.new()
	box.add_child(panel)
	panel.locate_requested.connect(_preview_report_diagnosis)
	panel.continue_requested.connect(_continue_night)
	panel.restart_requested.connect(_confirm_restart)
	panel.return_requested.connect(_return_to_title)
	panel.history_requested.connect(_show_report_history)
	var previous: Dictionary = sim.reports[-2] if sim.reports.size() >= 2 else {}
	var next_day = sim.day + 1
	var peak = _peak_forecast(next_day) if report.result == "CONTINUE" else ""
	var notices: Array[String] = []
	notices.assign(report.get("story_notices", []))
	if not peak.is_empty():
		notices.append(peak.replace("\n", "  "))
	if report.result == "CONTINUE":
		if sim.reservations.enabled(): notices.append(sim.courtyard_outlook(next_day))
		for event in sim.major_events_for(next_day):
			if int(event.from_day) == next_day and not peak.begins_with(str(event.name) + "\n"):
				notices.append(str(event.name))
	panel.populate(report, previous, sim.catalog, notices, guide.report_text(report, peak))
	if reveal_rewards: panel.reveal_earned_goals()

func _show_report_history() -> void:
	if sim.reports.is_empty(): return
	var box = _new_modal("report_history", "历史日报", 970)
	var panel = ReportHistory.new()
	box.add_child(panel)
	panel.populate(sim.reports, sim.catalog)

func _continue_night() -> void:
	var result = sim.continue_night()
	var opened = result.get("opened_plots", [])
	var message = "夜晚准备" if opened.is_empty() else "、".join(opened) + "现已开放"
	if _command(result, message):
		_close_modal(true, true)
		report_shown_day = -1
		accumulator = 0
		fast_forward = false
		world.cancel_placement()
		inspected = {}
		_refresh_all()
		guide.night()

func _confirm_restart() -> void:
	var box = _new_modal("restart","重新开始本章？",570)
	box.add_child(Style.text("会替换当前检查点。旧版本档案在首次覆盖前会留作备份。",15,Style.MUTED,true))
	var seed_input = LineEdit.new()
	seed_input.placeholder_text = "可选：输入整数种子复现同一局"
	box.add_child(seed_input)
	var confirm = Style.button("确认重新开局")
	confirm.add_theme_stylebox_override("normal", Style.box(Color("643f3e"), Style.RED.darkened(.28), 7, 10))
	confirm.add_theme_color_override("font_color", Color("ffe1cf"))
	confirm.pressed.connect(func(): _restart_run(int(seed_input.text) if seed_input.text.is_valid_int() else int(Time.get_ticks_usec()%1000000000)))
	box.add_child(confirm)
	var cancel = Style.button("取消", true)
	cancel.pressed.connect(_dismiss_modal)
	box.add_child(cancel)

func _restart_run(new_seed: int) -> void:
	_close_modal()
	_discard_fading_modal()
	_clear_diagnostic()
	sim.new_run(new_seed)
	pending_major_event = ""
	service_feedback.reset()
	world.reset_scene_time()
	report_shown_day = -1
	fast_forward = false
	accumulator = 0
	_close_build_page()
	world.focus_restaurant()
	ui.info_panel.hide()
	inspected = {}
	_save()
	_refresh_all()
	guide.start_visit()
	if guide.stage.is_empty(): _notice("新开局")

func _input(event: InputEvent) -> void:
	if world != null and (event.is_pressed() or event is InputEventGesture):
		world.stop_follow()
	if sim == null or keys == null or not event is InputEventKey or not event.pressed or event.echo: return
	var key = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	var modified = event.alt_pressed or event.ctrl_pressed or event.meta_pressed or event.shift_pressed
	if binding_action.is_empty():
		if modal_layer != null or modified or get_viewport().gui_get_focus_owner() is LineEdit: return
		var action = keys.action_for(key)
		if not action.is_empty():
			get_viewport().set_input_as_handled()
			_activate_shortcut(action)
		return
	get_viewport().set_input_as_handled()
	var error = ""
	if key != KEY_ESCAPE:
		error = "请直接按一个键。" if modified else keys.bind(binding_action, key)
	if not error.is_empty():
		modal_frame.show_error(error)
		return
	_end_key_binding()
	_update_hud()

func _unhandled_key_input(event: InputEvent) -> void:
	if sim == null or not event is InputEventKey or not event.pressed or event.echo: return
	var key = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	if key != KEY_ESCAPE: return
	if modal_layer != null:
		if modal_kind in ["key_settings", "handbook"]: _show_settings()
		elif modal_kind not in ["report", "restore_error", "config_error"]: _dismiss_modal()
	elif world.editing or world.placing_wall or world.drag_active:
		_cancel_placement()
	elif ui.build_catalog.visible:
		_close_build_page()
	elif ui.diagnostic_card.visible:
		_dismiss_diagnostic()
	else:
		world.cancel_placement()
		_clear_inspector()

func _activate_shortcut(action: String) -> void:
	match action:
		"open": _open_day()
		"pause": _toggle_pause()
		"focus": world.focus_restaurant()
		"fast": _toggle_fast()
		"menu": _show_menu_page()
		"rotate": _rotate_selection()
		"split": _split_selection()
		"store": _store_selection()
		"build": _show_build_page()
		"upgrades": _show_cashier_page()
		"trophy_bag": _show_trophy_bag()
		"trophy_shop": _show_trophy_shop()
		"purchase": _show_purchase_page()
