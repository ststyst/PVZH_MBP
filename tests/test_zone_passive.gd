@tool
extends McpTestSuite
## 区域被动（in_hand / in_deck）测试。suite = "zone_passive"。
##
## 覆盖芦荟队长那类写法：卡牌在手上/牌库里也监听战场事件，
## 用 gain_attack / reduce_cost 改自己的实例数值。

const CardDatabaseScript := preload("res://scripts/core/card_database.gd")

var cards: Node = null
var p_hero: HeroData = null
var z_hero: HeroData = null


func suite_name() -> String:
	return "zone_passive"


func setup() -> void:
	cards = CardDatabaseScript.new()
	p_hero = HeroData.new()
	p_hero.hero_id = "test_p_hero"
	p_hero.english_name = "test_p_hero"
	p_hero.chinese_name = "测试 P 英雄"
	p_hero.faction = "p"
	z_hero = HeroData.new()
	z_hero.hero_id = "test_z_hero"
	z_hero.english_name = "test_z_hero"
	z_hero.chinese_name = "测试 Z 英雄"
	z_hero.faction = "z"


func teardown() -> void:
	if is_instance_valid(cards):
		cards.free()
	cards = null
	p_hero = null
	z_hero = null


func _make_card(card_id: String, ability: String, attack: int = 1, health: int = 3) -> CardData:
	var card := CardData.new()
	card.card_id = card_id
	card.card_namespace = "pvzh"
	card.english_name = card_id.get_slice(":", 1)
	card.chinese_name = card.english_name
	card.kind = "entity"
	card.cost = 3
	card.attack = attack
	card.health = health
	card.shield = 0
	card.card_class = "grow"
	card.rarity = "rare"
	card.keywords = []
	card.keyword_values = {}
	card.tribes = []
	card.deck_includable = true
	card.ability = ability
	card.ability_script = CardEffectScript.parse(ability)
	assert_false(
		card.ability_script.has_errors(),
		"测试卡能力应可解析：%s → %s" % [ability, card.ability_script.errors]
	)
	cards.cards[card_id] = card
	return card


func _deck(card_id: String, count: int) -> Array[String]:
	var ids: Array[String] = []
	for _index: int in range(count):
		ids.append(card_id)
	return ids


func _started_engine() -> BattleEngine:
	_make_card("pvzh:test_filler", "")
	var engine := BattleEngine.new(cards, 12345)
	engine.setup(
		"p",
		p_hero,
		_deck("pvzh:test_filler", 12),
		z_hero,
		_deck("pvzh:test_filler", 12),
		GameModeConfig.default_config(),
	)
	engine.confirm_mulligan("p")
	engine.confirm_mulligan("z")
	engine.phase = BattleEngine.PHASE_HAND
	engine.active_side = "p"
	return engine


## 芦荟队长式写法：在手上时，友方死亡 → 自己 +1 攻、-1 费。
const ALOE_HAND_ABILITY: String = """in_hand()
when ally_die(zone == 'hand'):
	gain_attack(1)
	reduce_cost(1)"""


func test_in_hand_passive_reacts_to_ally_death() -> void:
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_hand", ALOE_HAND_ABILITY, 2, 3)
	assert_true(aloe.ability_script.in_hand_scope, "in_hand() 应被识别为区域作用域")
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	assert_eq(instance.card_id, aloe.card_id)
	assert_eq(instance.attack_bonus, 0)
	assert_eq(instance.cost_delta, 0)

	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_ally", "", 1, 1), 0, BattleEngine.SLOT_NORMAL
	)
	engine.damage_handle(ally, 1)
	assert_false(ally.alive, "友方应已被击杀")
	assert_eq(instance.attack_bonus, 1, "手牌被动应在友方死亡时给自己 +1 攻")
	assert_eq(instance.cost_delta, -1, "手牌被动应在友方死亡时给自己 -1 费")


func test_in_deck_passive_reacts_to_ally_death() -> void:
	var engine: BattleEngine = _started_engine()
	var ability: String = """in_deck()
when ally_die(zone == 'deck'):
	gain_attack(2)"""
	var card: CardData = _make_card("pvzh:test_deck_passive", ability, 1, 2)
	engine.add_card_to_deck("p", card.card_id)
	var instance: BattleCardInstance = engine.players["p"].deck.back()
	assert_eq(instance.card_id, card.card_id)
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_ally_deck", "", 1, 1), 1, BattleEngine.SLOT_NORMAL
	)
	engine.damage_handle(ally, 1)
	assert_false(ally.alive)
	assert_eq(instance.attack_bonus, 2, "牌库被动应在友方死亡时给自己 +2 攻")


