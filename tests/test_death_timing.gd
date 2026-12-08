@tool
extends McpTestSuite
## 死亡判定时机测试。suite = "death_timing"。
##
## 规则（2026-12-08）：
## - 战斗阶段内“每一列实体互击”保持原机制：整列第一轮攻击都发生后再统一结算死亡；
## - 其它任何时候（其它回合阶段、战斗阶段开始/结束、能力结算中），实体满足死亡条件
##   （受伤 / 消灭 / 生命值或生命上限减益）时，在相关事件结算完就立刻判定死亡。
##
## 本套件只用手工构造的卡牌，不依赖官方卡表，避免换卡表后连带失效。

const CardDatabaseScript := preload("res://scripts/core/card_database.gd")

var cards: Node = null
var p_hero: HeroData = null
var z_hero: HeroData = null


func suite_name() -> String:
	return "death_timing"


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


func _make_card(
	card_id: String,
	attack: int,
	health: int,
	ability: String = "",
	keywords: Array = [],
) -> CardData:
	var card := CardData.new()
	card.card_id = card_id
	card.card_namespace = "pvzh"
	card.english_name = card_id.get_slice(":", 1)
	card.chinese_name = card.english_name
	card.kind = "entity"
	card.cost = 1
	card.attack = attack
	card.health = health
	card.shield = 0
	card.card_class = "grow"
	card.rarity = "rare"
	var keyword_ids: Array[String] = []
	for keyword: Variant in keywords:
		keyword_ids.append(str(keyword))
	card.keywords = keyword_ids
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


func _new_engine() -> BattleEngine:
	_make_card("pvzh:test_filler", 0, 1)
	var engine := BattleEngine.new(cards, 12345)
	engine.setup(
		"p",
		p_hero,
		_deck("pvzh:test_filler", 12),
		z_hero,
		_deck("pvzh:test_filler", 12),
		GameModeConfig.default_config(),
	)
	return engine


func _started_engine() -> BattleEngine:
	var engine: BattleEngine = _new_engine()
	engine.confirm_mulligan("p")
	engine.confirm_mulligan("z")
	engine.phase = BattleEngine.PHASE_HAND
	engine.active_side = "p"
	return engine


func _set_hand(engine: BattleEngine, side: String, ids: Array) -> void:
	var state: BattlePlayerState = engine.players[side]
	state.hand.clear()
	for card_id: Variant in ids:
		engine.add_card_to_hand(side, str(card_id))


# ----- 其它回合阶段：伤害 / 消灭 / 减益立刻死亡 -----

func test_damage_kills_immediately_in_hand_phase() -> void:
	var engine: BattleEngine = _started_engine()
	var card: CardData = _make_card("pvzh:test_hurt", 1, 3)
	var entity: BattleEntity = engine.summon_card("p", card, 0, BattleEngine.SLOT_NORMAL)
	assert_true(entity.alive, "初始应存活")
	engine.damage_handle(entity, 3)
	assert_eq(entity.health, 0)
	assert_false(entity.alive, "生命降到 0 后应在伤害事件结算完立刻死亡")
	assert_false(engine.entities.has(entity), "死亡实体应立刻离开棋盘")
	assert_eq(engine.alive_entities(0, "p").size(), 0, "该列不应再统计到已死亡实体")


func test_destroy_removes_entity_immediately() -> void:
	var engine: BattleEngine = _started_engine()
	var card: CardData = _make_card("pvzh:test_destroyed", 2, 5)
	var entity: BattleEntity = engine.summon_card("z", card, 1, BattleEngine.SLOT_NORMAL)
	assert_true(entity.alive)
	engine.destroy_handle(entity)
	assert_false(entity.alive, "消灭应在结算完立刻判定死亡")
	assert_false(engine.entities.has(entity), "被消灭的实体应立刻离开棋盘")


func test_health_debuff_kills_immediately() -> void:
	var engine: BattleEngine = _started_engine()
	var card: CardData = _make_card("pvzh:test_debuffed", 1, 4)
	var entity: BattleEntity = engine.summon_card("p", card, 2, BattleEngine.SLOT_NORMAL)
	engine.buff_handle(entity, 0, -4)
	assert_eq(entity.max_health, 0)
	assert_false(entity.alive, "生命值减益到 0 应立刻判定死亡")
	assert_false(engine.entities.has(entity))


