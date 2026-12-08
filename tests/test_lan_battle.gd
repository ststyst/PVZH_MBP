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

func test_parse_address_forms() -> void:
	var full: Dictionary = LanBattleScript.parse_address("192.168.1.10:45800")
	assert_eq(str(full.get("ip", "")), "192.168.1.10")
	assert_eq(int(full.get("port", 0)), 45800)
	assert_eq(str(full.get("password", "")), "")
	var no_port: Dictionary = LanBattleScript.parse_address("10.0.0.5")
	assert_eq(str(no_port.get("ip", "")), "10.0.0.5")
	assert_eq(int(no_port.get("port", 0)), LanBattleScript.BATTLE_PORT_BASE)
	var with_password: Dictionary = LanBattleScript.parse_address("1.2.3.4:7001#mypw")
	assert_eq(str(with_password.get("ip", "")), "1.2.3.4")
	assert_eq(int(with_password.get("port", 0)), 7001)
	assert_eq(str(with_password.get("password", "")), "mypw")
	assert_eq(LanBattleScript.parse_address("").size(), 0)
	assert_eq(LanBattleScript.parse_address("   ").size(), 0)


func test_password_locked_and_manual_peers_not_one_click() -> void:
	var lan: Node = LanBattleScript.new()
	lan.set("_profile", {"faction": "p", "allow_same": true})
	assert_false(
		lan.call("can_challenge", {"faction": "p", "allow_same": true, "password_locked": true}),
		"设了口令的房间不能一键挑战（要走手动连接）"
	)
	assert_false(
		lan.call("can_challenge", {"faction": "z", "allow_same": false, "manual": true}),
		"手动连接目标不出现在列表挑战里"
	)
	assert_false(lan.call("can_challenge", {"faction": "p", "allow_same": true, "manual": true}), "手动目标同样不参与")
	lan.free()
func test_describe_digest_diff_points_at_first_difference() -> void:
	var same: String = LanBattleScript.describe_digest_diff("1/hand/z/|p:20:1:0", "1/hand/z/|p:20:1:0")
	assert_true(same.begins_with("内容一致"), "一致时应报内容一致：%s" % same)
	var diff: String = LanBattleScript.describe_digest_diff("1/hand/z/|p:20:1:0", "1/hand/z/|p:20:0:0")
	assert_true(diff.contains("第 1 段"), "应指出第一个不同的片段：%s" % diff)
	assert_true(diff.contains("p:20:1:0") and diff.contains("p:20:0:0"), "应带出两边的值：%s" % diff)


func test_commands_before_attach_are_queued() -> void:
	var lan: Node = LanBattleScript.new()
	lan.set("_mode", 3)
	lan.call("_handle_remote_command", {"t": "cmd", "seq": 1, "action": "end_phase", "payload": {}})
	assert_eq(int(lan.get("_applied_actions")), 0, "没挂上战斗界面时不能计数（否则双端错位）")
	assert_eq((lan.get("_pending_commands") as Array).size(), 1, "命令应排队等待")
	lan.call("attach_battle")
	assert_eq(int(lan.get("_applied_actions")), 1, "挂上后应补执行排队的命令")
	assert_eq((lan.get("_pending_commands") as Array).size(), 0, "队列应清空")
	lan.free()


func test_duplicate_commands_are_ignored() -> void:
	var lan: Node = LanBattleScript.new()
	lan.set("_mode", 3)
	lan.call("attach_battle")
	lan.call("_handle_remote_command", {"t": "cmd", "seq": 1, "action": "end_phase", "payload": {}})
	lan.call("_handle_remote_command", {"t": "cmd", "seq": 1, "action": "end_phase", "payload": {}})
	assert_eq(int(lan.get("_applied_actions")), 1, "重复命令不应重复计数")
	lan.call("_handle_remote_command", {"t": "cmd", "seq": 3, "action": "end_phase", "payload": {}})
	assert_eq(int(lan.get("_applied_actions")), 3, "跳号命令接受并把计数对齐到对方")
	lan.free()
func test_fingerprint_mismatch_detection() -> void:
	var mine: String = "proto=1|cards=76:11|heroes=5:22|mode=33|server=44"
	assert_eq(LanBattleScript.fingerprint_mismatch(mine, mine), "", "完全一致时没有差异")
	assert_true(
		LanBattleScript.fingerprint_mismatch(mine, "").contains("过旧"),
		"对方没有指纹时应提示客户端过旧"
	)
	var card_diff: String = "proto=1|cards=76:99|heroes=5:22|mode=33|server=44"
	assert_eq(LanBattleScript.fingerprint_mismatch(mine, card_diff), "卡表", "卡表不同应只报卡表")
	var multi: String = "proto=1|cards=76:99|heroes=5:22|mode=77|server=44"
	assert_eq(
		LanBattleScript.fingerprint_mismatch(mine, multi), "卡表、玩法配置",
		"多项不同应按顺序列出"
	)


func test_build_fingerprint_is_stable_without_tree() -> void:
	var lan: Node = LanBattleScript.new()
	var first: String = lan.call("build_fingerprint")
	var second: String = lan.call("build_fingerprint")
	assert_true(first.begins_with("proto="), "指纹应以协议版本开头：%s" % first)
	assert_eq(first, second, "同一实例两次构建应一致")
	assert_true(first.contains("cards="), "应包含卡表段：%s" % first)
	lan.free()
func test_match_log_writes_file() -> void:
	var dir_path: String = "user://test_lan_logs"
	var lan: Node = LanBattleScript.new()
	lan.set("_mode", 3)
	lan.call("start_match_log", "unit", dir_path)
	var log_path: String = str(lan.call("get_match_log_path"))
	assert_true(log_path.begins_with(dir_path), "日志应写到指定目录：%s" % log_path)
	lan.call("append_match_log", "hello 同步测试")
	lan.call("end_match_log")
	assert_true(FileAccess.file_exists(log_path), "日志文件应存在：%s" % log_path)
	var text: String = FileAccess.get_file_as_string(log_path)
	assert_true(text.contains("联机对局开始"), "应写入日志头")
	assert_true(text.contains("hello 同步测试"), "应写入追加内容")
	lan.free()
	DirAccess.remove_absolute(log_path)
	DirAccess.remove_absolute(dir_path)