func test_in_hand_passive_ignores_enemy_death() -> void:
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_hand2", ALOE_HAND_ABILITY, 2, 3)
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	var enemy: BattleEntity = engine.summon_card(
		"z", _make_card("pvzh:test_enemy", "", 1, 1), 0, BattleEngine.SLOT_NORMAL
	)
	engine.damage_handle(enemy, 1)
	assert_false(enemy.alive)
	assert_eq(instance.attack_bonus, 0, "敌方死亡不应触发我方手牌的区域被动")
	assert_eq(instance.cost_delta, 0)


func test_in_hand_card_can_be_played_with_bonuses() -> void:
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_play", ALOE_HAND_ABILITY, 2, 3)
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_ally_play", "", 1, 1), 0, BattleEngine.SLOT_NORMAL
	)
	engine.damage_handle(ally, 1)
	assert_eq(instance.attack_bonus, 1)
	engine.players["p"].energy = 10
	var hand_index: int = engine._hand_index("p", instance)
	assert_true(hand_index >= 0, "手里应能找到这张牌")
	var result: Dictionary = engine.play_card("p", hand_index, {"column": 2, "slot": 0})
	assert_true(bool(result.get("ok", false)), "牌应能打出：%s" % result.get("message", ""))
	var played: BattleEntity = engine._entity_at(2, "p", BattleEngine.SLOT_NORMAL)
	assert_true(played != null, "应在第 3 列召唤出实体")
	if played != null:
		assert_eq(played.attack, 3, "手牌被动 +1 攻应在打出后保留")


# ----- 芦荟队长原版写法：hand_played + ally_attack_gained -----

const ALOE_REAL_ABILITY: String = """in_hand()
when hand_played:
	gain_attack(1)
when ally_attack_gained:
	buff_stats(self, 0, 1)"""


func test_in_hand_passive_counts_every_card_played() -> void:
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_real", ALOE_REAL_ABILITY, 2, 3)
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	assert_eq(instance.attack_bonus, 0)
	var spell: CardData = _make_card("pvzh:test_cheap_spell", "")
	spell.kind = "spell"
	spell.cost = 1
	engine.add_card_to_hand("p", spell.card_id)
	engine.players["p"].energy = 10
	var spell_index: int = engine._hand_index("p", engine.players["p"].hand.back())
	assert_true(bool(engine.play_card("p", spell_index, {}).get("ok", false)))
	assert_eq(instance.attack_bonus, 1, "打出任意手牌后手牌被动应 +1 攻")
	# 再打一张实体牌，应继续累加。
	var unit: CardData = _make_card("pvzh:test_cheap_unit", "", 1, 1)
	engine.add_card_to_hand("p", unit.card_id)
	var unit_index: int = engine._hand_index("p", engine.players["p"].hand.back())
	assert_true(bool(engine.play_card("p", unit_index, {"column": 3, "slot": 0}).get("ok", false)))
	assert_eq(instance.attack_bonus, 2, "两张牌打出后应累计 +2 攻")


func test_in_hand_passive_reacts_to_ally_attack_gained() -> void:
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_real2", ALOE_REAL_ABILITY, 2, 3)
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_ally_buff", "", 1, 3), 0, BattleEngine.SLOT_NORMAL
	)
	engine.buff_handle(ally, 1, 0)
	assert_eq(ally.attack, 2)
	assert_eq(instance.health_bonus, 1, "友方加攻时手牌被动应给自己 +1 生命")


# ----- 与真实 CSV 写法一致的校验 + 显示链路 + 战斗内死亡 -----

func test_legacy_aloe_text_parses_and_validates() -> void:
	# 与旧 cards.csv 里 aloe_captain 的 ability 列逐字一致（4 空格缩进）。
	var ability: String = "in_hand()\nwhen hand_played:\n    gain_attack(1)\nwhen ally_attack_gained:\n    buff_stats(self, 0, 1)"
	var script: CardEffectScript = CardEffectScript.parse(ability)
	assert_false(script.has_errors(), "旧卡文本应能解析：%s" % [script.errors])
	assert_true(script.in_hand_scope, "in_hand() 应被识别")
	assert_false(script.in_deck_scope)
	assert_true(script.has_event("hand_played"))
	assert_true(script.has_event("ally_attack_gained"))
	assert_eq(script.validate_for_kind("entity").size(), 0, "实体牌校验应通过")


func test_in_hand_bonus_shows_in_hand_display() -> void:
	var engine: BattleEngine = _started_engine()
	var ability: String = """in_hand()
when hand_played:
	gain_attack(1)
	reduce_cost(1)"""
	var aloe: CardData = _make_card("pvzh:test_aloe_display", ability, 2, 3)
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	var spell: CardData = _make_card("pvzh:test_cheap_spell2", "")
	spell.kind = "spell"
	spell.cost = 1
	engine.add_card_to_hand("p", spell.card_id)
	engine.players["p"].energy = 10
	var spell_index: int = engine._hand_index("p", engine.players["p"].hand.back())
	assert_true(bool(engine.play_card("p", spell_index, {}).get("ok", false)))
	assert_eq(instance.attack_bonus, 1)
	assert_eq(instance.cost_delta, -1)
	var aloe_index: int = engine._hand_index("p", instance)
	var display: CardData = engine.hand_card_display("p", aloe_index)
	assert_true(display != null)
	if display != null:
		assert_eq(display.attack, 3, "手牌显示的攻击力应含被动加成")
		assert_eq(display.cost, 2, "手牌显示的费用应含被动减费")


