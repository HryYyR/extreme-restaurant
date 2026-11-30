extends PanelContainer

const Style = preload("res://scripts/ui/style.gd")
const Trophies = preload("res://scripts/core/trophies.gd")
const Rules = preload("res://scripts/core/rules.gd")

const EFFECTS_BY_TARGET = {
	"pass": ["pass_space"],
	"stove": ["stove_space", "cook", "quality_bonus", "cook_yield", "cook_quality_roll"],
	"chef": ["chef_carry", "chef_speed", "service_reduction"],
	"waiter": ["waiter_orders", "waiter_food", "speed", "service_reduction"],
	"customer": ["guest_speed", "choose_reduction", "order_patience", "patience", "eat_time_reduction", "price_pct", "flat_gold", "reputation"],
	"cashier": ["normal_arrivals", "rare_extra", "price_pct", "flat_gold", "reputation"],
}
const CAPACITY_LABELS = {
	"pass_space": ["出餐口餐位", "份"],
	"stove_space": ["灶台备餐位", "份"],
	"chef_carry": ["单次搬运上限", "份"],
	"waiter_orders": ["单次交单上限", "单"],
	"waiter_food": ["单次取餐上限", "份"],
}

var heading: Label
var summary: Label

func _ready() -> void:
	name = "InspectorBonuses"
	add_theme_stylebox_override("panel", Style.box(Style.BG, Color("476160"), 8, 9))
	var stack = VBoxContainer.new()
	stack.add_theme_constant_override("separation", 4)
	add_child(stack)
	heading = Style.text("", 13, Style.GOLD)
	stack.add_child(heading)
	summary = Style.text("", 14, Style.INK, true)
	summary.add_theme_constant_override("line_spacing", 4)
	summary.mouse_filter = Control.MOUSE_FILTER_PASS
	stack.add_child(summary)
	hide()

func present(sim, target: String, guest: Dictionary = {}) -> int:
	var effects: Array = EFFECTS_BY_TARGET.get(target, [])
	if effects.is_empty():
		hide()
		return 0
	if guest.get("payment_override", "") == "ZERO":
		effects = effects.filter(func(effect): return effect not in ["price_pct", "flat_gold"])

	var trophies = sim.displayed_trophy_effects()
	var temporary = Rules.modifier(sim.buff_states, sim.buff_defs)
	var rows := PackedStringArray()
	var sources := PackedStringArray()
	var has_capacity := false
	for effect in effects:
		var trophy = trophies.get(effect, {})
		var amount = float(temporary.get(effect, 0.0)) + float(trophy.get("effect_value", 0.0))
		if effect == "quality_bonus":
			amount += float(temporary.quality) * float(sim.chapter.quality_rules.step)

		if CAPACITY_LABELS.has(effect):
			var label = CAPACITY_LABELS[effect]
			var bonus = int(amount)
			var limit = sim.service_capacity(effect, bonus)
			var delta = "（+%d）" % bonus if bonus > 0 else ""
			rows.append("%s %d %s%s" % [label[0], limit, label[1], delta])
			has_capacity = true
		elif not is_zero_approx(amount):
			if effect == "patience" and guest.get("unlimited_food_wait", false):
				rows.append("等餐扣声望间隔 +%d%%" % roundi(amount * 100.0))
			else:
				rows.append(Trophies.effect_description(effect, amount, float(trophy.get("chance", 0.0))))

		if not trophy.is_empty():
			sources.append("奖杯 · " + str(trophy.name))
	for id in sim.buff_states:
		var buff = sim.buff_defs[id]
		var effect = "quality_bonus" if buff.effect_type == "quality" else str(buff.effect_type)
		if effect in effects:
			sources.append("采购增益 · %s（%d 层）" % [buff.name, int(sim.buff_states[id].stack_count)])

	heading.text = "容量与增益" if has_capacity else ("经营增益" if target == "cashier" else "生效增益")
	summary.text = "\n".join(rows)
	summary.tooltip_text = "\n".join(sources)
	visible = not rows.is_empty()
	return rows.size()
