class_name QuizWindow
extends MenuDialog

signal answer_submitted(was_correct: bool)
## The quiz was closed - answered, aborted with ESC or with the close button
signal quiz_closed

@onready var close_button: Button = %CloseButton
@onready var question_label: Label = %QuestionLabel
@onready var hint_label: Label = %HintLabel
@onready var answer1_button: Button = %Answer1Button
@onready var answer2_button: Button = %Answer2Button
@onready var answer3_button: Button = %Answer3Button
@onready var explanation_label: Label = %ExplanationLabel
@onready var reward_label: Label = %RewardLabel
@onready var panel: PanelContainer = %Panel

var _current_question: QuizQuestion = null
var _answer_buttons: Array[Button] = []
## Button i shows answers[_answer_display_order[i]]: a fresh shuffle per question
## keeps the correct answer from always sitting on the same button, so kids
## cannot memorize button positions instead of reading the answers.
var _answer_display_order: Array[int] = []
var _current_category: String = ""
var _npc_manager: Node = null
var _quiz_manager: Node = null
## Wired by main.gd: the bar at the bottom the quiz keeps clear of
var _building_bar: BuildingPanel = null
var _used_second_chance: bool = false
var _is_closing: bool = false
## Gap between the quiz card and whatever is below it (the bar adds to it)
const BOTTOM_MARGIN: int = 24


func _ready() -> void:
	_npc_manager = get_node_or_null("/root/NPCManager")
	_quiz_manager = get_node_or_null("/root/QuizManager")

	# Register with NPCManager
	if _npc_manager:
		_npc_manager.quiz_window = self
	close_button.pressed.connect(_on_close_button_pressed)

	# Setup answer buttons
	_answer_buttons = [answer1_button, answer2_button, answer3_button]
	for i in range(_answer_buttons.size()):
		var btn := _answer_buttons[i]
		btn.pressed.connect(_on_answer_pressed.bind(i))

	visible = false


func open() -> void:
	open_with_category("")


## Open quiz with optional category filter (used by NPCs)
func open_with_category(category: String) -> void:
	_current_category = category
	_is_closing = false
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_set_build_cursor_blocking(true)
	_load_random_question()
	_keep_above_building_bar()
	AudioManager.play_sfx(AudioManager.SFX.PANEL_OPEN)
	_animate_panel_open()


## Centre the quiz in the free space of the screen: below the HUD chips at
## the top and above the building bar at the bottom, instead of letting it
## disappear behind either.
func _keep_above_building_bar() -> void:
	var safe: MarginContainer = get_node_or_null("%SafeArea") as MarginContainer
	if safe == null:
		return
	safe.add_theme_constant_override("margin_top", int(HUD.TOP_STRIP))
	var margin: int = BOTTOM_MARGIN
	if _building_bar:
		margin += int(ceil(_building_bar.occupied_height()))
	safe.add_theme_constant_override("margin_bottom", margin)
	_fit_panel()


## Wired by main.gd: the building bar at the bottom edge
func set_bottom_bar(bar: BuildingPanel) -> void:
	_building_bar = bar


func close() -> void:
	if _is_closing or not visible:
		return
	_is_closing = true
	AudioManager.play_sfx(AudioManager.SFX.PANEL_CLOSE)
	await _animate_panel_close()
	visible = false
	_current_category = ""
	_reset_button_colors()
	_set_build_cursor_blocking(false)
	_is_closing = false
	quiz_closed.emit()


## ESC closes the quiz. MenuDialog handles the key and consumes it, so
## main.gd does not open the pause menu on top.
func _on_escape() -> bool:
	close()
	return true


func _animate_panel_open() -> void:
	# scale around the centre of whatever size the panel currently has
	panel.pivot_offset = panel.size / 2.0
	panel.scale = Vector2(0.8, 0.8)
	panel.modulate.a = 0.0
	var tween := create_tween().set_parallel(true)
	tween.tween_property(panel, "scale", Vector2.ONE, 0.2).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)
	tween.tween_property(panel, "modulate:a", 1.0, 0.15)


func _animate_panel_close() -> void:
	var tween := create_tween().set_parallel(true)
	tween.tween_property(panel, "scale", Vector2(0.8, 0.8), 0.15).set_ease(Tween.EASE_IN)
	tween.tween_property(panel, "modulate:a", 0.0, 0.15)
	await tween.finished


func _set_build_cursor_blocking(blocking: bool) -> void:
	# Find BuildCursor in scene and block/unblock it
	var build_cursor := get_tree().get_first_node_in_group("build_cursor")
	if build_cursor and build_cursor.has_method("set_ui_blocking"):
		build_cursor.set_ui_blocking(blocking)


func _load_random_question() -> void:
	if _quiz_manager:
		_current_question = _quiz_manager.get_random_question(_current_category)
	else:
		_current_question = null

	if not _current_question:
		question_label.text = "Keine Fragen verfügbar!"
		_answer_display_order = []
		for btn in _answer_buttons:
			btn.visible = false
		return

	# Reset state for new question
	_used_second_chance = false
	hint_label.visible = false
	hint_label.text = ""
	explanation_label.visible = false
	explanation_label.text = ""
	reward_label.visible = false
	reward_label.text = ""

	# Display question
	question_label.text = _current_question.question

	# Display answers in a freshly shuffled order (see _answer_display_order)
	_answer_display_order = _make_answer_order(_current_question.answers.size())
	for i in range(_answer_buttons.size()):
		var btn := _answer_buttons[i]
		if i < _answer_display_order.size():
			btn.text = _current_question.answers[_answer_display_order[i]]
			btn.visible = true
			btn.disabled = false
		else:
			btn.visible = false

	_reset_button_colors()

	# Keyboard focus on the first answer so questions can be answered
	# with arrows + Enter immediately (deferred until visibility settles)
	_focus_first_answer.call_deferred()