func test_in_hand_passive_triggers_on_combat_death() -> void:
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_combat", ALOE_HAND_ABILITY, 2, 3)
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	engine.summon_card(
		"p", _make_card("pvzh:test_combat_ally", "", 1, 1), 0, BattleEngine.SLOT_NORMAL
	)
	engine.summon_card(
		"z", _make_card("pvzh:test_combat_enemy", "", 5, 5), 0, BattleEngine.SLOT_NORMAL
	)
	engine.combat_step_mode = true
	engine.phase = BattleEngine.PHASE_SPELL
	engine.active_side = "z"
	engine.advance_phase()
	assert_eq(engine.phase, BattleEngine.PHASE_COMBAT)
	engine.resolve_next_combat_column()
	assert_eq(instance.attack_bonus, 1, "战斗阶段列结算造成的友方死亡也应触发手牌被动")


func test_zone_filter_matches_only_its_own_zone() -> void:
	# 手牌牌写 zone == 'hand' 时，牌库里的同名卡不应响应；反之同理。
	var engine: BattleEngine = _started_engine()
	var hand_card: CardData = _make_card("pvzh:test_zone_hand_only", ALOE_HAND_ABILITY, 2, 3)
	engine.add_card_to_hand("p", hand_card.card_id)
	var hand_instance: BattleCardInstance = engine.players["p"].hand.back()
	var deck_ability: String = """in_deck()
when ally_die(zone == 'hand'):
	gain_attack(5)"""
	var deck_card: CardData = _make_card("pvzh:test_zone_deck_wrong", deck_ability, 1, 2)
	engine.add_card_to_deck("p", deck_card.card_id)
	var deck_instance: BattleCardInstance = engine.players["p"].deck.back()
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_zone_ally", "", 1, 1), 0, BattleEngine.SLOT_NORMAL
	)
	engine.damage_handle(ally, 1)
	assert_eq(hand_instance.attack_bonus, 1, "手牌里的牌应响应 zone == 'hand'")
	assert_eq(deck_instance.attack_bonus, 0, "牌库里的牌不应响应 zone == 'hand'")


# ----- 编译包往返：区域作用域不能丢（游戏启动优先读 compiled pack） -----

func test_in_hand_scope_survives_program_roundtrip() -> void:
	var script: CardEffectScript = CardEffectScript.parse(ALOE_REAL_ABILITY)
	var restored: CardEffectScript = CardEffectScript.from_program(
		script.to_program(), script.errors
	)
	assert_true(restored.in_hand_scope, "to_program/from_program 往返后 in_hand() 作用域不应丢失")
	assert_true(restored.has_event("hand_played"))
	assert_true(restored.has_event("ally_attack_gained"))


func test_in_hand_scope_survives_card_pack_roundtrip() -> void:
	var card: CardData = _make_card("pvzh:test_aloe_pack", ALOE_REAL_ABILITY, 2, 3)
	var data: Dictionary = card.to_pack_dict()
	var restored: CardData = CardData.from_pack_dict(data, "pvzh")
	assert_true(restored.ability_script != null, "编译包应带出能力脚本")
	if restored.ability_script != null:
		assert_true(
			restored.ability_script.in_hand_scope,
			"编译包中的卡牌必须保留 in_hand() 作用域，否则读包时手牌被动会静默失效"
		)
		assert_true(restored.ability_script.has_event("hand_played"))


func test_ally_attack_gained_ignores_attack_loss() -> void:
	var engine: BattleEngine = _started_engine()
	var ability: String = """in_hand()
when ally_attack_gained:
	gain_attack(1)"""
	var card: CardData = _make_card("pvzh:test_attack_gained", ability, 1, 2)
	engine.add_card_to_hand("p", card.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_attack_ally", "", 3, 4), 0, BattleEngine.SLOT_NORMAL
	)
	engine.buff_handle(ally, -2, 0)
	assert_eq(ally.attack, 1, "友方应被减攻")
	assert_eq(instance.attack_bonus, 0, "攻击力下降不应触发 ally_attack_gained")
	engine.buff_handle(ally, 1, 0)
	assert_eq(ally.attack, 2)
	assert_eq(instance.attack_bonus, 1, "攻击力提升才触发 ally_attack_gained")


