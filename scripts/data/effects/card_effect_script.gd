class_name CardEffectScript
extends RefCounted
## 一张卡牌编译后的能力脚本（语法见 docs/EffectDsl.md，采用候选 D）。
## CSV 载入时由 EffectParser 解析；语法错误记录在 errors，不阻断其他卡牌加载。
##
## 语义：
## - 锦囊（spell）：顶层语句在打出时执行一次；不允许 when 事件块。
## - 环境（environment）：视为「不占放置位置的实体」——顶层语句在放置到某列时执行一次，
##   并且**允许 when 事件块**；事件按环境所在列触发（实体事件看同列，turn_start/turn_end 每列一次），
##   由战斗层 _fire_environment_event() 调用 run_event()。禁止 evolve/base/aura/双亡语/区域作用域。
## - 实体（entity）：能力属于召唤出来的实体，必须写在 when 事件块中（如 when enter: ...），
##   顶层语句会被判定为非法；由战斗层在该实体触发对应事件时调用 run_event()。

var on_play: Array = []
var events: Array = []
var errors: Array[String] = []
var evolve_filter_text: String = ""
var is_evolve_ability: bool = false
var is_base_ability: bool = false
var aura_buffs: Array[Dictionary] = []
var aura_hand_costs: Array[Dictionary] = []
var aura_spell_costs: Array[Dictionary] = []
var doubles_death_effects: bool = false
var in_hand_scope: bool = false
var in_deck_scope: bool = false


static func parse(source: String) -> CardEffectScript:
	var script := CardEffectScript.new()
	if source.strip_edges().is_empty():
		return script
	var parser := EffectParser.new()
	var program: Dictionary = parser.parse_program(source)
	script.on_play = program.get("on_play", [])
	script.events = program.get("events", [])
	script.errors = parser.errors
	script._extract_declarations()
	return script


## 从已编译的程序（例如编译包）直接构造，跳过解析。
static func from_program(program: Dictionary, parse_errors: Array = []) -> CardEffectScript:
	var script := CardEffectScript.new()
	script.on_play = program.get("on_play", [])
	script.events = program.get("events", [])
	for error_message: Variant in parse_errors:
		script.errors.append(str(error_message))
	script._extract_declarations()
	return script


## 供编译包序列化。
func to_program() -> Dictionary:
	return {"on_play": on_play, "events": events}


func has_errors() -> bool:
	return not errors.is_empty()


func has_effect() -> bool:
	return not on_play.is_empty() or not events.is_empty()


func _arg_value(arg: Variant) -> Variant:
	if not arg is Dictionary:
		return null
	var data: Dictionary = arg
	var arg_type: String = str(data.get("type", ""))
	if arg_type == "str" or arg_type == "num" or arg_type == "bool":
		return data.get("value", null)
	if arg_type == "var":
		return str(data.get("name", ""))
	if arg_type == "un":
		# 负号/not 在 AST 里是一元节点；声明类参数（光环范围、费用修正等）需要还原出数值。
		var op: String = str(data.get("op", ""))
		var inner_value: Variant = _arg_value(data.get("value", {}))
		if op == "neg":
			if inner_value is int or inner_value is float:
				return -float(inner_value) if inner_value is float else -int(inner_value)
			if inner_value is String and inner_value.is_valid_int():
				return -int(inner_value)
			return null
		if op == "not":
			return not bool(inner_value)
		return null
	return null


func _int_arg(arg: Variant) -> int:
	var value: Variant = _arg_value(arg)
	if value is int or value is float:
		return int(value)
	if value is bool:
		return 1 if value else 0
	if value is String and value.is_valid_int():
		return int(value)
	return 0


func _bool_arg(arg: Variant) -> bool:
	var value: Variant = _arg_value(arg)
	if value is bool:
		return value
	if value is int or value is float:
		return int(value) != 0
	if value is String:
		return value.to_lower() == "true" or value == "1"
	return false


func has_event(event_name: String) -> bool:
	for trigger: Dictionary in events:
		if str(trigger.get("event", "")) == event_name:
			return true
	return false


## 检查入场事件是否声明了多目标选择（choose），供 UI/服务器生成目标需求。
## 返回 {} 或 {"count": int, "selector": String}。
func target_requirement() -> Dictionary:
	# 锦囊的多目标 choose 写在顶层；实体入场 choose 写在 when enter 内；
	# 进化也是一种特殊入场（b9aee43 之后被延迟结算），when evolved 里的 choose 同样需要玩家选目标。
	var found: Dictionary = _find_choose(on_play)
	if not found.is_empty():
		return found
	for trigger: Dictionary in events:
		var event_name: String = str(trigger.get("event", ""))
		if event_name != "enter" and event_name != "evolved":
			continue
		found = _find_choose(trigger.get("body", []))
		if not found.is_empty():
			return found
	return {}