func test_max_health_debuff_kills_immediately() -> void:
	var engine: BattleEngine = _started_engine()
	var card: CardData = _make_card("pvzh:test_max_debuffed", 1, 3)
	var entity: BattleEntity = engine.summon_card("z", card, 3, BattleEngine.SLOT_NORMAL)
	engine.change_max_health_handle(entity, -3)
	assert_eq(entity.max_health, 0)
	assert_false(entity.alive, "生命上限减益到 0 应立刻判定死亡")
	assert_false(engine.entities.has(entity))


func test_chained_death_from_damaged_event_is_immediate() -> void:
	var engine: BattleEngine = _started_engine()
	var avenger_card: CardData = _make_card(
		"pvzh:test_avenger", 1, 5, "when damaged: deal_damage(enemy_entities, 99)"
	)
	var attacker_card: CardData = _make_card("pvzh:test_avenger_victim", 1, 3)
	var avenger: BattleEntity = engine.summon_card("z", avenger_card, 0, BattleEngine.SLOT_NORMAL)
	var attacker: BattleEntity = engine.summon_card("p", attacker_card, 0, BattleEngine.SLOT_NORMAL)
	engine.damage_handle(avenger, 1)
	assert_true(avenger.alive, "受伤方应存活")
	assert_eq(avenger.health, 4)
	assert_false(attacker.alive, "受伤事件里被打死的实体应立刻判定死亡")
	assert_false(engine.entities.has(attacker))


func test_spell_destroys_target_before_card_finishes() -> void:
	var engine: BattleEngine = _started_engine()
	var spell: CardData = _make_card(
		"pvzh:test_kill_spell",
		0, 0,
		"choose(1, 'enemy_entities')\ndestroy(chosen)",
	)
	spell.kind = "spell"
	spell.cost = 1
	var victim_card: CardData = _make_card("pvzh:test_kill_spell_victim", 1, 4)
	var victim: BattleEntity = engine.summon_card("z", victim_card, 0, BattleEngine.SLOT_NORMAL)
	_set_hand(engine, "p", [spell.card_id])
	engine.players["p"].energy = 10
	engine.phase = BattleEngine.PHASE_SPELL
	engine.active_side = "p"
	var result: Dictionary = engine.play_card("p", 0, {"handles": [victim]})
	assert_true(bool(result.get("ok", false)), "锦囊应能打出：%s" % result.get("message", ""))
	assert_false(victim.alive)
	assert_false(engine.entities.has(victim))


# ----- 战斗阶段：列内互击保持“先都出手、再统一结算死亡” -----

func test_combat_column_still_batches_deaths() -> void:
	var engine: BattleEngine = _started_engine()
	engine.combat_step_mode = true
	var p_card: CardData = _make_card("pvzh:test_batch_p", 2, 1)
	var z_card: CardData = _make_card("pvzh:test_batch_z", 2, 1)
	var p_entity: BattleEntity = engine.summon_card("p", p_card, 0, BattleEngine.SLOT_NORMAL)
	var z_entity: BattleEntity = engine.summon_card("z", z_card, 0, BattleEngine.SLOT_NORMAL)
	engine.phase = BattleEngine.PHASE_SPELL
	engine.active_side = "z"
	engine.advance_phase()
	assert_eq(engine.phase, BattleEngine.PHASE_COMBAT)
	assert_true(engine.has_pending_combat_columns())
	assert_eq(engine.resolve_next_combat_column(), 0)
	# z 先出手打死 p；列结算保持了“先全部出手再统一死亡”，所以 p 仍能反击打死 z。
	assert_false(p_entity.alive, "被打死的实体仍应在第一轮出手")
	assert_false(z_entity.alive, "同列互击应互相打死（死亡判定仍按列统一结算）")
	assert_false(engine.entities.has(p_entity))
	assert_false(engine.entities.has(z_entity))


func test_combat_phase_start_damage_kills_immediately() -> void:
	var engine: BattleEngine = _started_engine()
	engine.combat_step_mode = true
	var suicide_card: CardData = _make_card(
		"pvzh:test_phase_suicide", 3, 5, "when combat_phase_start: deal_damage(self, 99)"
	)
	var entity: BattleEntity = engine.summon_card("z", suicide_card, 0, BattleEngine.SLOT_NORMAL)
	engine.phase = BattleEngine.PHASE_SPELL
	engine.active_side = "z"
	engine.advance_phase()
	assert_eq(engine.phase, BattleEngine.PHASE_COMBAT)
	assert_false(entity.alive, "战斗阶段开始的伤害应在该事件结算完立刻判定死亡")
	assert_false(engine.entities.has(entity), "不应等到列结算才移除")
