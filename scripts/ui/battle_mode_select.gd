extends Control
## 对局模式选择：人机对战 / 局域网对战。
## 主界面「对战」按钮进入这里，再分流到 BattlePrep（人机）或 LanBattle（局域网）。

@onready var back_button: Button = %BackButton
@onready var ai_button: Button = %AiButton
@onready var lan_button: Button = %LanButton
@onready var status_label: Label = %StatusLabel


func _ready() -> void:
	back_button.pressed.connect(_on_back_pressed)
	ai_button.pressed.connect(_on_ai_pressed)
	lan_button.pressed.connect(_on_lan_pressed)
	_set_status("选择对战模式。")


func _on_ai_pressed() -> void:
	GameState.go_to_battle_prep()


func _on_lan_pressed() -> void:
	GameState.go_to_lan_battle()


func _on_back_pressed() -> void:
	GameState.go_to_main()


func _set_status(message: String, is_error: bool = false) -> void:
	status_label.text = message
	status_label.add_theme_color_override(
		"font_color",
		Color(0.941, 0.549, 0.549) if is_error else Color(0.749, 0.780, 0.859),
	)
