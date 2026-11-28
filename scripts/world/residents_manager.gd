class_name ResidentsManager
extends Node3D

## Building residents
##
## Every building with a BuildingData.resident_id gets exactly one person
## who lives and works there: the police officer at the police station, the
## baker at the bakery, the kid on the playground. The person is a normal
## NPC (same scene, same quiz flow through the NPCManager: E or a click
## opens a quiz from the role's category) with a HOME: it wanders around its
## building and never leaves it. A correct answer lets it hop for joy and
## stay (ambient teachers leave instead).
##
## Residents are DERIVED from the placed buildings: the manager sweeps the
## "Buildings" node, so a saved city gets its people back on load, a new
## building gets its person right after placement and nothing is saved.
## People stream with the chunks: when the chunk under a building unloads,
## its resident is despawned; when the chunk loads again the same role
## moves back in. There is one entry per building NODE, so never two.
##
## The residents are NOT part of the NPCManager's ambient pool: that pool
## is capped at six, has its own spawn timer and cleans up streamed-out
## NPCs, none of which must touch a building's resident.

signal resident_spawned(npc: NPC, building: Node3D)
signal resident_despawned(building: Node3D)

const NPC_SCENE: PackedScene = preload("res://scenes/entities/npc.tscn")
const RESIDENTS_DIR: String = "res://data/npcs/residents/"
## How far a resident wanders from the center of its building
const HOME_RADIUS: float = 8.0
## Seconds between two sweeps (placement, removal, streaming)
const SYNC_INTERVAL: float = 0.5
## Rings of cells around a building that are searched for a spot (1-2 cells)
const MAX_RING: int = 2


## One building with a resident role
class Entry:
	var building: Node3D = null
	var data: NPCData = null
	var npc: NPC = null


## resident_id -> NPCData (data/npcs/residents/*.tres)
var _roles: Dictionary = {}
## One entry per placed building that has a role
var _entries: Array[Entry] = []
var _buildings_root: Node3D = null
var _hud: HUD = null
var _sync_timer: float = 0.0
## Roles without a data file are warned about once, not on every sweep
var _missing_roles: Dictionary = {}


## Called by the game scene (main.gd) once it is in the tree, after the
## saved buildings were restored and the chunks are loaded: hands over the
## Buildings node and the HUD (move-in toasts), loads the roles and moves
## everyone in - silently, a loaded city has always been lived in.
func initialize(scene: Node) -> void:
	_buildings_root = scene.get_node_or_null("Buildings") as Node3D
	_hud = scene.get_node_or_null("UI/HUD") as HUD
	_load_roles()
	if BuildingManager and not BuildingManager.building_placed_event.is_connected(_on_building_placed):
		BuildingManager.building_placed_event.connect(_on_building_placed)
	if ChunkManager:
		if not ChunkManager.chunk_became_loaded.is_connected(_on_chunk_changed):
			ChunkManager.chunk_became_loaded.connect(_on_chunk_changed)
		if not ChunkManager.chunk_became_unloaded.is_connected(_on_chunk_changed):
			ChunkManager.chunk_became_unloaded.connect(_on_chunk_changed)
	sync(false)


func _process(delta: float) -> void:
	_sync_timer -= delta
	if _sync_timer > 0.0:
		return
	_sync_timer = SYNC_INTERVAL
	sync()


## One sweep: forget buildings that are gone, take in new ones (a toast
## per new building when announce is on) and move people out of or back
## into streamed chunks (silently: they have always lived there).
func sync(announce: bool = true) -> void:
	if _buildings_root == null or not is_instance_valid(_buildings_root):
		return
	_scan_buildings(announce)
	var snapshot: Array[Entry] = []
	snapshot.assign(_entries)
	for entry: Entry in snapshot:
		_update_entry(entry, false)


## Number of residents alive right now (in loaded chunks)
func get_resident_count() -> int:
	var count: int = 0
	for entry: Entry in _entries:
		if entry.npc and is_instance_valid(entry.npc) and not entry.npc.is_queued_for_deletion():
			count += 1
	return count


## The person living in this building right now (null: none, or streamed out)
func get_resident(building: Node3D) -> NPC:
	for entry: Entry in _entries:
		if entry.building == building and entry.npc and is_instance_valid(entry.npc):
			return entry.npc
	return null