## 该卡是否要求玩家在打出时选择移动位置（顶层 move_entity(target) 单参数形式）。
func move_requires_position() -> bool:
	return _find_move_to_chosen_position(on_play)


## 顶层语句是否真正引用了 chosen / chosen_if 目标节点。
func requires_single_target() -> bool:
	return _has_chosen_reference(on_play)


func _has_chosen_reference(node: Variant) -> bool:
	if node is Array:
		for item: Variant in node:
			if _has_chosen_reference(item):
				return true
		return false
	if not node is Dictionary:
		return false
	var data: Dictionary = node
	if str(data.get("type", "")) == "target":
		var selector: String = str(data.get("selector", ""))
		if selector == "chosen" or selector == "chosen_if":
			return true
	for key: Variant in data.keys():
		if _has_chosen_reference(data[key]):
			return true
	return false


## 该卡是否要求玩家在打出时选择一列。
func column_requirement() -> bool:
	return _find_call(on_play, "choose_column")


func _find_call(block: Variant, call_name: String) -> bool:
	if not block is Array:
		return false
	for statement: Variant in block:
		if not statement is Dictionary:
			continue
		var data: Dictionary = statement
		if str(data.get("type", "")) == "call" and str(data.get("name", "")) == call_name:
			return true
		for key: String in ["body", "else"]:
			if _find_call(data.get(key, []), call_name):
				return true
	return false


func _find_move_to_chosen_position(block: Variant) -> bool:
	if not block is Array:
		return false
	for statement: Variant in block:
		if not statement is Dictionary:
			continue
		var data: Dictionary = statement
		if (
			str(data.get("type", "")) == "call"
			and str(data.get("name", "")) == "move_entity"
			and (data.get("args", []) as Array).size() == 1
		):
			return true
		for key: String in ["body", "else"]:
			if _find_move_to_chosen_position(data.get(key, [])):
				return true
	return false


func _find_choose(block: Variant) -> Dictionary:
	if not block is Array:
		return {}
	for statement: Variant in block:
		if not statement is Dictionary:
			continue
		var data: Dictionary = statement
		if str(data.get("type", "")) == "call" and str(data.get("name", "")) == "choose":
			var args: Array = data.get("args", [])
			if args.size() >= 2:
				var count: int = int((args[0] as Dictionary).get("value", 0))
				var selector: String = str((args[1] as Dictionary).get("value", ""))
				return {"count": count, "selector": selector}
		for key: String in ["body", "else"]:
			var found: Dictionary = _find_choose(data.get(key, []))
			if not found.is_empty():
				return found
	return {}


## 按卡牌种类校验语义；返回错误列表。
func validate_for_kind(kind: String) -> Array[String]:
	var problems: Array[String] = []
	if kind == "entity":
		for statement: Variant in on_play:
			if not statement is Dictionary:
				continue
			var data: Dictionary = statement
			var call_name: String = str(data.get("name", ""))
			if str(data.get("type", "")) != "call" or call_name not in ["evolve", "base", "aura_buff", "aura_hand_cost", "aura_spell_cost", "double_death_effects", "in_hand", "in_deck"]:
				problems.append("实体牌顶层只允许 evolve/base/aura/double_death_effects/in_hand/in_deck 声明；其他能力必须写在 when 事件块中。")
				break
		for trigger: Dictionary in events:
			var body: Array = trigger.get("body", [])
			if _has_chosen_reference(body) and _find_choose(body).is_empty():
				problems.append("实体牌事件“%s”使用了 chosen，但没有声明 choose(...) 目标选择。" % str(trigger.get("event", "")))
	elif kind == "spell" or kind == "environment":
		if is_base_ability or is_evolve_ability or not aura_buffs.is_empty() or not aura_hand_costs.is_empty() or not aura_spell_costs.is_empty() or doubles_death_effects or in_hand_scope or in_deck_scope:
			problems.append("evolve / base / aura / 双亡语 / 区域作用域只能用于实体牌，不能用于锦囊或环境牌。")
		if kind == "spell" and not events.is_empty():
			problems.append("锦囊牌不能使用 when 事件块；锦囊能力在打出时直接执行。")
		# 环境牌被视为「不占放置位置的实体」：允许 when 事件块，
		# 事件按环境所在列触发（引擎 _fire_environment_event 负责）。
		if kind == "environment":
			for trigger: Dictionary in events:
				var body: Array = trigger.get("body", [])
				if _has_chosen_reference(body) and _find_choose(body).is_empty():
					problems.append("环境牌事件“%s”使用了 chosen，但没有声明 choose(...) 目标选择。" % str(trigger.get("event", "")))
	return problems


