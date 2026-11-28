extends Resource
class_name NPCData

## NPC Data Resource
##
## Defines an NPC type with its quiz category and rewards.
## NPCs teach players through quizzes - each NPC specializes in a category.

enum ShapeType {CAPSULE, CYLINDER, BOX, SPHERE}

## Unique identifier for this NPC type
@export var id: String = ""

## Display name shown to player
@export var display_name: String = "Lehrer"

## Quiz category this NPC asks questions from (e.g., "math", "science", "geography")
@export var category: String = ""

## Education points rewarded for correct answer
@export var reward_points: int = 10

## Visual color for the NPC mesh
@export var color: Color = Color.CORNFLOWER_BLUE

## Shape type for the NPC mesh
@export var shape_type: ShapeType = ShapeType.CAPSULE

## Emoji displayed above the NPC
@export var emoji: String = "👨‍🏫"

## Optional: Icon or sprite for UI
@export var icon: Texture2D

## Description shown in tooltip
@export var description: String = "Ein freundlicher Lehrer."

## Indefinite article for the display name ("Ein"/"Eine"), so a move-in
## message can say "Eine Feuerwehrfrau zieht ein!". Empty = no article.
@export var article: String = ""

## Whether this NPC can make a campfire during night
@export var can_make_fire: bool = false


## Get a formatted reward string
func get_reward_text() -> String:
	return "+%d 📚" % reward_points


## "🚓 Ein Polizist zieht ein!" - said when a building's resident moves in
func get_move_in_text() -> String:
	if article.is_empty():
		return "%s %s zieht ein!" % [emoji, display_name]
	return "%s %s %s zieht ein!" % [emoji, article, display_name]


## Get category display name (German)
func get_category_display_name() -> String:
	match category:
		"math":
			return "Mathematik"
		"science":
			return "Naturwissenschaft"
		"geography":
			return "Geografie"
		"history":
			return "Geschichte"
		"language":
			return "Sprache"
		"music":
			return "Musik"
		"art":
			return "Kunst"
		"sport":
			return "Sport"
		"police":
			return "Polizei"
		"fire":
			return "Feuerwehr"
		"health":
			return "Gesundheit"
		"everyday":
			return "Alltag"
		_:
			return category.capitalize()