## The role data behind a resident_id ("" or unknown = null)
func get_role(resident_id: String) -> NPCData:
	return _roles.get(resident_id, null)


# --- Sweeps ---

## New buildings get an entry and their person; entries whose building is
## gone (middle-click removal) lose theirs.
func _scan_buildings(announce: bool) -> void:
	var kept: Array[Entry] = []
	var known: Dictionary = {}
	for entry: Entry in _entries:
		if is_instance_valid(entry.building):
			known[entry.building.get_instance_id()] = true
			kept.append(entry)
		else:
			_despawn(entry)
	_entries = kept

	for child in _buildings_root.get_children():
		var building := child as Node3D
		if building == null or not building.is_in_group("placed_buildings"):
			continue
		if known.has(building.get_instance_id()):
			continue
		var role := _resident_role(building)
		if role == null:
			continue
		var entry := Entry.new()
		entry.building = building
		entry.data = role
		_entries.append(entry)
		_update_entry(entry, announce)


## Streamed out: the person leaves (and comes back later); streamed in
## and nobody there yet: the person moves in. Nobody is pulled away in
## the middle of a quiz (the NPCManager still needs the node for the answer).
func _update_entry(entry: Entry, announce: bool) -> void:
	if entry.npc != null and (not is_instance_valid(entry.npc) or entry.npc.is_queued_for_deletion()):
		entry.npc = null
	var loaded: bool = ChunkManager == null or ChunkManager.is_position_loaded(entry.building.global_position)
	if loaded and entry.npc == null:
		_spawn(entry, announce)
	elif not loaded and entry.npc != null and not entry.npc._in_quiz:
		_despawn(entry)


func _spawn(entry: Entry, announce: bool) -> void:
	var spot := _find_spot(entry)
	if spot == Vector3.INF:
		return # no room yet: the next sweep tries again
	var npc: NPC = NPC_SCENE.instantiate()
	npc.name = entry.data.id
	npc.npc_data = entry.data
	npc.vanish_after_success = false
	npc.position = spot # this node sits at the origin: local = world
	npc.set_home(_footprint_center(entry.building), HOME_RADIUS)
	add_child(npc, true) # _ready registers the quiz flow with the NPCManager; readable names in the tree
	entry.npc = npc
	resident_spawned.emit(npc, entry.building)
	if announce and _hud:
		_hud.show_toast(entry.data.get_move_in_text(), entry.data.color.lightened(0.5))


func _despawn(entry: Entry) -> void:
	if entry.npc and is_instance_valid(entry.npc):
		entry.npc.queue_free()
	entry.npc = null
	if is_instance_valid(entry.building):
		resident_despawned.emit(entry.building)


# --- Roles ---

## All role files in data/npcs/residents (the ambient teachers live one
## directory up and are loaded by the NPCManager alone)
func _load_roles() -> void:
	var dir := DirAccess.open(RESIDENTS_DIR)
	if not dir:
		push_warning("ResidentsManager: could not open " + RESIDENTS_DIR)
		return
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		# Exported builds remap resources to "*.tres.remap" inside the PCK
		if file_name.ends_with(".tres") or file_name.ends_with(".tres.remap"):
			var data: NPCData = load(RESIDENTS_DIR + file_name.trim_suffix(".remap"))
			if data and not data.id.is_empty():
				_roles[data.id] = data
		file_name = dir.get_next()
	dir.list_dir_end()


## The role that moves into a placed building (null = nobody)
func _resident_role(building: Node3D) -> NPCData:
	var building_data := _building_data_of(building)
	if building_data == null or building_data.resident_id.is_empty():
		return null
	var role: NPCData = _roles.get(building_data.resident_id, null)
	if role == null and not _missing_roles.has(building_data.resident_id):
		_missing_roles[building_data.resident_id] = true
		push_warning("ResidentsManager: no role file for '%s'" % building_data.resident_id)
	return role


## The BuildingData of a placed building (its building_id meta is the
## display name, the same key the save uses)
func _building_data_of(building: Node3D) -> BuildingData:
	if BuildingManager == null:
		return null
	var building_id: String = building.get_meta("building_id", "") as String
	if building_id.is_empty():
		return null
	return BuildingManager.get_building_data(building_id)