func _extract_declarations() -> void:
	evolve_filter_text = ""
	is_evolve_ability = false
	is_base_ability = false
	aura_buffs.clear()
	aura_hand_costs.clear()
	aura_spell_costs.clear()
	doubles_death_effects = false
	in_hand_scope = false
	in_deck_scope = false
	for statement: Variant in on_play:
		if not statement is Dictionary:
			continue
		var data: Dictionary = statement
		if str(data.get("type", "")) != "call":
			continue
		var call_name: String = str(data.get("name", ""))
		var args: Array = data.get("args", [])
		if call_name == "base":
			is_base_ability = true
		elif call_name == "double_death_effects":
			doubles_death_effects = true
		elif call_name == "in_hand":
			in_hand_scope = true
		elif call_name == "in_deck":
			in_deck_scope = true
		elif call_name == "aura_buff" and args.size() >= 5:
			var aura_filter_text: String = ""
			if args.size() > 5:
				aura_filter_text = str(_arg_value(args[5])).strip_edges()
			var aura_source_filter_text: String = ""
			if args.size() > 9:
				aura_source_filter_text = str(_arg_value(args[9])).strip_edges()
			aura_buffs.append({
				"selector": str(_arg_value(args[0])),
				"buff": str(_arg_value(args[1])),
				"min_column": _int_arg(args[2]),
				"max_column": _int_arg(args[3]),
				"exclude_self": _bool_arg(args[4]),
				"filter": aura_filter_text,
				"attack": _int_arg(args[6]) if args.size() > 6 else 0,
				"health": _int_arg(args[7]) if args.size() > 7 else 0,
				"shield": _int_arg(args[8]) if args.size() > 8 else 0,
				"source_filter": aura_source_filter_text,
			})
			if not aura_filter_text.is_empty():
				var aura_filter := CardFilter.new()
				if not aura_filter.parse(aura_filter_text):
					for message: String in aura_filter.errors:
						errors.append("光环筛选条件错误：%s" % message)
			if not aura_source_filter_text.is_empty():
				var aura_source_filter := CardFilter.new()
				if not aura_source_filter.parse(aura_source_filter_text):
					for message: String in aura_source_filter.errors:
						errors.append("光环来源筛选条件错误：%s" % message)
		elif call_name == "aura_hand_cost" and args.size() >= 3:
			aura_hand_costs.append({
				"side": str(_arg_value(args[0])),
				"filter": str(_arg_value(args[1])),
				"delta": _int_arg(args[2]),
			})
		elif call_name == "aura_spell_cost" and args.size() >= 2:
			aura_spell_costs.append({
				"side": str(_arg_value(args[0])),
				"delta": _int_arg(args[1]),
			})
		elif call_name == "evolve" and args.size() >= 1:
			is_evolve_ability = true
			var filter_node: Variant = args[0]
			if filter_node is Dictionary and str(filter_node.get("type", "")) == "str":
				evolve_filter_text = str(filter_node.get("value", ""))
			elif filter_node is Dictionary and str(filter_node.get("type", "")) == "var":
				evolve_filter_text = str(filter_node.get("name", ""))
	if not evolve_filter_text.is_empty():
		var filter := CardFilter.new()
		if not filter.parse(evolve_filter_text):
			for message: String in filter.errors:
				errors.append("进化筛选条件错误：%s" % message)


## 实体触发事件时调用；event_handle 为触发事件的实体句柄。
func run_on_play(context: EffectContext) -> Array[String]:
	if has_errors():
		return ["能力脚本存在语法错误，未执行。"]
	var runner := EffectRunner.new(context)
	return runner.run_program_on_play(_program())


## 实体触发事件时调用；event_handle 为触发事件的实体句柄。
func run_event(context: EffectContext, event_name: String, event_handle) -> Array[String]:
	if has_errors():
		return ["能力脚本存在语法错误，未执行。"]
	var runner := EffectRunner.new(context)
	return runner.run_program_event(_program(), event_name, event_handle)


func _program() -> Dictionary:
	return {"on_play": on_play, "events": events}
