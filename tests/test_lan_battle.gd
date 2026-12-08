@tool
extends McpTestSuite
## 局域网大厅规则测试（不建连接，只测纯逻辑）：分边规则 + 允许挑战判定。suite = "lan_battle"。

const LanBattleScript := preload("res://scripts/core/lan_battle.gd")


func suite_name() -> String:
	return "lan_battle"


func test_resolve_sides_cross_faction() -> void:
	var pz: Dictionary = LanBattleScript.resolve_sides("p", "z", 12345)
	assert_eq(str(pz.get("host_side", "")), "p", "不同阵营时各自用自己的阵营")
	assert_eq(str(pz.get("challenger_side", "")), "z")
	var zp: Dictionary = LanBattleScript.resolve_sides("z", "p", 12345)
	assert_eq(str(zp.get("host_side", "")), "z")
	assert_eq(str(zp.get("challenger_side", "")), "p")


func test_resolve_sides_same_faction_splits_randomly() -> void:
	var host_p: int = 0
	var host_z: int = 0
	for seed_value: int in range(40):
		var sides: Dictionary = LanBattleScript.resolve_sides("p", "p", seed_value)
		var host: String = str(sides.get("host_side", ""))
		var challenger: String = str(sides.get("challenger_side", ""))
		assert_true(host == "p" or host == "z", "分边只能是 p/z")
		assert_true(host != challenger, "双方阵营必须不同")
		if host == "p":
			host_p += 1
		else:
			host_z += 1
	assert_true(host_p > 0 and host_z > 0, "同阵营对战应随机决定谁拿 p（两种都出现过）")


func test_resolve_sides_rejects_unknown_faction() -> void:
	assert_eq(LanBattleScript.resolve_sides("x", "p", 1).size(), 0)
	assert_eq(LanBattleScript.resolve_sides("p", "", 1).size(), 0)
	assert_eq(LanBattleScript.resolve_sides("", "", 1).size(), 0)


func test_can_challenge_rules() -> void:
	var lan: Node = LanBattleScript.new()
	lan.set("_profile", {"faction": "p", "allow_same": false})
	assert_true(lan.call("can_challenge", {"faction": "z", "allow_same": false}), "不同阵营随时可挑战")
	assert_false(lan.call("can_challenge", {"faction": "p", "allow_same": false}), "同阵营：对方没开就不行")
	assert_false(lan.call("can_challenge", {}), "空对手不可挑战")
	lan.set("_profile", {"faction": "p", "allow_same": true})
	assert_false(lan.call("can_challenge", {"faction": "p", "allow_same": false}), "我开了、对方没开：不行")
	assert_true(lan.call("can_challenge", {"faction": "p", "allow_same": true}), "双方都开：可以")
	assert_true(lan.call("can_challenge", {"faction": "z", "allow_same": false}), "不同阵营不受开关影响")
	lan.free()
