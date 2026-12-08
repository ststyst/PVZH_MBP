@tool
extends McpTestSuite
## 战斗盘朝向测试：玩家是 z 时整盘镜像，显示行号 / 层级要跟着换。suite = "board_orientation"。

const BattleScreenScript := preload("res://scripts/ui/battle_screen.gd")
const SLOT_NORMAL: int = 0
const SLOT_TEAM: int = 1


func suite_name() -> String:
	return "board_orientation"


func test_default_row_order() -> void:
	assert_eq(
		str(BattleScreenScript.board_row_order(false)),
		'["EnvLabel", "ZTeamButton", "ZNormalButton", "PNormalButton", "PTeamButton"]',
		"玩家是 p 时：z 在上、p 在下"
	)


func test_flipped_row_order_is_mirrored() -> void:
	assert_eq(
		str(BattleScreenScript.board_row_order(true)),
		'["EnvLabel", "PTeamButton", "PNormalButton", "ZNormalButton", "ZTeamButton"]',
		"玩家是 z 时：p 在上、z 在下"
	)
	var normal_order: Array = BattleScreenScript.board_row_order(false)
	var flipped_order: Array = BattleScreenScript.board_row_order(true)
	assert_eq(flipped_order[0], normal_order[0], "EnvLabel 固定在列顶部")
	assert_eq(
		str(flipped_order.slice(1)),
		str(_reversed(normal_order.slice(1))),
		"除 EnvLabel 外的四行整体上下翻转"
	)


func _reversed(items: Array) -> Array:
	var swapped: Array = []
	for index: int in range(items.size() - 1, -1, -1):
		swapped.append(items[index])
	return swapped


func test_row_index_default_and_flipped() -> void:
	# 默认（玩家 p）：上方 z（组队 0 < 普通 1），下方 p（普通 2 < 组队 3）。
	assert_eq(BattleScreenScript.board_row_index("z", SLOT_TEAM, false), 0)
	assert_eq(BattleScreenScript.board_row_index("z", SLOT_NORMAL, false), 1)
	assert_eq(BattleScreenScript.board_row_index("p", SLOT_NORMAL, false), 2)
	assert_eq(BattleScreenScript.board_row_index("p", SLOT_TEAM, false), 3)
	# 镜像（玩家 z）：上方 p（组队 0 < 普通 1），下方 z（普通 2 < 组队 3）。
	assert_eq(BattleScreenScript.board_row_index("p", SLOT_TEAM, true), 0)
	assert_eq(BattleScreenScript.board_row_index("p", SLOT_NORMAL, true), 1)
	assert_eq(BattleScreenScript.board_row_index("z", SLOT_NORMAL, true), 2)
	assert_eq(BattleScreenScript.board_row_index("z", SLOT_TEAM, true), 3)


func test_z_index_increases_downward_after_flip() -> void:
	# 越靠下的行 z_index 越大（保证遮挡正确），镜像后依然成立。
	var column: int = 2
	for flipped: bool in [false, true]:
		var player_team_index: int = column * 4 + BattleScreenScript.board_row_index(
			"z" if flipped else "p", SLOT_TEAM, flipped
		) + 1
		var enemy_team_index: int = column * 4 + BattleScreenScript.board_row_index(
			"p" if flipped else "z", SLOT_TEAM, flipped
		) + 1
		assert_true(
			player_team_index > enemy_team_index,
			"玩家最外行应在下方、层级更高（flipped=%s）" % flipped
		)
