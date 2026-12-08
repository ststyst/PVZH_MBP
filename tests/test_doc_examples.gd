@tool
extends McpTestSuite
## 文档示例回归：`docs/EffectDsl.md` 里所有 ```text 代码块都必须能被 DSL 解析器解析。
## suite = "doc_examples"。
##
## 约定（见 §14.3）：
## - ```text   = DSL 片段，必须 0 解析错误；
## - ```filter = 卡牌/词缀筛选表达式，这里不检查；
## - ```csv    = 数据文件片段。

const DOC_PATH: String = "res://docs/EffectDsl.md"


func suite_name() -> String:
	return "doc_examples"


func _collect_text_blocks(path: String) -> Array[Dictionary]:
	var blocks: Array[Dictionary] = []
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return blocks
	var lines: PackedStringArray = file.get_as_text().split("\n")
	file = null
	var body: PackedStringArray = PackedStringArray()
	var in_block: bool = false
	var start_line: int = 0
	var lang: String = ""
	for index: int in range(lines.size()):
		var line: String = lines[index]
		var stripped: String = line.strip_edges()
		if not in_block:
			if stripped.begins_with("```"):
				in_block = true
				lang = stripped.substr(3).strip_edges()
				body = PackedStringArray()
				start_line = index + 1
			continue
		if stripped == "```":
			in_block = false
			if lang == "text" or lang.is_empty():
				blocks.append({"line": start_line, "body": "\n".join(body)})
			continue
		body.append(line)
	return blocks


func test_effectdsl_text_blocks_parse() -> void:
	var blocks: Array[Dictionary] = _collect_text_blocks(DOC_PATH)
	assert_true(blocks.size() >= 20, "EffectDsl.md 应至少有 20 个 ```text 示例块，实际 %d 个" % blocks.size())
	var failures: Array[String] = []
	for block: Dictionary in blocks:
		var script: CardEffectScript = CardEffectScript.parse(str(block.get("body", "")))
		if script.has_errors():
			failures.append("第 %d 行：%s" % [int(block.get("line", 0)), str(script.errors)])
	assert_true(
		failures.is_empty(),
		"EffectDsl.md 存在解析失败的 ```text 示例（共 %d 个）：\n%s" % [failures.size(), "\n".join(failures)]
	)
	assert_eq(failures.size(), 0)