# --- Geometry ---

## Grid cells a placed building covers. The node sits at the center of
## its origin cell (x + 0.5, z + 0.5); the size comes from the collision
## box the build cursor and the save restore both create from BuildingData.
static func _footprint(building: Node3D) -> Rect2i:
	var origin := Vector2i(roundi(building.global_position.x - 0.5), roundi(building.global_position.z - 0.5))
	var size := Vector2i.ONE
	for child in building.get_children():
		var shape_node := child as CollisionShape3D
		if shape_node and shape_node.shape is BoxShape3D:
			var box := shape_node.shape as BoxShape3D
			size = Vector2i(roundi(box.size.x), roundi(box.size.z))
			break
	return Rect2i(origin, size)


## Center of the footprint at ground level: the resident's home
static func _footprint_center(building: Node3D) -> Vector3:
	var rect := _footprint(building)
	return Vector3(
		float(rect.position.x) + float(rect.size.x) * 0.5,
		Config.GROUND_Y,
		float(rect.position.y) + float(rect.size.y) * 0.5
	)


## A free cell next to the building for its person to stand on: ring by
## ring around the footprint (ring 1 = directly beside it), the door side
## (+Z) first and there from the middle outwards. Vector3.INF = no room.
func _find_spot(entry: Entry) -> Vector3:
	var rect := _footprint(entry.building)
	var occupied: Array[Rect2i] = []
	for child in _buildings_root.get_children():
		var other := child as Node3D
		if other and other.is_in_group("placed_buildings"):
			occupied.append(_footprint(other))
	for ring in range(1, MAX_RING + 1):
		for cell in _ring_cells(rect, ring):
			if _is_free_cell(cell.x, cell.y, occupied):
				return Vector3(float(cell.x) + 0.5, Config.GROUND_Y, float(cell.y) + 0.5)
	return Vector3.INF


## The cells at exactly `ring` distance (Chebyshev) around a footprint,
## ordered as _find_spot prefers them
static func _ring_cells(rect: Rect2i, ring: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var x0: int = rect.position.x - ring
	var z0: int = rect.position.y - ring
	var x1: int = rect.end.x - 1 + ring
	var z1: int = rect.end.y - 1 + ring
	for x in range(x0, x1 + 1):
		cells.append(Vector2i(x, z1))
		cells.append(Vector2i(x, z0))
	for z in range(z0 + 1, z1):
		cells.append(Vector2i(x0, z))
		cells.append(Vector2i(x1, z))
	var front_z: int = z1
	var center_x: float = float(rect.position.x + rect.end.x - 1) * 0.5
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var a_front: bool = a.y == front_z
		var b_front: bool = b.y == front_z
		if a_front != b_front:
			return a_front
		if a_front:
			return absf(float(a.x) - center_x) < absf(float(b.x) - center_x)
		if a.y != b.y:
			return a.y > b.y
		return a.x < b.x
	)
	return cells


## Walkable interior grass where nothing stands: the building placement
## rule (no beach, sea, river, bridge, hedge maze, bike park) plus the full
## footprints of all buildings and the prop cells.
func _is_free_cell(x: int, z: int, occupied: Array[Rect2i]) -> bool:
	if x < Config.WORLD_MIN_BLOCK or x >= Config.WORLD_MAX_BLOCK or z < Config.WORLD_MIN_BLOCK or z >= Config.WORLD_MAX_BLOCK:
		return false
	var col: Dictionary = WorldManager.terrain_column(x, z)
	if col["top"] != Config.VoxelType.GRASS or col["water"]:
		return false
	if WorldManager.is_bridge_column(x, z) or BushMaze.is_in_maze(x, z) or BikePark.is_in_park(x, z):
		return false
	if PropManager and PropManager.is_cell_occupied(x, z):
		return false
	var point := Vector2i(x, z)
	for rect in occupied:
		if rect.has_point(point):
			return false
	return true


# --- Signals ---

## A building was placed: its node is created right after this signal,
## so the sweep runs at the end of the frame
func _on_building_placed(_building: BuildingData, _grid_pos: Vector3i) -> void:
	sync.call_deferred()


## A chunk streamed in or out: the people follow at once
func _on_chunk_changed(_chunk_x: int, _chunk_z: int) -> void:
	sync()