func test_aloe_captain_full_example() -> void:
	# 芦荟队长完整范例：2/3。
	# - 手里时，每打出一张牌 → 自己 +1 攻；
	# - 手里时，每次友方加攻 → 自己 +1 生命；
	# - 打出后这些加成折进实体（2/3 → 3/4）。
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_full", ALOE_REAL_ABILITY, 2, 3)
	engine.add_card_to_hand("p", aloe.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()

	# 1) 友方加攻 → 手牌 +1 生命
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_aloe_full_ally", "", 1, 2), 1, BattleEngine.SLOT_NORMAL
	)
	engine.buff_handle(ally, 1, 0)
	assert_eq(instance.health_bonus, 1, "友方加攻应给芦荟队长 +1 生命")

	# 2) 打出一张锦囊 → 手牌 +1 攻
	var spell: CardData = _make_card("pvzh:test_aloe_full_spell", "")
	spell.kind = "spell"
	spell.cost = 1
	engine.add_card_to_hand("p", spell.card_id)
	engine.players["p"].energy = 10
	var spell_index: int = engine._hand_index("p", engine.players["p"].hand.back())
	assert_true(bool(engine.play_card("p", spell_index, {}).get("ok", false)))
	assert_eq(instance.attack_bonus, 1, "打出一张牌应给芦荟队长 +1 攻")
	assert_eq(instance.health_bonus, 1)

	# 3) 打出芦荟队长本体 → 实体应是 3/4（第 5 列是水池，需要两栖，改放第 4 列）
	var aloe_index: int = engine._hand_index("p", instance)
	var result: Dictionary = engine.play_card("p", aloe_index, {"column": 3, "slot": 0})
	assert_true(bool(result.get("ok", false)), "芦荟队长应能打出：%s" % result.get("message", ""))
	var played: BattleEntity = engine._entity_at(3, "p", BattleEngine.SLOT_NORMAL)
	assert_true(played != null, "应在第 4 列召唤出实体")
	if played != null:
		assert_eq(played.attack, 3, "打出后攻击力应为 2+1")
		assert_eq(played.health, 4, "打出后生命应为 3+1")
		assert_eq(played.max_health, 4)


func test_in_deck_passive_reacts_to_turn_start() -> void:
	var engine: BattleEngine = _started_engine()
	var ability: String = """in_deck()
when turn_start:
	gain_attack(1)"""
	var card: CardData = _make_card("pvzh:test_deck_turn_start", ability, 1, 2)
	engine.add_card_to_deck("p", card.card_id)
	var instance: BattleCardInstance = engine.players["p"].deck.back()
	# 场上放一个友方实体，turn_start 才会按列派发（没有实体时也会走列，只是没有监听者）。
	engine.summon_card(
		"p", _make_card("pvzh:test_deck_turn_ally", "", 1, 2), 0, BattleEngine.SLOT_NORMAL
	)
	engine._resolve_turn_start()
	assert_eq(instance.attack_bonus, 1, "牌库被动应响应 turn_start")


func test_in_hand_passive_ignores_board_events_after_played() -> void:
	# 打出后变成场上实体：in_hand() 的 when 不再由 _fire_event 触发。
	var engine: BattleEngine = _started_engine()
	var aloe: CardData = _make_card("pvzh:test_aloe_onboard", ALOE_REAL_ABILITY, 2, 3)
	var entity: BattleEntity = engine.summon_card("p", aloe, 0, BattleEngine.SLOT_NORMAL)
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_onboard_ally", "", 1, 2), 1, BattleEngine.SLOT_NORMAL
	)
	engine.buff_handle(ally, 1, 0)
	assert_eq(ally.attack, 2)
	# 场上的芦荟实体不因“友方加攻”改变自身数值（它的 when 是区域作用域）。
	assert_eq(entity.attack, 2, "场上的 in_hand() 实体不应响应 ally_attack_gained")
	assert_eq(entity.health, 3)


func test_docs_example_with_side_filter() -> void:
	# §2.2 文档里的示例逐字：when ally_die(zone == 'hand' and side == 'ally')
	var engine: BattleEngine = _started_engine()
	var ability: String = """in_hand()
when ally_die(zone == 'hand' and side == 'ally'):
	gain_attack(1)
	reduce_cost(1)"""
	var card: CardData = _make_card("pvzh:test_docs_example", ability, 2, 3)
	engine.add_card_to_hand("p", card.card_id)
	var instance: BattleCardInstance = engine.players["p"].hand.back()
	var ally: BattleEntity = engine.summon_card(
		"p", _make_card("pvzh:test_docs_example_ally", "", 1, 1), 2, BattleEngine.SLOT_NORMAL
	)
	engine.damage_handle(ally, 1)
	assert_eq(instance.attack_bonus, 1, "文档示例应能触发（side 事实在区域里是 ally）")
	assert_eq(instance.cost_delta, -1)
