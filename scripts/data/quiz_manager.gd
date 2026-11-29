extends Node

## Quiz Manager
##
## Manages loading, filtering, and serving quiz questions.
## Singleton pattern - add to Autoloads as "QuizManager".

signal question_answered(question: QuizQuestion, was_correct: bool)
signal quiz_completed(total_correct: int, total_questions: int)

## All loaded questions
var _questions: Array[QuizQuestion] = []

## Stats tracking
var total_questions_answered: int = 0
var total_correct_answers: int = 0
var questions_by_category: Dictionary = {} # category -> {answered: int, correct: int}

## Current quiz session
var _current_session: Array[QuizQuestion] = []
var _session_index: int = 0
var _session_correct: int = 0


func _ready() -> void:
	_load_questions()


## Load all quiz questions from resources
func _load_questions() -> void:
	var questions_path := "res://data/questions/"
	var dir := DirAccess.open(questions_path)

	if not dir:
		push_warning("QuizManager: Questions directory not found at %s" % questions_path)
		return

	dir.list_dir_begin()
	var file_name := dir.get_next()

	while file_name != "":
		if file_name.ends_with(".tres") or file_name.ends_with(".res") or file_name.ends_with(".tres.remap") or file_name.ends_with(".res.remap"):
			var resource := load(questions_path + file_name.trim_suffix(".remap"))
			if resource is QuizQuestion:
				_questions.append(resource)
		file_name = dir.get_next()

	dir.list_dir_end()


## Country the questions must fit: the one of the current profile. The
## country is a fact about the player (the police is 117 in Switzerland,
## 110 in Germany), so it applies to every question, the random quiz and
## the named topic of an NPC alike. Without a ProfileManager only the
## universal questions remain.
func _profile_country() -> String:
	var profile_mgr: Node = get_node_or_null("/root/ProfileManager")
	if profile_mgr and profile_mgr.has_method("get_country"):
		return profile_mgr.get_country()
	return ""


## Get questions filtered by category, difficulty and the profile's country
## (a question with an empty country is valid everywhere)
func get_questions(category: String = "", min_difficulty: int = 1, max_difficulty: int = 5) -> Array[QuizQuestion]:
	var filtered: Array[QuizQuestion] = []
	var country: String = _profile_country()

	for q in _questions:
		if category != "" and q.category != category:
			continue
		if q.difficulty < min_difficulty or q.difficulty > max_difficulty:
			continue
		if not q.matches_country(country):
			continue
		filtered.append(q)

	return filtered


## Get a random question matching criteria.
## use_profile keeps the question inside the player's grade level (allowed
## difficulties) and, for the random quiz only, inside the subjects picked
## in the profile. A named category is the topic of an NPC or building the
## player walked up to on purpose (the officer at the police station asks
## police questions), so it is served whatever subjects are picked: before,
## every teacher outside the four school subjects (music, art, language)
## and every resident role only said "Keine Fragen verfügbar!".
## The country filter is independent of use_profile: a child in Switzerland
## must never be told the 110 is their police number. If the country has no
## questions of its own (Austria), the universal ones are served; questions
## of another country are never used to fill the pool.
func get_random_question(category: String = "", max_difficulty: int = 5, use_profile: bool = true) -> QuizQuestion:
	var allowed_difficulties: Array = [1, 2, 3]
	var enabled_categories: Array = []
	var country: String = _profile_country()

	# Get allowed difficulties and categories from profile
	if use_profile:
		var profile_mgr: Node = get_node_or_null("/root/ProfileManager")
		if profile_mgr:
			if profile_mgr.has_method("get_allowed_difficulties"):
				allowed_difficulties = profile_mgr.get_allowed_difficulties()
			if profile_mgr.has_method("get_enabled_categories"):
				enabled_categories = profile_mgr.get_enabled_categories()

	# The subject filter narrows the random quiz ("any" question); a named
	# topic is always served
	if category != "":
		enabled_categories = []

	# Filter questions by allowed difficulties, categories and country
	var pool: Array[QuizQuestion] = _matching(
		category, enabled_categories, allowed_difficulties, max_difficulty, country
	)

	# Fallback: if no questions found, try all difficulties but keep the
	# category, subject and country filter
	if pool.is_empty():
		pool = _matching(category, enabled_categories, [1, 2, 3, 4, 5], 5, country)

	if pool.is_empty():
		return null
	return pool[randi() % pool.size()]


## Questions of the category (empty = any) that are enabled for the
## subjects, inside the difficulties and the country (empty = universal only)
func _matching(
	category: String,
	enabled_categories: Array,
	difficulties: Array,
	max_difficulty: int,
	country: String
) -> Array[QuizQuestion]:
	var pool: Array[QuizQuestion] = []
	for q in _questions:
		# Check category filter
		if category != "" and q.category != category:
			continue
		# Check if category is enabled (if profile filtering active)
		if enabled_categories.size() > 0 and q.category not in enabled_categories:
			continue
		if q.difficulty > max_difficulty:
			continue
		if not (q.difficulty in difficulties):
			continue
		if not q.matches_country(country):
			continue
		pool.append(q)
	return pool


## Start a new quiz session with N questions
func start_session(count: int, category: String = "", max_difficulty: int = 5) -> void:
	var pool := get_questions(category, 1, max_difficulty)
	pool.shuffle()

	_current_session.clear()
	_session_index = 0
	_session_correct = 0

	for i in range(mini(count, pool.size())):
		_current_session.append(pool[i])


## Get the current question in the session
func get_current_question() -> QuizQuestion:
	if _session_index < _current_session.size():
		return _current_session[_session_index]
	return null


## Submit an answer for the current question
func submit_answer(answer_index: int) -> bool:
	var question := get_current_question()
	if not question:
		return false

	var correct := question.is_correct(answer_index)
	if correct:
		_session_correct += 1

	question_answered.emit(question, correct)
	_session_index += 1

	# Check if session is complete
	if _session_index >= _current_session.size():
		quiz_completed.emit(_session_correct, _current_session.size())

	return correct


## Check if there are more questions in the session
func has_next_question() -> bool:
	return _session_index < _current_session.size()


## Get session progress as percentage (0.0 - 1.0)
func get_session_progress() -> float:
	if _current_session.is_empty():
		return 0.0
	return float(_session_index) / float(_current_session.size())


## Record a standalone answer (used by NPC quiz flow)
func record_answer(category: String, was_correct: bool) -> void:
	total_questions_answered += 1
	if was_correct:
		total_correct_answers += 1

	# Update category stats
	if not questions_by_category.has(category):
		questions_by_category[category] = {"answered": 0, "correct": 0}

	questions_by_category[category]["answered"] += 1
	if was_correct:
		questions_by_category[category]["correct"] += 1


## Get number of correct answers in a category
func get_correct_in_category(category: String) -> int:
	if questions_by_category.has(category):
		return questions_by_category[category]["correct"]
	return 0


## Get total answered in a category
func get_answered_in_category(category: String) -> int:
	if questions_by_category.has(category):
		return questions_by_category[category]["answered"]
	return 0