## Build a shuffled display order for `count` answers so the correct answer
## does not always sit on the same button (see _answer_display_order).
func _make_answer_order(count: int) -> Array[int]:
	var order: Array[int] = []
	order.resize(count)
	for i: int in range(count):
		order[i] = i
	order.shuffle()
	return order


## Index of the button that currently displays the given answer index.
func _button_index_for_answer(answer_index: int) -> int:
	for i: int in range(_answer_display_order.size()):
		if _answer_display_order[i] == answer_index:
			return i
	return answer_index


## Give keyboard focus to the first selectable answer button.
## Falls back to the close button when no answers are available.
func _focus_first_answer() -> void:
	for btn in _answer_buttons:
		if btn.visible and not btn.disabled:
			btn.grab_focus()
			return
	close_button.grab_focus()


func _on_answer_pressed(button_index: int) -> void:
	if not _current_question:
		return

	# Buttons show the answers in a shuffled order: translate the pressed
	# button back into the question's own answer index.
	var answer_index: int = button_index
	if button_index >= 0 and button_index < _answer_display_order.size():
		answer_index = _answer_display_order[button_index]
	var is_correct: bool = _current_question.is_correct(answer_index)

	# Play sound
	AudioManager.play_sfx(AudioManager.SFX.BUTTON_CLICK)

	# Visual feedback with animations
	if is_correct:
		# Disable all buttons and highlight correct
		var correct_button: int = _button_index_for_answer(_current_question.correct_answer_index)
		for i in range(_answer_buttons.size()):
			_answer_buttons[i].disabled = true
			if i == correct_button:
				_animate_correct_button(_answer_buttons[i])
	else:
		# Animate wrong button
		_animate_wrong_button(_answer_buttons[button_index])

		# Show hint on first wrong answer if available
		if not _used_second_chance and _current_question.hint != "":
			_used_second_chance = true
			hint_label.text = "💡 " + _current_question.hint
			hint_label.visible = true

			# Second chance only for grade ≤ 4
			var grade: int = 0
			if ProfileManager and ProfileManager.current_profile:
				grade = ProfileManager.current_profile.grade_level
			if grade <= 4:
				# Disable only the wrong button, let player retry
				_answer_buttons[button_index].disabled = true
				_focus_first_answer()
				return

		# No second chance (or already used): disable all, highlight correct
		var correct_button: int = _button_index_for_answer(_current_question.correct_answer_index)
		for i in range(_answer_buttons.size()):
			_answer_buttons[i].disabled = true
			if i == correct_button:
				_animate_correct_button(_answer_buttons[i])

	# Show explanation if available
	if _current_question.explanation != "":
		explanation_label.text = _current_question.explanation
		explanation_label.visible = true

	# Show reward on correct answer
	if is_correct:
		_show_reward_label()

	# Emit question_answered signal for BuildingManager and AchievementManager
	if _quiz_manager and _current_question:
		_quiz_manager.question_answered.emit(_current_question, is_correct)
		_quiz_manager.record_answer(_current_category, is_correct)

	# Notify NPCManager (which notifies the NPC)
	if _npc_manager:
		_npc_manager.on_quiz_answer(is_correct)

	answer_submitted.emit(is_correct)

	# Auto-close after delay (longer when explanation shown)
	var delay := 2.5 if explanation_label.visible else 1.5
	await get_tree().create_timer(delay).timeout
	close()


func _show_reward_label() -> void:
	if not _current_question:
		return
	var earned: int = _current_question.get_reward()
	if ProfileManager and ProfileManager.current_profile:
		earned = ProfileManager.current_profile.calculate_points(
			_current_question.reward_points, _current_question.difficulty
		)
	reward_label.text = "+%d 📚" % earned
	reward_label.visible = true
	reward_label.scale = Vector2(0.5, 0.5)
	# Wait one frame for layout to update so size is valid for pivot calculation
	await get_tree().process_frame
	reward_label.pivot_offset = reward_label.size / 2.0
	var tween := create_tween()
	tween.tween_property(reward_label, "scale", Vector2.ONE, 0.3).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)


func _animate_correct_button(btn: Button) -> void:
	_mark_button(btn, &"PrimaryButton")
	var tween := create_tween()
	tween.tween_property(btn, "modulate", Color.GREEN, 0.2)
	tween.tween_property(btn, "scale", Vector2(1.1, 1.1), 0.1)
	tween.tween_property(btn, "scale", Vector2.ONE, 0.1)


func _animate_wrong_button(btn: Button) -> void:
	_mark_button(btn, &"DangerButton")
	var original_pos := btn.position.x
	var tween := create_tween()
	tween.tween_property(btn, "position:x", original_pos - 10, 0.05)
	tween.tween_property(btn, "position:x", original_pos + 10, 0.1)
	tween.tween_property(btn, "position:x", original_pos - 5, 0.05)
	tween.tween_property(btn, "position:x", original_pos, 0.05)


## Show a result with the theme: the correct answer becomes a green primary
## button, a wrong one a red danger button. They get disabled to block more
## clicks, so the disabled state has to keep the full colour.
func _mark_button(btn: Button, variation: StringName) -> void:
	btn.theme_type_variation = variation
	btn.add_theme_stylebox_override("disabled", btn.get_theme_stylebox("normal"))
	btn.add_theme_color_override("font_disabled_color", btn.get_theme_color("font_color"))


func _reset_button_colors() -> void:
	for btn in _answer_buttons:
		btn.theme_type_variation = &""
		btn.remove_theme_stylebox_override("disabled")
		btn.remove_theme_color_override("font_disabled_color")
		btn.disabled = false


func _on_close_button_pressed() -> void:
	close()
