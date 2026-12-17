extends Node

# Loads inside the user's project, so its warning settings apply: see "GDScript warning settings" in docs/architecture.md.
# KEEP IN SYNC: the same list opens src/scripts/godot_operations.gd.
@warning_ignore_start(
	"assert_always_false",
	"assert_always_true",
	"confusable_capture_reassignment",
	"confusable_identifier",
	"confusable_local_declaration",
	"confusable_local_usage",
	"constant_used_as_function",
	"deprecated_keyword",
	"empty_file",
	"enum_variable_without_default",
	"function_used_as_property",
	"incompatible_ternary",
	"inferred_declaration",
	"int_as_enum_without_cast",
	"int_as_enum_without_match",
	"integer_division",
	"missing_tool",
	"narrowing_conversion",
	"property_used_as_function",
	"redundant_await",
	"redundant_static_unload",
	"return_value_discarded",
	"shadowed_global_identifier",
	"shadowed_variable",
	"shadowed_variable_base_class",
	"standalone_expression",
	"standalone_ternary",
	"static_called_on_instance",
	"unassigned_variable",
	"unassigned_variable_op_assign",
	"unreachable_code",
	"unreachable_pattern",
	"unsafe_call_argument",
	"unsafe_cast",
	"unsafe_method_access",
	"unsafe_property_access",
	"unsafe_void_return",
	"unused_local_constant",
	"unused_parameter",
	"unused_private_class_variable",
	"unused_signal",
	"unused_variable",
)

# KEEP IN SYNC: src/utils/bridge-protocol.ts implements the same framing on the Node side.
# Wire format: 4-byte big-endian length prefix + UTF-8 JSON payload, max frame 16 MiB; oversize frames close the offending peer.

# Spawned sessions read MCP_BRIDGE_PORT in _ready; attach mode has no env channel, so BridgeManager.inject bakes the port into this literal. 9900 is the standalone default.
const PORT := 9900  # MCP_BRIDGE_PORT_BAKED
# Attach-mode sessions get the token baked in by BridgeManager.inject; spawned sessions use the MCP_SESSION_TOKEN env var and leave this at its default.
const SESSION_TOKEN_BAKED := ""  # MCP_BRIDGE_TOKEN_BAKED
# The TCP ports a bridge or parent-watch port may name; an env value outside them is ignored.
const PORT_MIN := 1
const PORT_MAX := 65535
# A letter's lowercase code point sits this far above its KEY_ keycode (KEY_A is 65, "a" is 97); a key event for a letter carries no unicode unless the caller gives one.
const ASCII_LOWERCASE_OFFSET := 32
# KEEP IN SYNC: screenshotsDir() in src/utils/artifact-paths.ts composes this directory; handleTakeScreenshot in src/tools/runtime-tools.ts refuses to read outside it.
const SCREENSHOT_DIR_RES_PATH := "res://.mcp/godot-runtime/screenshots"
# KEEP IN SYNC: SCREENSHOT_FRAME_RENDER_BUDGET_MS in src/tools/runtime-tools.ts.
# Must stay under the Node side's default screenshot command timeout, or the caller gets a generic timeout instead of this script's error.
const FRAME_RENDER_BUDGET_MS := 5000
const MAX_FRAME_BYTES := 16 * 1024 * 1024
const FRAME_HEADER_BYTES := 4
# KEEP IN SYNC: ACTION_BOUNDARY_SENTINEL in src/utils/bridge-protocol.ts.
# Printed on stderr after each input action as "<sentinel> <action index>"; the Node side splits its stderr window on it and strips it from the log.
const ACTION_BOUNDARY_SENTINEL := "MCP_ACTION_BOUNDARY"

# KEEP IN SYNC: MAX_WAIT_FRAMES, MAX_HOLD_MS, MAX_TEXT_LENGTH and MAX_WATCH_ENTRIES with their twins in src/tools/runtime-tools.ts.
# That side rejects an over-cap batch before it reaches the bridge; these are the independent bridge-side enforcement.
const MAX_WAIT_FRAMES := 600
const MAX_HOLD_MS := 10000
const MAX_TEXT_LENGTH := 1000
const MAX_WATCH_ENTRIES := 16
const MAX_UI_DELTA_ENTRIES := 20
# KEEP IN SYNC: MAX_INPUT_BATCH_BUDGET_MS in src/tools/runtime-tools.ts.
# Ceiling on the wall-clock waiting one batch asks for (every wait's ms plus every hold_ms): the per-action caps bound each wait, not how many there are.
const MAX_BATCH_WAIT_MS := 600000
# Longest text reported for one Control; a TextEdit can hold a whole document.
const MAX_UI_TEXT_CHARS := 2000
const MOTION_UNOBSERVED_NOTE := "no mouse motion reached the root viewport's input stage within the settle frame (an earlier node may have handled it), so position is omitted"
# Most actions one batch may hold. The server's time budget admits fewer; this bounds the reduced entries, which the byte budget below does not.
const MAX_BATCH_ACTIONS := 10000
# Bytes the full entries of one input reply may add up to (a quarter of the frame limit). Past it an entry is reduced to REDUCED_ENTRY_KEYS and marked `details_dropped`,
# so the reply fits a frame: the batch has already run, and an unsendable reply would leave the caller not knowing that.
const MAX_INPUT_REPLY_BYTES := 4 * 1024 * 1024
# What a reduced entry keeps; `error` is cut to MAX_REDUCED_ERROR_CHARS and at most one entry carries it, because a failed action ends the batch.
const REDUCED_ENTRY_KEYS := ["index", "type", "ok", "frame", "elapsed_ms", "error"]
const MAX_REDUCED_ERROR_CHARS := 512

# KEEP IN SYNC: PARENT_WATCH_PORT_ENV in src/utils/bridge-protocol.ts.
# Set for a spawned game, never an attached one, to the port of a listener that lives as long as the server process.
const PARENT_WATCH_PORT_ENV := "MCP_PARENT_WATCH_PORT"
# A server killed outright is noticed within two checks: the first write after its death is answered with a reset, the second fails.
const PARENT_WATCH_INTERVAL_MS := 2000
# KEEP IN SYNC: STRANDED_SWEEP_ENV in src/utils/bridge-protocol.ts.
# JSON {executable, arguments}: the server's own stranded-bridge repair, launched once the parent watch finds the server gone, so this script never edits project.godot.
const STRANDED_SWEEP_ENV := "MCP_STRANDED_SWEEP"
# The game outlives the sweep up to this long: a job or launcher that ends with the game would otherwise kill the sweep mid-repair.
const STRANDED_SWEEP_WAIT_MS := 10000

# KEEP IN SYNC: FRAME_CAP_COMMAND and FRAME_CAP_FIELD in src/tools/profiler-tools.ts.
const FRAME_CAP_COMMAND := "frame_cap"
const FRAME_CAP_FIELD := "frame_cap_ms"
# Profiler track caps. KEEP IN SYNC: MAX_TRACK_ENTRIES and MIN_TRACK_INTERVAL_MS with TRACK_MAX_ENTRIES and TRACK_MIN_INTERVAL_MS in src/tools/profiler-tools.ts.
# A track samples from _process on its own clock so a profiler timeline can place samples by frame while other commands (a long input batch) hold this peer.
const MAX_TRACK_ENTRIES := 4
const MAX_TRACK_SAMPLES := 2000
const MIN_TRACK_INTERVAL_MS := 50
const MAX_TRACK_DURATION_MS := 180000
# track_start fallbacks; the server always sends both, so these only meet a bridge driven by hand.
const DEFAULT_TRACK_INTERVAL_MS := 250
const DEFAULT_TRACK_DURATION_MS := 60000

# Depth alone does not bound the serializer walk: an array holding itself four times costs 4^depth steps on the main thread. Every caller is bounded by depth, total container elements and string length, and a container met again while being walked is cut with a marker string, never dropped silently.
# A run_script result gets generous bounds that only stop a walk that never finishes or a reply that could never be sent.
const MAX_RESULT_DEPTH := 32
const MAX_RESULT_ELEMENTS := 50000
const MAX_RESULT_STRING_CHARS := 1048576
# A watch or track sample is taken again and again (a track up to MAX_TRACK_SAMPLES times per entry, from _process), so its bounds are tight; scalars and vectors are far inside them.
const MAX_SAMPLE_DEPTH := 4
const MAX_SAMPLE_ELEMENTS := 32
const MAX_SAMPLE_STRING_CHARS := 128
# Script variables an Object serializes with, so a RefCounted with a long member list stays one small entry.
const MAX_OBJECT_PROPERTIES := 8
# run_script's contract: the source is created with no argument, then execute is called with the SceneTree.
const RUN_SCRIPT_ENTRY_METHOD := "execute"
const RUN_SCRIPT_INIT_METHOD := "_init"
const RUN_SCRIPT_ENTRY_ARGUMENT_COUNT := 1
const RUN_SCRIPT_ENTRY_MISSING_ERROR := "Script must define func execute(scene_tree: SceneTree) -> Variant"
# The request carries the call's timeout so the bridge can bound an execute that awaits and answer before the Node side gives up, which destroys the socket and leaves no typed error.
# KEEP IN SYNC: RUN_SCRIPT_TIMEOUT_FIELD with the payload key in src/tools/runtime-tools.ts, and RUN_SCRIPT_TIMED_OUT_FIELD with the field read there.
const RUN_SCRIPT_TIMEOUT_FIELD := "timeout_ms"
const RUN_SCRIPT_TIMED_OUT_FIELD := "timed_out"
# Used only when a bridge is driven by hand; the server always sends the timeout. KEEP IN SYNC: RUN_SCRIPT_DEFAULT_TIMEOUT_MS in src/tools/runtime-tools.ts.
const RUN_SCRIPT_DEFAULT_TIMEOUT_MS := 30000
# The bridge answers this much before the Node side's timeout (never below half of it), so the typed reply wins the race.
const RUN_SCRIPT_REPLY_MARGIN_MS := 250
const RUN_SCRIPT_MIN_BUDGET_FRACTION := 0.5
const RUN_SCRIPT_UNSEEN_AWAIT_ERROR := "run_script: execute awaits, but the bridge did not find the await in its source, so its result was lost. It is not cancelled and may still resume and change the game. Put the await on a line of its own inside execute."
const RUN_SCRIPT_TIMED_OUT_ERROR := "run_script timed out: execute was still awaiting after %d ms and has not returned. It is not cancelled and may still resume and change the game; the next call may race with it."
# Markers around compiling the source, so the Node side keeps a probe's compile errors out of the game's error log.
# KEEP IN SYNC: COMPILE_BEGIN_SENTINEL and COMPILE_END_SENTINEL in src/utils/bridge-protocol.ts.
const COMPILE_BEGIN_SENTINEL := "MCP_COMPILE_BEGIN"
const COMPILE_END_SENTINEL := "MCP_COMPILE_END"
const TRUNCATED_DEPTH_MARKER := "<truncated: nested deeper than %d levels>"
const TRUNCATED_CYCLE_MARKER := "<truncated: this container contains itself>"
const TRUNCATED_ELEMENTS_MARKER := "<truncated: %d more elements>"
const TRUNCATED_ENTRIES_KEY := "<truncated>"
const TRUNCATED_ENTRIES_MARKER := "%d more entries"
const TRUNCATED_STRING_MARKER := "<truncated: %d more characters>"
# Answers a command whose real reply is too large to frame; the command has already run, so OVERSIZE_RESPONSE_FIELD tells it apart from a refusal.
# KEEP IN SYNC: OVERSIZE_RESPONSE_FIELD in src/utils/bridge-protocol.ts.
const OVERSIZE_RESPONSE_FIELD := "response_too_large"
# Answers a frame with no token or the wrong one; the Node readiness wait reads it to tell another session's bridge from one still starting.
# KEEP IN SYNC: BRIDGE_UNAUTHORIZED_ERROR in src/utils/bridge-protocol.ts.
const UNAUTHORIZED_ERROR := "Unauthorized: invalid or missing session token"
# Count of non-finite numbers (INF, NAN) sent as null, written by _send_response and stripped on the Node side into a leading warning; absent when none.
# KEEP IN SYNC: NON_FINITE_COUNT_FIELD in src/utils/bridge-protocol.ts.
const NON_FINITE_COUNT_FIELD := "non_finite_count"
const OVERSIZE_RESPONSE_ERROR := "The response is %d bytes, over the %d byte frame limit, and was not sent. Ask for less in one call: return a smaller value from run_script, pass a filter to get_ui_elements, or send fewer actions per batch."

# Far enough off every monitor layout that no part of the window is on screen.
const BACKGROUND_WINDOW_POSITION := Vector2i(-9999, -9999)

# Each kind is also the prefix of its still_held spelling ("key:W"), which clients read.
const HELD_KIND_KEY := "key"
const HELD_KIND_MOUSE_BUTTON := "mouse_button"
const HELD_KIND_ACTION := "action"
const HELD_FIELD_KIND := "kind"
const HELD_FIELD_CODE := "code"

# Bound on re-reading a click target whose rect moves between passes (a layout refresh still settling).
const CLICK_PREFLIGHT_MAX_PASSES := 4
const INPUT_ACTION_TYPES := ["key", "mouse_button", "mouse_motion", "click_element", "action", "text", "wait"]

# A Callable connected to a signal must accept at least as many arguments as it emits, so each gets a lambda of matching arity. text_changed is absent on purpose: it fires per character and says nothing about activation.
const OBSERVED_SIGNAL_ARITY := {"pressed": 0, "toggled": 1, "item_selected": 1, "text_submitted": 1}

# Scalar fields read straight into typed event properties or numeric casts: GDScript raises on a wrong type there mid-injection, leaving the batch half-run and the peer waiting.
# Each is type-checked in pre-validation instead (_validate_action_fields); values are the type name used in the error message.
const ACTION_FIELD_NUMBER := "number"
const ACTION_FIELD_BOOL := "boolean"
const ACTION_SCALAR_FIELD_TYPES := {
	"x": ACTION_FIELD_NUMBER,
	"y": ACTION_FIELD_NUMBER,
	"relative_x": ACTION_FIELD_NUMBER,
	"relative_y": ACTION_FIELD_NUMBER,
	"strength": ACTION_FIELD_NUMBER,
	"unicode": ACTION_FIELD_NUMBER,
	"shift": ACTION_FIELD_BOOL,
	"ctrl": ACTION_FIELD_BOOL,
	"alt": ACTION_FIELD_BOOL,
}

class PeerState:
	extends RefCounted
	var stream: StreamPeerTCP
	var buffer: PackedByteArray = PackedByteArray()
	var expected_len: int = -1   # -1 = waiting on header
	var handling: bool = false   # true while a command is awaiting a response
	var authenticated: bool = false

# One input batch's own state. Held apart from the bridge's members because an abandoned batch keeps running after the next command starts, and its tally must not land on that command's reply.
class InputBatch:
	extends RefCounted
	# Inputs this batch pressed and did not release, keyed by the spelling still_held reports ("key:W"); each value says how to ask the engine whether it is still pressed.
	var candidates: Dictionary = {}
	# Non-finite numbers the batch's own samples replaced with null; added to the reply's count only when the batch reaches a reader.
	var non_finite_count: int = 0

var tcp_server: TCPServer
var session_token: String = ""
var _peers: Array = []
var _shutting_down: bool = false  # One-shot: never reset, the autoload is recreated on the next session
# Cancellation token for input batches, bumped on two client-initiated events: the first frame of a connection that passes the token check, and a new batch starting. The Node client holds one socket and sends one command at a time, so either proves an older batch has no reader.
# Not bumped at accept (anything local can open the port) and not tied to peer status (poll() may not report a destroyed peer): an abandoned batch then injects nothing further, but one parked in a long wait while the client idles may still finish.
var _input_batch_generation: int = 0

# One-shot observer for a mouse_motion action: armed just before the injection, read and disarmed right after the settle frame. `_input` sees the event after the root viewport's final transform, so the position is what the game received, not the request and not the OS cursor.
var _motion_observer_armed: bool = false
var _motion_observed: Variant = null

# _track_active holds from track_start to track_stop; _track_watch empties once sampling ends, so _process stops polling while samples wait for track_stop.
var _track_active: bool = false
var _track_watch: Array = []
var _track_interval_ms: int = 0
var _track_next_ms: int = 0
var _track_until_ms: int = 0
var _track_samples: Array = []

# Bounds of the serialization in progress. Members, not arguments, because the element count is shared by the whole value; the walk never awaits, so two serializations cannot interleave.
var _serialize_depth_limit: int = MAX_RESULT_DEPTH
var _serialize_elements_left: int = MAX_RESULT_ELEMENTS
var _serialize_string_limit: int = MAX_RESULT_STRING_CHARS
# Containers the walk is inside, outermost first: one found on it again holds itself.
var _serialize_path: Array = []
# Non-finite floats replaced with null since the last reply; _send_response writes and resets it. A track sample is taken between replies, so _poll_track tallies in _track_non_finite for the track_stop reply.
var _non_finite_count: int = 0
var _track_non_finite: int = 0

# One connection to the spawning server, kept only to notice it going away. Null when no watch port was given or once given up.
var _parent_watch: StreamPeerTCP = null
var _parent_watch_established: bool = false
var _parent_watch_next_ms: int = 0
var _parent_watch_beat: PackedByteArray = PackedByteArray()
# The running stranded-bridge sweep, or -1; the game quits once it ends or at the deadline.
var _sweep_pid: int = -1
var _sweep_deadline_ms: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var project_name: String = ProjectSettings.get_setting("application/config/name")
	DisplayServer.window_set_title("%s [MCP]" % project_name)
	# KEEP IN SYNC: MCP_SESSION_TOKEN, MCP_BRIDGE_PORT and MCP_BACKGROUND with the env the runner sets in src/utils/godot-runner.ts.
	session_token = OS.get_environment("MCP_SESSION_TOKEN")
	if session_token == "":
		session_token = SESSION_TOKEN_BAKED
	var port := PORT
	var env_port := OS.get_environment("MCP_BRIDGE_PORT")
	if env_port != "" and env_port.is_valid_int():
		var parsed_port := int(env_port)
		if _is_usable_port(parsed_port):
			port = parsed_port
	tcp_server = TCPServer.new()
	var err: int = tcp_server.listen(port, "127.0.0.1")
	if err != OK:
		push_error("McpBridge: Failed to listen on port %d (error %d)" % [port, err])
	else:
		print("McpBridge: Listening on TCP port %d" % port)

	var watch_port_text := OS.get_environment(PARENT_WATCH_PORT_ENV)
	if watch_port_text != "" and watch_port_text.is_valid_int():
		var watch_port := int(watch_port_text)
		if _is_usable_port(watch_port):
			_start_parent_watch(watch_port)

	if OS.get_environment("MCP_BACKGROUND") == "1":
		# Setting BORDERLESS after the window exists keeps the outer rectangle, so the client area grows and the viewport transform stops being the identity (injected coordinates land off target): the size is read first and restored.
		# On Windows the flag change also calls ShowWindow, which re-shows a window the server spawned hidden, so BORDERLESS is not set there.
		var size_before := DisplayServer.window_get_size()
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_MOUSE_PASSTHROUGH, true)
		if OS.get_name() != "Windows":
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
			DisplayServer.window_set_size(size_before)
		DisplayServer.window_set_position(BACKGROUND_WINDOW_POSITION)
		print("McpBridge: Background mode active - window off-screen, mouse input passes through")

func _is_usable_port(port: int) -> bool:
	return port >= PORT_MIN and port <= PORT_MAX

func _process(_delta: float) -> void:
	if _sweep_pid != -1:
		_poll_stranded_sweep()
	if _parent_watch != null:
		_poll_parent_watch()
	if not _track_watch.is_empty():
		_poll_track()
	if tcp_server == null or not tcp_server.is_listening():
		return

	while tcp_server.is_connection_available():
		var stream := tcp_server.take_connection()
		if stream == null:
			break
		stream.set_no_delay(true)
		var peer := PeerState.new()
		peer.stream = stream
		_peers.append(peer)

	# Backwards so remove_at() does not shift entries not yet seen.
	var i := _peers.size()
	while i > 0:
		i -= 1
		var peer: PeerState = _peers[i]
		_poll_peer(peer)
		if peer.stream == null or peer.stream.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_peers.remove_at(i)

# Nothing tells a child its parent died: a server killed outright runs no exit hook. The OS closes every socket of a dead process, so one connection is kept open and the game quits when it is lost.
func _start_parent_watch(port: int) -> void:
	var stream := StreamPeerTCP.new()
	if stream.connect_to_host("127.0.0.1", port) != OK:
		push_warning("McpBridge: could not open the parent watch connection; this game will not quit by itself if the MCP server is killed")
		return
	_parent_watch = stream
	_parent_watch_beat.resize(1)
	_parent_watch_beat[0] = 0
	_parent_watch_next_ms = Time.get_ticks_msec() + PARENT_WATCH_INTERVAL_MS

# Two signals, neither dependable alone on every platform: the stream's status after poll(), and a one-byte write that fails once the peer's reset has come back.
# Only an established-then-lost connection quits the game; one that never connected is given up on with a warning.
func _poll_parent_watch() -> void:
	var now := Time.get_ticks_msec()
	if now < _parent_watch_next_ms:
		return
	_parent_watch_next_ms = now + PARENT_WATCH_INTERVAL_MS
	_parent_watch.poll()
	var status := _parent_watch.get_status()
	if status == StreamPeerTCP.STATUS_CONNECTING:
		return
	if status == StreamPeerTCP.STATUS_CONNECTED:
		_parent_watch_established = true
		if _parent_watch.put_data(_parent_watch_beat) == OK:
			return
	_parent_watch = null
	if not _parent_watch_established:
		push_warning("McpBridge: the parent watch connection was never established; this game will not quit by itself if the MCP server is killed")
		return
	print("McpBridge: the MCP server that started this game is gone; quitting")
	_sweep_pid = _launch_stranded_sweep()
	if _sweep_pid == -1:
		get_tree().quit()
		return
	_sweep_deadline_ms = Time.get_ticks_msec() + STRANDED_SWEEP_WAIT_MS

# A server killed outright leaves its McpBridge entry in project.godot. Returns the sweep's pid, or -1 when there is none to run.
func _launch_stranded_sweep() -> int:
	var text := OS.get_environment(STRANDED_SWEEP_ENV)
	if text == "":
		return -1
	var command: Variant = JSON.parse_string(text)
	var malformed := "McpBridge: %s is malformed; the McpBridge entry stays in project.godot until the next headless tool call on this project" % STRANDED_SWEEP_ENV
	if not (command is Dictionary) or not (command.get("executable") is String) or not (command.get("arguments") is Array):
		push_warning(malformed)
		return -1
	var arguments := PackedStringArray()
	for argument: Variant in command["arguments"]:
		if not (argument is String):
			push_warning(malformed)
			return -1
		arguments.append(argument)
	var pid := OS.create_process(command["executable"], arguments)
	if pid == -1:
		push_warning("McpBridge: the stranded-bridge sweep could not be started; the McpBridge entry stays in project.godot until the next headless tool call on this project")
	return pid

func _poll_stranded_sweep() -> void:
	var running := OS.is_process_running(_sweep_pid)
	if running and Time.get_ticks_msec() < _sweep_deadline_ms:
		return
	if running:
		push_warning("McpBridge: the stranded-bridge sweep did not finish in %d ms; quitting anyway" % STRANDED_SWEEP_WAIT_MS)
	_sweep_pid = -1
	get_tree().quit()

func _poll_peer(peer: PeerState) -> void:
	peer.stream.poll()
	var status := peer.stream.get_status()
	if status != StreamPeerTCP.STATUS_CONNECTED:
		return

	var available := peer.stream.get_available_bytes()
	if available > 0:
		var chunk: Array = peer.stream.get_partial_data(available)
		# get_partial_data returns [error, PackedByteArray]
		if chunk[0] == OK:
			peer.buffer.append_array(chunk[1])

	while true:
		if peer.expected_len < 0:
			if peer.buffer.size() < FRAME_HEADER_BYTES:
				return
			var header := peer.buffer.slice(0, FRAME_HEADER_BYTES)
			var b0 := int(header[0])
			var b1 := int(header[1])
			var b2 := int(header[2])
			var b3 := int(header[3])
			peer.expected_len = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
			peer.buffer = peer.buffer.slice(FRAME_HEADER_BYTES)
			if peer.expected_len > MAX_FRAME_BYTES:
				push_error("McpBridge: Frame header exceeds limit (%d), closing peer" % peer.expected_len)
				peer.stream.disconnect_from_host()
				peer.stream = null
				return

		if peer.handling:
			return
		if peer.buffer.size() < peer.expected_len:
			return

		var frame_bytes := peer.buffer.slice(0, peer.expected_len)
		peer.buffer = peer.buffer.slice(peer.expected_len)
		peer.expected_len = -1

		var data := frame_bytes.get_string_from_utf8().strip_edges()
		peer.handling = true
		# Through call() so this deliberate fire-and-forget doesn't trip missing_await in a strict project.
		_dispatch_command.call(peer, data)
		# _dispatch_command awaits on async branches, so control returns here at the first inner await; `peer.handling` blocks re-entry and _send_response clears it.

# INVARIANT: every path through this function and its handlers must reach _send_response, which clears peer.handling; a path that does not deadlocks the peer.
func _dispatch_command(peer: PeerState, data: String) -> void:
	if not data.begins_with("{"):
		_send_response(peer, {"error": "Non-JSON frame (expected a JSON command object)"})
		return

	var json: JSON = JSON.new()
	var err: int = json.parse(data)
	if err != OK:
		_send_response(peer, {"error": "Invalid JSON: %s" % json.get_error_message()})
		return

	var payload: Variant = json.data
	if typeof(payload) != TYPE_DICTIONARY:
		_send_response(peer, {"error": "Expected JSON object"})
		return

	# An accident guard, not a sandbox: it stops an unauthenticated local process, not a same-user one that reads the token. Fail-open only when no token is configured (standalone run).
	if session_token != "":
		var provided: Variant = payload.get("token", "")
		if typeof(provided) != TYPE_STRING or provided != session_token:
			_send_response(peer, {"error": UNAUTHORIZED_ERROR})
			return
	# The first frame of a connection that passes here means the client dropped its old connection (it holds one socket), so any batch parked on an earlier one is cancelled now.
	if not peer.authenticated:
		peer.authenticated = true
		_input_batch_generation += 1

	var command: Variant = payload.get("command", "")
	match command:
		"input":
			var actions: Variant = payload.get("actions", [])
			if typeof(actions) != TYPE_ARRAY:
				_send_response(peer, {"error": "actions must be an array"})
				return
			if actions.is_empty():
				_send_response(peer, {"error": "actions array is empty"})
				return
			await _handle_input(peer, actions, payload.get("watch", []))
		"get_ui_elements":
			_handle_get_ui_elements(peer, payload)
		"run_script":
			await _handle_run_script(peer, payload)
		"screenshot":
			await _handle_screenshot(peer, payload)
		"shutdown":
			await _handle_shutdown(peer)
		"track_start":
			_handle_track_start(peer, payload)
		"track_stop":
			_handle_track_stop(peer)
		FRAME_CAP_COMMAND:
			_handle_frame_cap(peer)
		"ping":
			_send_response(peer, {"status": "pong", "session_token": session_token, "project_path": ProjectSettings.globalize_path("res://")})
		_:
			_send_response(peer, {"error": "Unknown command: %s" % command})

func _handle_screenshot(peer: PeerState, payload: Dictionary = {}) -> void:
	var frame_rendered: bool = await _ensure_frame_rendered()
	if not frame_rendered:
		_send_response(peer, {"error": "No frame was rendered within %d ms. The window is likely minimized or fully covered, so a screenshot would show a stale frame." % FRAME_RENDER_BUDGET_MS})
		return

	var viewport := get_viewport()
	if viewport == null:
		_send_response(peer, {"error": "No viewport available"})
		return

	var image := viewport.get_texture().get_image()
	if image == null:
		_send_response(peer, {"error": "Failed to capture viewport image"})
		return

	var timestamp := str(Time.get_unix_time_from_system()).replace(".", "_")
	var screenshot_dir := ProjectSettings.globalize_path(SCREENSHOT_DIR_RES_PATH)
	DirAccess.make_dir_recursive_absolute(screenshot_dir)
	var file_path := screenshot_dir.path_join("screenshot_%s.png" % timestamp)

	var save_err := image.save_png(file_path)
	if save_err != OK:
		_send_response(peer, {"error": "Failed to save screenshot (error %d)" % save_err})
		return

	var safe_path := file_path.replace("\\", "/")
	var response: Dictionary = {
		"path": safe_path,
		"width": image.get_width(),
		"height": image.get_height(),
	}

	var preview_max_width: int = int(payload.get("preview_max_width", 0))
	var preview_max_height: int = int(payload.get("preview_max_height", 0))
	if preview_max_width > 0 and preview_max_height > 0:
		var scale: float = min(
			1.0,
			min(
				float(preview_max_width) / float(image.get_width()),
				float(preview_max_height) / float(image.get_height())
			)
		)
		var preview_width: int = max(1, int(floor(float(image.get_width()) * scale)))
		var preview_height: int = max(1, int(floor(float(image.get_height()) * scale)))
		image.resize(preview_width, preview_height, Image.INTERPOLATE_LANCZOS)
		var preview_path: String = screenshot_dir.path_join("screenshot_%s_preview.png" % timestamp)
		var preview_err: Error = image.save_png(preview_path)
		if preview_err != OK:
			_send_response(peer, {"error": "Failed to save screenshot preview (error %d)" % preview_err})
			return
		response["preview_path"] = preview_path.replace("\\", "/")
		response["preview_width"] = preview_width
		response["preview_height"] = preview_height

	_send_response(peer, response)

# An occluded window (macOS; background mode parks it off-screen) stops drawing, so frame_post_draw never fires: force_draw(false) renders without the swapchain blit that hangs while occluded (issue #24).
# The wait is a process_frame loop against the wall clock, never an await on the signal: it must end for a window that stops drawing unreported, and keep running at time_scale 0 and while paused, where a SceneTreeTimer would not fire.
func _ensure_frame_rendered() -> bool:
	# Lambdas capture locals by value: an Array makes the mutation visible out here.
	var draw_state := [false]
	var on_draw := func() -> void: draw_state[0] = true
	# Connect BEFORE force_draw(): with single-threaded rendering frame_post_draw fires synchronously inside it.
	RenderingServer.frame_post_draw.connect(on_draw, CONNECT_ONE_SHOT)
	if not DisplayServer.window_can_draw():
		RenderingServer.force_draw(false, 0.0)
	var wait_started_ms := Time.get_ticks_msec()
	while not draw_state[0] and Time.get_ticks_msec() - wait_started_ms < FRAME_RENDER_BUDGET_MS:
		await get_tree().process_frame
	if draw_state[0]:
		return true
	# Budget spent: the one-shot observer never fired and is still connected.
	if RenderingServer.frame_post_draw.is_connected(on_draw):
		RenderingServer.frame_post_draw.disconnect(on_draw)
	return false

func _handle_input(peer: PeerState, actions: Array, watch: Variant = []) -> void:
	# A batch that fails pre-validation injects nothing, so a malformed action at index 5 cannot leave the game half-driven.
	var validation := _validate_input_batch(actions, watch)
	if validation != "":
		_send_response(peer, {"error": validation})
		return

	_input_batch_generation += 1
	var generation := _input_batch_generation
	var watch_list: Array = watch
	var batch_start_frame := Engine.get_process_frames()
	var batch_start_ms := Time.get_ticks_msec()
	var results: Array = []
	var batch := InputBatch.new()
	var stopped := false
	var abandoned := false
	var reply_bytes := 0

	for i: int in actions.size():
		var entry: Dictionary = await _run_action(i, actions[i], watch_list, batch_start_frame, batch_start_ms, batch)
		# Cancellation point, BEFORE the sentinel print below: a mark emitted now would land in whatever attribution window is open, which is no longer this batch's. A wait can park here long enough for the client to give up.
		if _input_batch_abandoned(peer, generation):
			stopped = true
			abandoned = true
			break
		if reply_bytes <= MAX_INPUT_REPLY_BYTES:
			reply_bytes += JSON.stringify(entry).to_utf8_buffer().size()
		if reply_bytes > MAX_INPUT_REPLY_BYTES:
			entry = _reduce_entry(entry)
		results.append(entry)
		# The single sentinel site, after that action's settle frame so a handler's error lines precede it on stderr. printerr, never print: stdout and stderr are separate pipes with no relative ordering.
		printerr("%s %d" % [ACTION_BOUNDARY_SENTINEL, i])
		if not entry.get("ok", false):
			stopped = true
			break

	# A runtime failure or a cancellation ends the batch: later actions depend on earlier ones.
	if stopped:
		for j: int in range(results.size(), actions.size()):
			var skipped_type := ""
			var skipped_action: Variant = actions[j]
			if typeof(skipped_action) == TYPE_DICTIONARY:
				skipped_type = str(skipped_action.get("type", ""))
			results.append({"index": j, "type": skipped_type, "skipped": true})

	var response := {"success": not stopped, "results": results}
	# An abandoned batch has no reader: its tally is dropped, and the engine is not asked what it left pressed.
	if not abandoned:
		_non_finite_count += batch.non_finite_count
		var still_held := _read_still_held(batch)
		if not still_held.is_empty():
			response["still_held"] = still_held
	# Reached on the cancelled path too: _send_response skips the write when the peer is gone and clears peer.handling either way, which keeps the every-path-replies invariant without a finally block.
	_send_response(peer, response)

func _reduce_entry(entry: Dictionary) -> Dictionary:
	var reduced := {"details_dropped": true}
	for key: String in REDUCED_ENTRY_KEYS:
		if entry.has(key):
			reduced[key] = entry[key]
	if reduced.has("error"):
		reduced["error"] = _cut_text(str(reduced["error"]), MAX_REDUCED_ERROR_CHARS)
	return reduced

# True when the batch started at `generation` has nobody left to report to: the generation moved on (the guarantee, see _input_batch_generation), or the peer is no longer connected (best-effort, platform-dependent).
# Reads state only; _poll_peer already refreshes the status every frame.
func _input_batch_abandoned(peer: PeerState, generation: int) -> bool:
	if generation != _input_batch_generation:
		return true
	if peer == null or peer.stream == null:
		return true
	return peer.stream.get_status() != StreamPeerTCP.STATUS_CONNECTED

# Whole-batch validation: "" when it may run. Watch and click_element targets are not resolved here, since an earlier action may create them.
func _validate_input_batch(actions: Array, watch: Variant) -> String:
	if typeof(watch) != TYPE_ARRAY:
		return "watch must be an array of NodePath:property strings"
	var watch_list: Array = watch
	if watch_list.size() > MAX_WATCH_ENTRIES:
		return "watch accepts at most %d entries (got %d)" % [MAX_WATCH_ENTRIES, watch_list.size()]
	for i: int in watch_list.size():
		var spec: Variant = watch_list[i]
		if typeof(spec) != TYPE_STRING:
			return "watch[%d]: must be a string of the form NodePath:property" % i
		if _split_watch_spec(spec).is_empty():
			return "watch[%d]: expected NodePath:property (got '%s')" % [i, str(spec)]

	if actions.size() > MAX_BATCH_ACTIONS:
		return "the batch holds %d actions, over the %d one call may hold; split it across calls" % [actions.size(), MAX_BATCH_ACTIONS]

	var total_wait_ms := 0.0
	for i: int in actions.size():
		var action: Variant = actions[i]
		if typeof(action) != TYPE_DICTIONARY:
			return "action %d: must be an object" % i
		var dict: Dictionary = action
		var type: Variant = dict.get("type", "")
		if typeof(type) != TYPE_STRING or not INPUT_ACTION_TYPES.has(type):
			return "action %d: unknown type '%s'" % [i, str(type)]
		var field_error := _validate_action_fields(i, type, dict)
		if field_error != "":
			return field_error
		if type == "wait" and dict.has("ms"):
			total_wait_ms += float(dict.get("ms"))
		elif dict.has("hold_ms"):
			total_wait_ms += float(dict.get("hold_ms"))
	if total_wait_ms > float(MAX_BATCH_WAIT_MS):
		return "the batch waits %.0f ms in total, over the %d ms ceiling for one call; split it across calls" % [total_wait_ms, MAX_BATCH_WAIT_MS]
	return ""

func _validate_action_fields(index: int, type: String, action: Dictionary) -> String:
	if action.has("pressed") and typeof(action.get("pressed")) != TYPE_BOOL:
		return "action %d (%s): pressed must be a boolean" % [index, type]
	if action.has("hold_ms"):
		if type != "key" and type != "action" and type != "mouse_button":
			return "action %d (%s): hold_ms applies to key, action and mouse_button only" % [index, type]
		if action.has("pressed"):
			return "action %d (%s): hold_ms cannot be combined with pressed" % [index, type]
		if not _is_number(action.get("hold_ms")):
			return "action %d (%s): hold_ms must be a number" % [index, type]
		var hold_ms := float(action.get("hold_ms"))
		if hold_ms < 0.0 or hold_ms > float(MAX_HOLD_MS):
			return "action %d (%s): hold_ms must be between 0 and %d" % [index, type, MAX_HOLD_MS]

	# Type-only: a field is checked wherever it appears, since rejecting a harmlessly ignored extra field would be a new refusal while a wrong type is a raise waiting to happen.
	for field: String in ACTION_SCALAR_FIELD_TYPES:
		if not action.has(field):
			continue
		var expected: String = ACTION_SCALAR_FIELD_TYPES[field]
		var value: Variant = action.get(field)
		var field_ok := _is_number(value) if expected == ACTION_FIELD_NUMBER else typeof(value) == TYPE_BOOL
		if not field_ok:
			return "action %d (%s): %s must be a %s" % [index, type, field, expected]

	match type:
		"key":
			var key_name: Variant = action.get("key", "")
			if typeof(key_name) != TYPE_STRING or key_name == "":
				return "action %d (key): key name is required" % index
			if OS.find_keycode_from_string(key_name) == KEY_NONE:
				return "action %d (key): unrecognized key name: '%s'" % [index, key_name]
		"mouse_button", "click_element":
			var button_name: Variant = action.get("button", "left")
			if typeof(button_name) != TYPE_STRING:
				return "action %d (%s): button must be a string" % [index, type]
			var resolved := _resolve_button_name(button_name)
			if resolved[1] != "":
				return "action %d (%s): %s" % [index, type, resolved[1]]
			# Typed here, not at injection: a non-bool double_click raises, and for click_element that raise lands between the observer connects and their disconnect, where GDScript has no finally.
			if action.has("double_click") and typeof(action.get("double_click")) != TYPE_BOOL:
				return "action %d (%s): double_click must be a boolean" % [index, type]
			if type == "click_element":
				var element: Variant = action.get("element", "")
				if typeof(element) != TYPE_STRING or element == "":
					return "action %d (click_element): element identifier is required" % index
		"action":
			var action_name: Variant = action.get("action", "")
			if typeof(action_name) != TYPE_STRING or action_name == "":
				return "action %d (action): action name is required" % index
			if not InputMap.has_action(action_name):
				return "action %d (action): unknown input action: '%s'" % [index, action_name]
		"text":
			var text_value: Variant = action.get("text", "")
			if typeof(text_value) != TYPE_STRING or text_value == "":
				return "action %d (text): text is required" % index
			if (text_value as String).length() > MAX_TEXT_LENGTH:
				return "action %d (text): text exceeds %d characters" % [index, MAX_TEXT_LENGTH]
		"wait":
			var has_ms := action.has("ms")
			var has_frames := action.has("frames")
			if has_ms == has_frames:
				return "action %d (wait): set exactly one of ms or frames" % index
			if has_ms:
				if not _is_number(action.get("ms")):
					return "action %d (wait): ms must be a number" % index
				if float(action.get("ms")) < 0.0:
					return "action %d (wait): ms must not be negative" % index
			else:
				if not _is_number(action.get("frames")):
					return "action %d (wait): frames must be a number" % index
				var frames := int(action.get("frames"))
				if frames < 0 or frames > MAX_WAIT_FRAMES:
					return "action %d (wait): frames must be between 0 and %d" % [index, MAX_WAIT_FRAMES]
	return ""

func _is_number(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT

# Order matters: the UI snapshot and observers come before injection, and every read comes after the settle frame because Input.parse_input_event is buffered.
func _run_action(index: int, action: Variant, watch: Array, batch_start_frame: int, batch_start_ms: int, batch: InputBatch) -> Dictionary:
	var dict: Dictionary = action
	var type := str(dict.get("type", ""))
	var entry := {"index": index, "type": type}

	var before := _snapshot_ui()
	var pre_focus := _focus_path()
	var pre_scene := _current_scene_path()

	# The disabled check is its own: Godot reports a disabled Button as hovered while its pressed signal never fires.
	var target: Control = null
	if type == "click_element":
		var identifier := str(dict.get("element", ""))
		target = _find_control_by_identifier(identifier)
		if target == null:
			entry["error"] = "could not find UI element: %s" % identifier
		elif not target.is_visible_in_tree():
			entry["error"] = "UI element '%s' is not visible" % identifier
		elif target is BaseButton and (target as BaseButton).disabled:
			entry["error"] = "UI element '%s' is disabled" % identifier
		else:
			# Before any press: a click that would land on another control is refused here, so a refused click presses nothing (the preflight's pointer motions still reach the game).
			var scrolled := await _scroll_into_view(target)
			if not scrolled.is_empty():
				entry["scrolled"] = scrolled
			var refusal := await _preflight_click(target)
			if refusal != "":
				entry["error"] = refusal
				if refusal.begins_with("occluded") and is_instance_valid(target):
					var occluder: Variant = _hit_control()
					if occluder != null and not (target == occluder or target.is_ancestor_of(occluder)):
						entry["hit"] = str((occluder as Control).get_path())
	elif type == "text":
		if _focus_owner() == null:
			entry["error"] = "no Control holds focus; focus a LineEdit or TextEdit first"

	# No observer is connected yet, so this early exit leaks nothing.
	if entry.has("error"):
		if not watch.is_empty():
			var tally_before := _non_finite_count
			entry["watch"] = _sample_watch(watch)
			_move_tally_to_batch(batch, tally_before)
		return _finish_entry(entry, batch_start_frame, batch_start_ms)

	# Connected only on a click_element target and only for signals it declares; lambdas capture by value, so the sink is an Array. The pairs are kept so the disconnect undoes exactly what was done.
	var observed: Array = []
	var connections := {}
	if target != null:
		for signal_name: String in OBSERVED_SIGNAL_ARITY:
			if not target.has_signal(signal_name):
				continue
			var observer := _make_signal_observer(signal_name, int(OBSERVED_SIGNAL_ARITY[signal_name]), observed)
			if observer.is_null():
				continue
			target.connect(signal_name, observer)
			connections[signal_name] = observer

	# One straight-line path with no return from here to the disconnect below: GDScript has no finally, so an early exit would leak a connection onto a node that outlives this call.
	match type:
		"key":
			if dict.has("pressed"):
				var key_pressed: bool = dict.get("pressed")
				_inject_key(dict, key_pressed)
				var held_keycode := OS.find_keycode_from_string(str(dict.get("key", "")))
				_track_held(batch, HELD_KIND_KEY, OS.get_keycode_string(held_keycode), held_keycode, key_pressed)
			else:
				_inject_key(dict, true)
				await _tap_hold(dict, true)
				_inject_key(dict, false)
		"mouse_button":
			if dict.has("pressed"):
				var button_pressed: bool = dict.get("pressed")
				_inject_mouse_button(dict, button_pressed)
				var held_button_name := str(dict.get("button", "left"))
				var held_button: MouseButton = _resolve_button_name(held_button_name)[0]
				_track_held(batch, HELD_KIND_MOUSE_BUTTON, held_button_name, held_button, button_pressed)
			else:
				_inject_mouse_button(dict, true)
				await _tap_hold(dict, false)
				_inject_mouse_button(dict, false)
		"mouse_motion":
			_motion_observed = null
			_motion_observer_armed = true
			_inject_mouse_motion(dict)
		"click_element":
			# Zero gap by design (hold_ms is rejected for this type): no frame elapses between the two events. The validity guard covers a freed target.
			_inject_click_element(dict, target, true)
			if is_instance_valid(target):
				_inject_click_element(dict, target, false)
		"action":
			if dict.has("pressed"):
				var action_pressed: bool = dict.get("pressed")
				_inject_action(dict, action_pressed)
				var held_action_name := str(dict.get("action", ""))
				_track_held(batch, HELD_KIND_ACTION, held_action_name, held_action_name, action_pressed)
			else:
				_inject_action(dict, true)
				await _tap_hold(dict, true)
				_inject_action(dict, false)
		"text":
			_inject_text(str(dict.get("text", "")))
		"wait":
			if dict.has("frames"):
				var frames := int(dict.get("frames"))
				for _n: int in frames:
					await get_tree().process_frame
			else:
				await _wait_wall_clock_ms(float(dict.get("ms")))

	# One settle frame so buffered events flush and handlers run before anything is read; unconditional for every injecting type so action i's result never depends on action i+1.
	# A wait injects nothing and adds none, so its frame count is exactly the frames it waited.
	if type != "wait":
		await get_tree().process_frame

	# Disarmed before anything else can raise; the armed window holds only the injection and the settle frame.
	var motion_observed: Variant = _motion_observed
	_motion_observer_armed = false
	_motion_observed = null

	# Every post-read on the target is validity-guarded: a handler may free the node it fired from.
	var fired: Array = observed.duplicate()
	if not fired.is_empty():
		entry["signals"] = fired
	for signal_name: String in connections:
		var observer: Callable = connections[signal_name]
		if is_instance_valid(target) and target.is_connected(signal_name, observer):
			target.disconnect(signal_name, observer)

	if type == "click_element" or type == "mouse_button":
		var hit: Variant = _hit_control()
		if hit != null:
			var hit_control: Control = hit
			entry["hit"] = str(hit_control.get_path())
			# Occlusion only; skipped when no hovered control is available (older engine), never used to infer the disabled case.
			if type == "click_element" and is_instance_valid(target):
				if not (target == hit_control or target.is_ancestor_of(hit_control)):
					entry["error"] = "occluded by %s" % str(hit_control.get_path())
		elif type == "click_element" and _has_hover_api() and is_instance_valid(target) and target.is_visible_in_tree() and fired.is_empty():
			# No control is hovered after the settle frame: the click went nowhere. A target that fired a signal, or that its own handler freed or hid, is excluded above, so this is only a click that reached nothing.
			entry["error"] = "no UI element received the click at the center of '%s' (a mouse_filter of ignore, or a point outside the window)" % str(target.get_path())

	if type == "key" or type == "text":
		var focus_now := _focus_path()
		if focus_now != "":
			entry["focus"] = focus_now

	if type == "action":
		entry["pressed"] = Input.is_action_pressed(str(dict.get("action", "")))

	if type == "mouse_motion":
		# Never the viewport's mouse position: that reads the OS cursor, which an injected event does not move.
		if motion_observed is Vector2:
			var position_tally_before := _non_finite_count
			entry["position"] = _serialize_value(motion_observed)
			_move_tally_to_batch(batch, position_tally_before)
		else:
			entry["note"] = MOTION_UNOBSERVED_NOTE

	if type == "text":
		var focus_node := _focus_owner()
		if focus_node is LineEdit:
			entry["value"] = _cut_text((focus_node as LineEdit).text, MAX_UI_TEXT_CHARS)
		elif focus_node is TextEdit:
			entry["value"] = _cut_text((focus_node as TextEdit).text, MAX_UI_TEXT_CHARS)

	var changes := _diff_ui(before, _snapshot_ui(), pre_focus, pre_scene)
	if not changes.is_empty():
		entry["changes"] = changes
	if not watch.is_empty():
		var watch_tally_before := _non_finite_count
		entry["watch"] = _sample_watch(watch)
		_move_tally_to_batch(batch, watch_tally_before)

	return _finish_entry(entry, batch_start_frame, batch_start_ms)

func _finish_entry(entry: Dictionary, batch_start_frame: int, batch_start_ms: int) -> Dictionary:
	entry["frame"] = Engine.get_process_frames() - batch_start_frame
	entry["elapsed_ms"] = Time.get_ticks_msec() - batch_start_ms
	entry["ok"] = not entry.has("error")
	return entry

# One lambda shape per arity: a Callable with fewer parameters than the signal emits errors at emit time.
func _make_signal_observer(signal_name: String, arity: int, sink: Array) -> Callable:
	match arity:
		0:
			return func() -> void: sink.append(signal_name)
		1:
			return func(_arg: Variant) -> void: sink.append(signal_name)
		_:
			return Callable()

# `input_name` is the canonical spelling of the input (the engine's keycode string for a key), so a press of "w" and a release of "W" are the same candidate.
func _track_held(batch: InputBatch, kind: String, input_name: String, code: Variant, pressed: bool) -> void:
	var spelling := "%s:%s" % [kind, input_name]
	if pressed:
		batch.candidates[spelling] = {HELD_FIELD_KIND: kind, HELD_FIELD_CODE: code}
	else:
		batch.candidates.erase(spelling)

# Read from Input, not from the request: an action the request does not name (a click_element) can release a held input. A key is asked by keycode and by physical keycode, as _inject_key sets both.
func _read_still_held(batch: InputBatch) -> Array:
	# Parsed events are buffered; the state a read sees must include the last one.
	Input.flush_buffered_events()
	var held: Array = []
	for spelling: String in batch.candidates:
		var candidate: Dictionary = batch.candidates[spelling]
		var code: Variant = candidate[HELD_FIELD_CODE]
		var pressed := false
		match candidate[HELD_FIELD_KIND]:
			HELD_KIND_KEY:
				pressed = Input.is_key_pressed(code) or Input.is_physical_key_pressed(code)
			HELD_KIND_MOUSE_BUTTON:
				pressed = Input.is_mouse_button_pressed(code)
			HELD_KIND_ACTION:
				pressed = Input.is_action_pressed(StringName(str(code)))
		if pressed:
			held.append(spelling)
	return held

# A serialization walk never awaits, so what it tallied since `before` is moved off the shared count at once: the batch adds it to its own reply, and a different command's reply never takes it.
func _move_tally_to_batch(batch: InputBatch, before: int) -> void:
	batch.non_finite_count += _non_finite_count - before
	_non_finite_count = before

# hold_ms wins when given. Key and action taps wait for one process frame AND one physics frame: a render frame at high fps can hold zero physics ticks and _physics_process polling would never see the press. Mouse taps keep a zero gap, like a real click.
func _tap_hold(action: Dictionary, frame_gap: bool) -> void:
	if action.has("hold_ms"):
		await _wait_wall_clock_ms(float(action.get("hold_ms")))
		return
	if frame_gap:
		await get_tree().process_frame
		await get_tree().physics_frame

# A SceneTreeTimer is not used: it counts accumulated process delta, which can run ahead of wall clock (a 200 ms wait reported 194 ms), and Engine.time_scale 0 stops it. Awaiting process_frame against the monotonic clock fixes both.
# Overshoot is at most one frame, which the Node side's computeInputTimeoutMs already covers.
func _wait_wall_clock_ms(requested_ms: float) -> void:
	# Ceil, not truncate: elapsed_ms is whole milliseconds, so a fractional request must clear the next whole millisecond.
	var required_ms := int(ceil(requested_ms))
	if required_ms <= 0:
		return
	var start_ms := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start_ms < required_ms:
		await get_tree().process_frame

func _inject_key(action: Dictionary, pressed: bool) -> void:
	var key_name := str(action.get("key", ""))
	var keycode := OS.find_keycode_from_string(key_name)
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = pressed
	event.echo = false
	event.shift_pressed = action.get("shift", false)
	event.ctrl_pressed = action.get("ctrl", false)
	event.alt_pressed = action.get("alt", false)
	# LineEdit and TextEdit consume event.unicode, not the keycode; derived for ASCII letters and digits, caller-supplied `unicode` otherwise.
	if action.has("unicode"):
		event.unicode = int(action.get("unicode"))
	elif keycode >= KEY_A and keycode <= KEY_Z:
		event.unicode = int(keycode) if event.shift_pressed else int(keycode) + ASCII_LOWERCASE_OFFSET
	elif keycode >= KEY_0 and keycode <= KEY_9:
		event.unicode = int(keycode)
	Input.parse_input_event(event)

func _resolve_button_name(button_name: String) -> Array:
	match button_name:
		"left":
			return [MOUSE_BUTTON_LEFT, ""]
		"right":
			return [MOUSE_BUTTON_RIGHT, ""]
		"middle":
			return [MOUSE_BUTTON_MIDDLE, ""]
		_:
			return [MOUSE_BUTTON_NONE, "unknown button: '%s' (use 'left', 'right', or 'middle')" % button_name]

# "" when the click may go ahead, else the refusal. The centre is re-read each pass: a layout refresh can move the target after the last read. Without the hovered-control API only the clip check runs.
func _preflight_click(target: Control) -> String:
	if not _has_hover_api():
		return _clip_refusal(target)
	var settled := false
	for _pass: int in CLICK_PREFLIGHT_MAX_PASSES:
		if not is_instance_valid(target) or not target.is_visible_in_tree():
			return "UI element is no longer visible"
		var center := _control_viewport_rect(target).get_center()
		_inject_motion_at(center)
		await get_tree().process_frame
		if not is_instance_valid(target) or not target.is_visible_in_tree():
			return "UI element is no longer visible"
		if _control_viewport_rect(target).get_center().is_equal_approx(center):
			settled = true
			break
	if not settled:
		return "UI element '%s' kept moving (layout did not settle), so no click was sent" % str(target.get_path())
	var clip_refusal := _clip_refusal(target)
	if clip_refusal != "":
		return clip_refusal
	var hit: Variant = _hit_control()
	if hit == null:
		return "no UI element would receive the click at the center of '%s' (a mouse_filter of ignore, or a point outside the window); nothing was pressed" % str(target.get_path())
	var hit_control: Control = hit
	if target == hit_control or target.is_ancestor_of(hit_control):
		return ""
	return "occluded by %s; nothing was pressed" % str(hit_control.get_path())

# The nearest ancestor that clips the point away: a ScrollContainer or a clip_contents Control whose rect does not hold it. Geometry only, so it answers on engines without the hovered-control API.
func _clipping_ancestor(target: Control, point: Vector2) -> Control:
	var item: CanvasItem = target
	while _inherits_clip(item):
		item = item.get_parent() as CanvasItem
		if item is Control and _clips_children(item as Control) and not _control_viewport_rect(item as Control).has_point(point):
			return item as Control
	return null

# The engine clips through CanvasItem parents only: a top_level item, or one under a plain Node, a CanvasLayer or a Window, starts a new chain.
func _inherits_clip(item: CanvasItem) -> bool:
	return not item.top_level and item.get_parent() is CanvasItem

func _clip_refusal(target: Control) -> String:
	var clipper := _clipping_ancestor(target, _control_viewport_rect(target).get_center())
	if clipper == null:
		return ""
	return "clipped by %s (%s); nothing was pressed" % [str(clipper.get_path()), "scroll it or enlarge it" if clipper is ScrollContainer else "clip_contents hides the target centre"]

# Brings a target clipped by a ScrollContainer into view with the container's own ensure_control_visible, innermost container first, so the click the preflight then checks lands on it. Returns the paths of the containers whose scroll position changed; the frame it waits for lets them re-lay out.
func _scroll_into_view(target: Control) -> Array:
	var moved: Array = []
	var ancestor := target.get_parent()
	while ancestor is Control:
		if ancestor is ScrollContainer and is_instance_valid(target):
			var scroller := ancestor as ScrollContainer
			if not _control_viewport_rect(scroller).has_point(_control_viewport_rect(target).get_center()):
				var before := Vector2i(scroller.scroll_horizontal, scroller.scroll_vertical)
				scroller.ensure_control_visible(target)
				if before != Vector2i(scroller.scroll_horizontal, scroller.scroll_vertical):
					moved.append(str(scroller.get_path()))
		ancestor = ancestor.get_parent()
	if not moved.is_empty():
		await get_tree().process_frame
	return moved

func _input(event: InputEvent) -> void:
	if _motion_observer_armed and event is InputEventMouseMotion:
		_motion_observed = (event as InputEventMouseMotion).position

func _inject_motion_at(viewport_pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = _viewport_to_window(viewport_pos)
	event.global_position = event.position
	Input.parse_input_event(event)

# Input.parse_input_event takes window pixels, and a content-scale stretch makes those differ from viewport pixels. The documented contract is viewport pixels, so every positioned injection converts here, once; the transform is identity without a stretch.
func _viewport_to_window(pos: Vector2) -> Vector2:
	var viewport := get_viewport()
	if viewport == null:
		return pos
	return viewport.get_final_transform() * pos

func _viewport_to_window_delta(delta: Vector2) -> Vector2:
	var viewport := get_viewport()
	if viewport == null:
		return delta
	return viewport.get_final_transform().basis_xform(delta)

func _inject_mouse_button(action: Dictionary, pressed: bool) -> void:
	var button_result := _resolve_button_name(str(action.get("button", "left")))
	var button_index: MouseButton = button_result[0]
	var pos := _viewport_to_window(Vector2(action.get("x", 0), action.get("y", 0)))
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	event.position = pos
	event.global_position = pos
	event.double_click = action.get("double_click", false)
	Input.parse_input_event(event)

func _inject_mouse_motion(action: Dictionary) -> void:
	var event: InputEventMouseMotion = InputEventMouseMotion.new()
	event.position = _viewport_to_window(Vector2(action.get("x", 0), action.get("y", 0)))
	event.global_position = event.position
	event.relative = _viewport_to_window_delta(Vector2(action.get("relative_x", 0), action.get("relative_y", 0)))
	Input.parse_input_event(event)

# Flushed at once: a tap's release lands after the hold's physics_frame, and left buffered it would still read as pressed after the settle frame.
func _inject_action(action: Dictionary, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = StringName(str(action.get("action", "")))
	event.pressed = pressed
	event.strength = float(action.get("strength", 1.0)) if pressed else 0.0
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _inject_click_element(action: Dictionary, target: Control, pressed: bool) -> void:
	var button_result := _resolve_button_name(str(action.get("button", "left")))
	var button_index: MouseButton = button_result[0]
	var center := _viewport_to_window(_control_viewport_rect(target).get_center())
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	event.position = center
	event.global_position = center
	event.double_click = action.get("double_click", false)
	Input.parse_input_event(event)

# One press+release pair per character, queued in one pass: parse_input_event preserves order and the focused text Control consumes the pairs in that order.
func _inject_text(text: String) -> void:
	for i: int in text.length():
		var character := text.substr(i, 1)
		var code := text.unicode_at(i)
		# Derive a keycode where the character has an obvious key; a space or symbol still types, since text entry reads unicode.
		var keycode := OS.find_keycode_from_string(character.to_upper())
		var press := InputEventKey.new()
		press.keycode = keycode
		press.physical_keycode = keycode
		press.unicode = code
		press.pressed = true
		press.echo = false
		Input.parse_input_event(press)
		var release := InputEventKey.new()
		release.keycode = keycode
		release.physical_keycode = keycode
		release.unicode = code
		release.pressed = false
		release.echo = false
		Input.parse_input_event(release)

# Same visible-only walk as get_ui_elements, so the UI delta and the element listing never disagree.
func _snapshot_ui() -> Dictionary:
	var elements: Array[Dictionary] = []
	_collect_control_nodes(get_tree().root, elements, true, "")
	var snapshot := {}
	for element: Dictionary in elements:
		snapshot[element["path"]] = {
			"text": element.get("text", ""),
			"disabled": element.get("disabled", false),
		}
	return snapshot

func _diff_ui(before: Dictionary, after: Dictionary, pre_focus: String, pre_scene: String) -> Dictionary:
	var appeared: Array = []
	var disappeared: Array = []
	var changed: Array = []

	for path: Variant in after:
		if not before.has(path):
			appeared.append(path)
			continue
		var was: Dictionary = before[path]
		var now: Dictionary = after[path]
		var delta := {"path": path}
		if was.get("text", "") != now.get("text", ""):
			delta["text"] = _cut_text(str(now.get("text", "")), MAX_UI_TEXT_CHARS)
		if was.get("disabled", false) != now.get("disabled", false):
			delta["disabled"] = now.get("disabled", false)
		if delta.size() > 1:
			changed.append(delta)

	for path: Variant in before:
		if not after.has(path):
			disappeared.append(path)

	var changes := {}
	var dropped := 0
	dropped += _put_capped(changes, "appeared", _collapse_subtrees(appeared))
	dropped += _put_capped(changes, "disappeared", _collapse_subtrees(disappeared))
	dropped += _put_capped(changes, "changed", changed)

	var scene_now := _current_scene_path()
	if scene_now != pre_scene:
		changes["scene"] = scene_now
	var focus_now := _focus_path()
	if focus_now != pre_focus:
		changes["focus"] = focus_now
	if dropped > 0:
		changes["truncated"] = dropped
	return changes

func _put_capped(changes: Dictionary, key: String, values: Array) -> int:
	if values.is_empty():
		return 0
	if values.size() <= MAX_UI_DELTA_ENTRIES:
		changes[key] = values
		return 0
	changes[key] = values.slice(0, MAX_UI_DELTA_ENTRIES)
	return values.size() - MAX_UI_DELTA_ENTRIES

# Drops any path with an ancestor in the same list, so an overlay opening reports one path instead of every Control under it.
func _collapse_subtrees(paths: Array) -> Array:
	var kept: Array = []
	for path: Variant in paths:
		var path_text := str(path)
		var has_ancestor := false
		for other: Variant in paths:
			var other_text := str(other)
			if other_text != path_text and path_text.begins_with(other_text + "/"):
				has_ancestor = true
				break
		if not has_ancestor:
			kept.append(path_text)
	return kept

# Splits on the first ":"; empty when either part is missing (what pre-validation keys on). The property part keeps further ":" so subnames like "position:x" reach get_indexed intact.
func _split_watch_spec(spec: Variant) -> Array:
	if typeof(spec) != TYPE_STRING:
		return []
	var text: String = spec
	var separator := text.find(":")
	if separator <= 0 or separator >= text.length() - 1:
		return []
	return [text.substr(0, separator), text.substr(separator + 1)]

# Watch samples never fail a batch: an unresolvable node or property reports null for that key.
func _sample_watch(watch: Array) -> Dictionary:
	var samples := {}
	for spec: Variant in watch:
		var key := str(spec)
		samples[key] = _sample_one_watch(spec)
	return samples

func _sample_one_watch(spec: Variant) -> Variant:
	var parts := _split_watch_spec(spec)
	if parts.is_empty():
		return null
	var node := get_tree().root.get_node_or_null(NodePath(str(parts[0])))
	if node == null:
		return null
	return _serialize_sample(node.get_indexed(NodePath(str(parts[1]))))

# Replaces any running track. Each sample carries the engine process frame, the counter the profiler's frames use, so the Node side can place it on a capture's timeline; sampling runs from _process, so it continues while an input batch holds the peer.
func _handle_track_start(peer: PeerState, payload: Dictionary) -> void:
	var watch: Variant = payload.get("watch", [])
	if typeof(watch) != TYPE_ARRAY or (watch as Array).is_empty():
		_send_response(peer, {"error": "watch must be a non-empty array of NodePath:property strings"})
		return
	var watch_list: Array = watch
	if watch_list.size() > MAX_TRACK_ENTRIES:
		_send_response(peer, {"error": "track accepts at most %d entries (got %d)" % [MAX_TRACK_ENTRIES, watch_list.size()]})
		return
	for i: int in watch_list.size():
		if _split_watch_spec(watch_list[i]).is_empty():
			_send_response(peer, {"error": "track[%d]: expected NodePath:property (got '%s')" % [i, str(watch_list[i])]})
			return
	var interval: Variant = payload.get("interval_ms", DEFAULT_TRACK_INTERVAL_MS)
	var duration: Variant = payload.get("max_ms", DEFAULT_TRACK_DURATION_MS)
	if not _is_number(interval) or not _is_number(duration):
		_send_response(peer, {"error": "interval_ms and max_ms must be numbers"})
		return
	var now := Time.get_ticks_msec()
	_track_active = true
	_track_watch = watch_list.duplicate()
	_track_interval_ms = maxi(int(interval), MIN_TRACK_INTERVAL_MS)
	_track_next_ms = now
	_track_until_ms = now + clampi(int(duration), MIN_TRACK_INTERVAL_MS, MAX_TRACK_DURATION_MS)
	_track_samples = []
	_track_non_finite = 0
	_send_response(peer, {"status": "tracking"})

# Hands the samples over once; a second track_stop, or one after another call replaced the track, is an error so a lost track does not look like nothing was sampled.
func _handle_track_stop(peer: PeerState) -> void:
	if not _track_active:
		_send_response(peer, {"error": "No track is running: it was stopped or replaced by another profiler call before this capture collected it"})
		return
	var samples := _track_samples
	_track_active = false
	_track_watch = []
	_track_samples = []
	_non_finite_count += _track_non_finite
	_track_non_finite = 0
	_send_response(peer, {"samples": samples})

# The longest the engine sleeps on purpose after a frame, in ms: the profiler's frame_time excludes it, so the profiler needs it to tell a capped game from a busy server. Upper bound: the larger of the max_fps and vsync intervals, plus frame_delay_msec, plus the low-processor sleep.
func _handle_frame_cap(peer: PeerState) -> void:
	var pacing_ms := 0.0
	if Engine.max_fps > 0:
		pacing_ms = 1000.0 / float(Engine.max_fps)
	if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		var refresh_hz: float = DisplayServer.screen_get_refresh_rate()
		if refresh_hz > 0.0:
			pacing_ms = maxf(pacing_ms, 1000.0 / refresh_hz)
	var delay_ms := float(ProjectSettings.get_setting("application/run/frame_delay_msec", 0))
	var low_processor_ms := 0.0
	if OS.low_processor_usage_mode:
		low_processor_ms = float(OS.low_processor_usage_mode_sleep_usec) / 1000.0
	_send_response(peer, {FRAME_CAP_FIELD: pacing_ms + maxf(delay_ms, 0.0) + low_processor_ms})

# Past max_ms or a full buffer nothing new is taken, so a track nobody stops cannot grow without bound.
func _poll_track() -> void:
	var now := Time.get_ticks_msec()
	if now >= _track_until_ms or _track_samples.size() >= MAX_TRACK_SAMPLES:
		_track_watch = []
		return
	if now < _track_next_ms:
		return
	_track_next_ms = now + _track_interval_ms
	var tally_before := _non_finite_count
	var values := _sample_watch(_track_watch)
	_track_non_finite += _non_finite_count - tally_before
	_non_finite_count = tally_before
	_track_samples.append({"frame": Engine.get_process_frames(), "values": values})

func _has_hover_api() -> bool:
	var viewport := get_viewport()
	return viewport != null and viewport.has_method("gui_get_hovered_control")

# Reached through call() so this script parses on 4.x builds that predate the method; callers omit `hit` when this returns null.
func _hit_control() -> Variant:
	var viewport := get_viewport()
	if viewport == null or not viewport.has_method("gui_get_hovered_control"):
		return null
	var hovered: Variant = viewport.call("gui_get_hovered_control")
	# is_instance_valid as well as null: a handler may have freed the hovered control, a freed Object does not compare equal to null, and get_path() on it would take the coroutine down.
	if hovered == null or not is_instance_valid(hovered):
		return null
	return hovered

func _focus_owner() -> Control:
	var viewport := get_viewport()
	if viewport == null:
		return null
	return viewport.gui_get_focus_owner()

func _focus_path() -> String:
	var focus_node := _focus_owner()
	if focus_node == null:
		return ""
	return str(focus_node.get_path())

func _current_scene_path() -> String:
	var scene := get_tree().current_scene
	if scene == null:
		return ""
	return str(scene.get_path())

func _handle_get_ui_elements(peer: PeerState, payload: Dictionary) -> void:
	# Variant, then checked: a typed read of a wrong-typed field raises and the peer would wait out its timeout. The server validates both, so only a hand-driven bridge meets it.
	var visible_only_field: Variant = payload.get("visible_only", true)
	if typeof(visible_only_field) != TYPE_BOOL:
		_send_response(peer, {"error": "visible_only must be a boolean"})
		return
	var type_filter_field: Variant = payload.get("type_filter", "")
	if typeof(type_filter_field) != TYPE_STRING:
		_send_response(peer, {"error": "type_filter must be a string"})
		return
	var visible_only: bool = visible_only_field
	var type_filter: String = type_filter_field
	# is_class() matches native class names only, so an unknown name can never match, and an empty list would read as "no such controls".
	if type_filter != "":
		if not ClassDB.class_exists(type_filter):
			_send_response(peer, {"error": "Unknown class for filter: '%s'. filter matches native Godot class names such as Button or Label; a script class_name is not matched." % type_filter})
			return
		# A class Control inherits from lists every Control; only a class on another branch can match nothing.
		var names_a_control: bool = (
			type_filter == "Control"
			or ClassDB.is_parent_class(type_filter, "Control")
			or ClassDB.is_parent_class("Control", type_filter)
		)
		if not names_a_control:
			_send_response(peer, {"error": "filter '%s' is not a Control class" % type_filter})
			return
	var scope_field: Variant = payload.get("root", "")
	if typeof(scope_field) != TYPE_STRING:
		_send_response(peer, {"error": "root must be a string"})
		return
	var scope_identifier: String = scope_field
	var scope: Control = null
	if scope_identifier != "":
		scope = _find_control_by_identifier(scope_identifier)
		if scope == null:
			_send_response(peer, {"error": "could not find UI element: %s. root takes a Control's absolute path, relative path or node name." % scope_identifier})
			return
	var root := get_tree().root
	var elements: Array[Dictionary] = []
	_collect_control_nodes(root, elements, visible_only, type_filter, Rect2(), false, scope)
	_send_response(peer, {"elements": elements})

# Not _finite_or_null: this walk also runs for every input action's UI snapshot, where a count would land on a reply with no rect.
func _rect_number(number: float) -> Variant:
	return number if is_finite(number) else null

# Viewport pixels, the one place a control's on-screen position is read: get_global_rect() leaves out the CanvasLayer or canvas_transform that get_global_transform_with_canvas() adds.
func _control_viewport_rect(ctrl: Control) -> Rect2:
	var xform := ctrl.get_global_transform_with_canvas()
	if is_zero_approx(xform.x.y) and is_zero_approx(xform.y.x):
		var drawn_size := Vector2(ctrl.size.x * absf(xform.x.x), ctrl.size.y * absf(xform.y.y))
		var origin := xform.origin
		if xform.x.x < 0.0:
			origin.x -= drawn_size.x
		if xform.y.y < 0.0:
			origin.y -= drawn_size.y
		return Rect2(origin, drawn_size)
	return xform * Rect2(Vector2.ZERO, ctrl.size)

# A Control clips its children when it says so or when it is a ScrollContainer (which always clips).
func _clips_children(ctrl: Control) -> bool:
	return ctrl.clip_contents or ctrl is ScrollContainer

func _rect_is_finite(rect: Rect2) -> bool:
	return is_finite(rect.position.x) and is_finite(rect.position.y) and is_finite(rect.size.x) and is_finite(rect.size.y)

# Whether any of the control's rect is reachable on screen, and the part of it that is. A rect with no area of its own (a spacer) counts as on screen when its point is inside the region. A non-finite rect is never claimed off screen.
func _visible_part(rect: Rect2, region: Rect2) -> Variant:
	if not _rect_is_finite(rect):
		return rect
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return rect if region.has_point(rect.position) else null
	if not region.intersects(rect):
		return null
	return region.intersection(rect)

# `clip` is the screen region the ancestors leave visible (`has_clip` tells unset from empty). The walk passes through the ancestors above `scope` unlisted, so their clipping still applies.
func _collect_control_nodes(node: Node, elements: Array[Dictionary], visible_only: bool, type_filter: String = "", clip: Rect2 = Rect2(), has_clip: bool = false, scope: Node = null) -> void:
	var in_scope := scope == null or node == scope or scope.is_ancestor_of(node)
	if not in_scope and not node.is_ancestor_of(scope):
		return
	var clipped := has_clip and node is CanvasItem and _inherits_clip(node as CanvasItem)
	var child_clip := clip
	var child_has_clip := clipped
	if node is Control:
		var ctrl := node as Control
		if visible_only and not ctrl.is_visible_in_tree():
			return
		var rect := _control_viewport_rect(ctrl)
		var region := ctrl.get_viewport().get_visible_rect()
		if clipped:
			region = region.intersection(clip)
		var visible_part: Variant = _visible_part(rect, region)
		var on_screen: bool = visible_part != null
		if _clips_children(ctrl):
			child_clip = rect if not child_has_clip else child_clip.intersection(rect)
			child_has_clip = true
		var listed := type_filter == "" or ctrl.is_class(type_filter)
		if (visible_only and not on_screen) or not in_scope:
			listed = false
		if listed:
			var element := {
				"name": String(ctrl.name),
				"type": ctrl.get_class(),
				"path": str(ctrl.get_path()),
				"rect": {
					"x": _rect_number(rect.position.x),
					"y": _rect_number(rect.position.y),
					"width": _rect_number(rect.size.x),
					"height": _rect_number(rect.size.y),
				},
				"visible": ctrl.is_visible_in_tree(),
				"onScreen": on_screen,
			}
			# NAN != NAN, so a non-finite rect would otherwise always differ from itself.
			if on_screen and _rect_is_finite(rect) and visible_part != rect:
				var part: Rect2 = visible_part
				element["visibleRect"] = {"x": part.position.x, "y": part.position.y, "width": part.size.x, "height": part.size.y}
			if ctrl is Button:
				element["text"] = (ctrl as Button).text
			elif ctrl is Label:
				element["text"] = (ctrl as Label).text
			elif ctrl is LineEdit:
				element["text"] = (ctrl as LineEdit).text
				element["placeholder"] = (ctrl as LineEdit).placeholder_text
			elif ctrl is TextEdit:
				element["text"] = (ctrl as TextEdit).text
			elif ctrl is RichTextLabel:
				element["text"] = (ctrl as RichTextLabel).text
			if ctrl is BaseButton:
				element["disabled"] = (ctrl as BaseButton).disabled
			if ctrl.tooltip_text != "":
				element["tooltip"] = ctrl.tooltip_text
			elements.append(element)
	for child: Node in node.get_children():
		_collect_control_nodes(child, elements, visible_only, type_filter, child_clip, child_has_clip, scope)

func _find_control_by_identifier(identifier: String) -> Control:
	var root := get_tree().root
	if identifier.begins_with("/"):
		var abs_node := root.get_node_or_null(NodePath(identifier))
		if abs_node is Control:
			return abs_node as Control
	var node := root.get_node_or_null(NodePath(identifier))
	if node is Control:
		return node as Control
	var queue: Array[Node] = []
	queue.append(root)
	while not queue.is_empty():
		var current: Node = queue.pop_front()
		if current is Control:
			if String(current.name) == identifier:
				return current as Control
		for child: Node in current.get_children():
			queue.append(child)
	return null

func _handle_run_script(peer: PeerState, payload: Dictionary) -> void:
	# Variant, then checked, as in _handle_get_ui_elements: a typed read of a wrong-typed field raises and no reply is sent.
	var source_field: Variant = payload.get("source", "")
	if typeof(source_field) != TYPE_STRING:
		_send_response(peer, {"error": "source must be a string"})
		return
	var source: String = source_field
	if source.strip_edges() == "":
		_send_response(peer, {"error": "No script source provided"})
		return

	var timeout_field: Variant = payload.get(RUN_SCRIPT_TIMEOUT_FIELD, RUN_SCRIPT_DEFAULT_TIMEOUT_MS)
	if typeof(timeout_field) != TYPE_INT and typeof(timeout_field) != TYPE_FLOAT:
		_send_response(peer, {"error": "%s must be a number" % RUN_SCRIPT_TIMEOUT_FIELD})
		return
	var timeout_ms: int = maxi(int(timeout_field), 0)

	var script := GDScript.new()
	script.source_code = source
	# The engine prints a compile failure on stderr and offers no switch to compile without printing; the markers tell the Node side which lines are this probe's. printerr, never print: only stderr is ordered against the engine's own output.
	printerr(COMPILE_BEGIN_SENTINEL)
	var err := script.reload()
	printerr(COMPILE_END_SENTINEL)
	if err != OK:
		_send_response(peer, {"error": "Script compilation failed (error %d). Check syntax. The project's GDScript warning settings apply to the script: a project that treats warnings as errors fails untyped declarations, unsafe access and casts." % err})
		return

	# Refuse here everything that would make new() or the execute call raise: a raise in this handler sends no response and the client waits out its whole timeout.
	var signature_problem := _run_script_signature_problem(script)
	if signature_problem != "":
		_send_response(peer, {"error": signature_problem})
		return

	var instance: Variant = script.new()
	if instance == null:
		_send_response(peer, {"error": "Failed to instantiate script"})
		return

	if not instance.has_method(RUN_SCRIPT_ENTRY_METHOD):
		if instance is RefCounted:
			instance = null
		else:
			instance.free()
		_send_response(peer, {"error": RUN_SCRIPT_ENTRY_MISSING_ERROR})
		return

	# The argument list is what RUN_SCRIPT_ENTRY_ARGUMENT_COUNT states. execute may be a coroutine: _run_execute awaits it and records the outcome, and this handler waits on that outcome, bounded by the call's timeout.
	# Started without using its return value, as _poll_peer starts _dispatch_command: using a coroutine's return value without await is a runtime error that aborts this handler before it replies.
	var outcome := {"done": false, "value": null}
	if _execute_body_awaits(source):
		_run_execute.call(instance, outcome)
	else:
		# Not a coroutine, so called plainly: awaiting its value would raise on a returned freed Object.
		_run_execute_plainly.call(instance, outcome)
		if not outcome["done"]:
			_send_response(peer, {"error": RUN_SCRIPT_UNSEEN_AWAIT_ERROR})
			return
	if not outcome["done"]:
		var budget_ms := maxi(timeout_ms - RUN_SCRIPT_REPLY_MARGIN_MS, int(timeout_ms * RUN_SCRIPT_MIN_BUDGET_FRACTION))
		var deadline_ms := Time.get_ticks_msec() + budget_ms
		while not outcome["done"] and Time.get_ticks_msec() < deadline_ms:
			await get_tree().process_frame
		if not outcome["done"]:
			# The coroutine is not cancelled and keeps its own reference to the instance, so the instance is left alone.
			_send_response(peer, {"error": RUN_SCRIPT_TIMED_OUT_ERROR % budget_ms, RUN_SCRIPT_TIMED_OUT_FIELD: true})
			return
	var result: Variant = outcome["value"]

	if instance is RefCounted:
		instance = null
	else:
		instance.free()

	var serialized: Variant = _serialize_value(result)
	_send_response(peer, {"success": true, "result": serialized})

# GDScript makes a function a coroutine exactly when its own body holds an await. The body runs from `func execute` to the next line at column 0, read with strings and comments blanked so a multi-line literal cannot end it early.
func _execute_body_awaits(source: String) -> bool:
	var await_word := RegEx.create_from_string("\\bawait\\b")
	var entry_line := RegEx.create_from_string("^(?:@\\w+(?:\\([^)]*\\))?\\s*)*func\\s+%s\\s*\\(" % RUN_SCRIPT_ENTRY_METHOD)
	var in_body := false
	for line: String in _blank_literals(source).split("\n"):
		if line.length() > 0 and line[0] != " " and line[0] != "\t":
			if in_body:
				return false
			in_body = entry_line.search(line) != null
		if in_body and await_word.search(line) != null:
			return true
	return false

func _run_execute(instance: Variant, outcome: Dictionary) -> void:
	outcome["value"] = await Callable(instance, RUN_SCRIPT_ENTRY_METHOD).call(get_tree())
	outcome["done"] = true

# A coroutine called here raises in this frame, not the caller's, so the handler still replies; `done` stays false.
func _run_execute_plainly(instance: Variant, outcome: Dictionary) -> void:
	outcome["value"] = Callable(instance, RUN_SCRIPT_ENTRY_METHOD).call(get_tree())
	outcome["done"] = true

# The source with string contents and comments turned into spaces, and every line break inside a string, a bracket or after a backslash joined, so each remaining line is one logical line.
func _blank_literals(source: String) -> String:
	var text := source.replace("\r", "")
	var out := ""
	var quote := ""
	var depth := 0
	var i := 0
	while i < text.length():
		var c := text[i]
		if quote != "":
			if c == "\\":
				out += "  "
				i += 2
			elif text.substr(i, quote.length()) == quote:
				out += " ".repeat(quote.length())
				i += quote.length()
				quote = ""
			else:
				out += " "
				i += 1
			continue
		if c == "#":
			var line_end := text.find("\n", i)
			if line_end == -1:
				line_end = text.length()
			out += " ".repeat(line_end - i)
			i = line_end
			continue
		if c == "\"" or c == "'":
			quote = c.repeat(3) if text.substr(i, 3) == c.repeat(3) else c
			out += " ".repeat(quote.length())
			i += quote.length()
			continue
		if c == "\\" and text.substr(i + 1, 1) == "\n":
			out += "  "
			i += 2
			continue
		if c == "(" or c == "[" or c == "{":
			depth += 1
		elif (c == ")" or c == "]" or c == "}") and depth > 0:
			depth -= 1
		out += " " if c == "\n" and depth > 0 else c
		i += 1
	return out

# The list runs from the script to its base scripts, so the first match is the one a call reaches.
func _script_method_info(script: Script, method_name: String) -> Dictionary:
	var methods: Array = script.get_script_method_list()
	for method: Variant in methods:
		if typeof(method) == TYPE_DICTIONARY and str(method.get("name", "")) == method_name:
			return method
	return {}

# Arguments with no default. Default values are listed by editor builds only: elsewhere 0, never an optional argument counted as required.
func _required_argument_count(method: Dictionary) -> int:
	if not OS.has_feature("editor"):
		return 0
	var declared: Variant = method.get("args", [])
	var defaults: Variant = method.get("default_args", [])
	if typeof(declared) != TYPE_ARRAY or typeof(defaults) != TYPE_ARRAY:
		return 0
	return maxi(declared.size() - defaults.size(), 0)

# Reads only the method list, so nothing of the script runs.
func _run_script_signature_problem(script: GDScript) -> String:
	if not script.can_instantiate():
		return "Script cannot be instantiated (an abstract class?). %s" % RUN_SCRIPT_ENTRY_MISSING_ERROR

	var initializer := _script_method_info(script, RUN_SCRIPT_INIT_METHOD)
	if not initializer.is_empty() and _required_argument_count(initializer) > 0:
		return "Script's _init takes %d required argument(s); run_script creates the script with none. Remove the parameters or give them defaults." % _required_argument_count(initializer)

	var entry := _script_method_info(script, RUN_SCRIPT_ENTRY_METHOD)
	if entry.is_empty():
		# Not declared by the script or its bases; has_method on the instance answers for a native method of that name.
		return ""
	var declared: Variant = entry.get("args", null)
	if typeof(declared) != TYPE_ARRAY:
		return ""
	var required := _required_argument_count(entry)
	if declared.size() < RUN_SCRIPT_ENTRY_ARGUMENT_COUNT or required > RUN_SCRIPT_ENTRY_ARGUMENT_COUNT:
		return "execute is called with exactly one argument, the SceneTree, and this script's execute declares %d parameter(s), %d of them required. %s" % [declared.size(), required, RUN_SCRIPT_ENTRY_MISSING_ERROR]

	var parameter: Variant = declared[0]
	if typeof(parameter) == TYPE_DICTIONARY:
		var parameter_type: int = int(parameter.get("type", TYPE_NIL))
		var parameter_class := str(parameter.get("class_name", ""))
		var accepts_scene_tree := true
		if parameter_type == TYPE_OBJECT:
			# A class ClassDB does not know is a script class (a game's own SceneTree subclass can be one): left to the call.
			if parameter_class != "" and ClassDB.class_exists(parameter_class):
				accepts_scene_tree = ClassDB.is_parent_class("SceneTree", parameter_class)
		elif parameter_type != TYPE_NIL:
			accepts_scene_tree = false
		if not accepts_scene_tree:
			var shown_type := parameter_class if parameter_class != "" else type_string(parameter_type)
			return "execute's parameter is typed %s, which cannot hold the SceneTree it is called with. %s" % [shown_type, RUN_SCRIPT_ENTRY_MISSING_ERROR]
	return ""

func _serialize_value(value: Variant) -> Variant:
	_serialize_depth_limit = MAX_RESULT_DEPTH
	_serialize_elements_left = MAX_RESULT_ELEMENTS
	_serialize_string_limit = MAX_RESULT_STRING_CHARS
	_serialize_path.clear()
	return _serialize_bounded(value, 0)

func _serialize_sample(value: Variant) -> Variant:
	_serialize_depth_limit = MAX_SAMPLE_DEPTH
	_serialize_elements_left = MAX_SAMPLE_ELEMENTS
	_serialize_string_limit = MAX_SAMPLE_STRING_CHARS
	_serialize_path.clear()
	return _serialize_bounded(value, 0)

# JSON has no INF or NAN: such a float goes out as null and is counted (NON_FINITE_COUNT_FIELD).
func _finite_or_null(number: float) -> Variant:
	if is_finite(number):
		return number
	_non_finite_count += 1
	return null

# Types written as text whose text carries float components. A non-finite component cannot be nulled inside the text, so the whole value goes out as null and is counted, the rule every other float follows.
# KEEP IN SYNC: _FLOAT_TEXT_FORM_TYPES and _has_non_finite_text_form in src/scripts/godot_operations.gd (tests/unit/bridge-keep-in-sync.test.ts compares them).
const _FLOAT_TEXT_FORM_TYPES: Array = [
	TYPE_RECT2, TYPE_TRANSFORM2D, TYPE_PLANE, TYPE_QUATERNION,
	TYPE_AABB, TYPE_BASIS, TYPE_TRANSFORM3D, TYPE_PROJECTION,
]

# Godot prints a non-finite float as "inf" or "nan"; no other character run in these types' text contains either.
func _has_non_finite_text_form(value: Variant) -> bool:
	if not (typeof(value) in _FLOAT_TEXT_FORM_TYPES):
		return false
	var text := str(value)
	return text.contains("inf") or text.contains("nan")

func _cut_text(text: String, limit: int) -> String:
	if text.length() <= limit:
		return text
	return text.substr(0, limit) + TRUNCATED_STRING_MARKER % (text.length() - limit)

func _bound_text(text: String) -> String:
	return _cut_text(text, _serialize_string_limit)

func _take_serialize_element() -> bool:
	if _serialize_elements_left <= 0:
		return false
	_serialize_elements_left -= 1
	return true

# Identity, not ==: == on a container that holds itself is the recursion this exists to stop.
func _on_serialize_path(container: Variant) -> bool:
	for ancestor: Variant in _serialize_path:
		if is_same(ancestor, container):
			return true
	return false

# Packed arrays that serialize as the plain array of their elements, the shape get_node_properties reads them in; a type absent here goes out as text.
# KEEP IN SYNC: _PACKED_READ_TYPES in src/scripts/godot_operations.gd (tests/unit/bridge-keep-in-sync.test.ts compares the two lists).
const _PACKED_READ_TYPES: Array = [
	TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY,
	TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY,
	TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_VECTOR4_ARRAY,
	TYPE_PACKED_COLOR_ARRAY,
]

# Indexed rather than converted, so a large sampled array costs only the elements the budget admits. No cycle path entry: a packed array cannot hold itself.
func _serialize_packed(packed: Variant, depth: int) -> Variant:
	if depth >= _serialize_depth_limit:
		return TRUNCATED_DEPTH_MARKER % _serialize_depth_limit
	var size: int = packed.size()
	var result := []
	for i: int in size:
		if not _take_serialize_element():
			result.append(TRUNCATED_ELEMENTS_MARKER % (size - i))
			break
		result.append(_serialize_bounded(packed[i], depth + 1))
	return result

# An Object that is neither a Node nor a Resource (a RefCounted holding game state, an inner-class instance) prints only an id through str(), so it goes out as its class, its script and the values of its script variables. The values are bounded like any container's; an Object held by one of them is named by class only, so the walk stays shallow.
func _serialize_plain_object(object: Object, depth: int) -> Variant:
	var result := {"class": object.get_class()}
	var script: Variant = object.get_script()
	if script == null or not (script is Script):
		return result
	var script_resource: Script = script
	result["script"] = script_resource.resource_path
	if depth >= _serialize_depth_limit:
		return result
	if _on_serialize_path(object):
		return TRUNCATED_CYCLE_MARKER
	var props := {}
	var omitted := 0
	for property: Dictionary in object.get_property_list():
		if (int(property["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		if props.size() >= MAX_OBJECT_PROPERTIES:
			omitted += 1
			continue
		var held: Variant = object.get(String(property["name"]))
		if typeof(held) == TYPE_OBJECT and is_instance_valid(held) and not (held is Node) and not (held is Resource):
			var held_object: Object = held
			props[String(property["name"])] = {"class": held_object.get_class()}
		else:
			props[String(property["name"])] = held
	if omitted > 0:
		props[TRUNCATED_ENTRIES_KEY] = TRUNCATED_ENTRIES_MARKER % omitted
	_serialize_path.append(object)
	result["props"] = _serialize_bounded(props, depth)
	_serialize_path.pop_back()
	return result

# `depth` is how many containers enclose `value`; call through _serialize_value or _serialize_sample, which set the bounds.
# Value shapes match _variant_to_json in src/scripts/godot_operations.gd (vectors as {x,y,..}, colors as {r,g,b,a}, packed arrays as arrays); only the bounds, the markers and the Object shapes differ.
func _serialize_bounded(value: Variant, depth: int) -> Variant:
	# Without this check a freed Object comes back as null, the same as a real null, and nothing says the object is gone. Checked before the null test, so the answer does not hang on how == treats a freed Object.
	if typeof(value) == TYPE_OBJECT and not is_instance_valid(value):
		return "<Freed Object>"
	if value == null:
		return null

	match typeof(value):
		TYPE_BOOL, TYPE_INT:
			return value
		TYPE_FLOAT:
			return _finite_or_null(value)
		TYPE_STRING:
			var text: String = value
			return _bound_text(text)
		TYPE_VECTOR2:
			var v: Vector2 = value
			return {"x": _finite_or_null(v.x), "y": _finite_or_null(v.y)}
		TYPE_VECTOR2I:
			var v: Vector2i = value
			return {"x": v.x, "y": v.y}
		TYPE_VECTOR3:
			var v: Vector3 = value
			return {"x": _finite_or_null(v.x), "y": _finite_or_null(v.y), "z": _finite_or_null(v.z)}
		TYPE_VECTOR3I:
			var v: Vector3i = value
			return {"x": v.x, "y": v.y, "z": v.z}
		TYPE_VECTOR4:
			var v: Vector4 = value
			return {"x": _finite_or_null(v.x), "y": _finite_or_null(v.y), "z": _finite_or_null(v.z), "w": _finite_or_null(v.w)}
		TYPE_VECTOR4I:
			var v: Vector4i = value
			return {"x": v.x, "y": v.y, "z": v.z, "w": v.w}
		TYPE_COLOR:
			var c: Color = value
			return {"r": _finite_or_null(c.r), "g": _finite_or_null(c.g), "b": _finite_or_null(c.b), "a": _finite_or_null(c.a)}
		TYPE_DICTIONARY:
			if depth >= _serialize_depth_limit:
				return TRUNCATED_DEPTH_MARKER % _serialize_depth_limit
			var d: Dictionary = value
			if _on_serialize_path(d):
				return TRUNCATED_CYCLE_MARKER
			_serialize_path.append(d)
			var result := {}
			var taken := 0
			for key: Variant in d:
				if not _take_serialize_element():
					result[TRUNCATED_ENTRIES_KEY] = TRUNCATED_ENTRIES_MARKER % (d.size() - taken)
					break
				result[_bound_text(str(key))] = _serialize_bounded(d[key], depth + 1)
				taken += 1
			_serialize_path.pop_back()
			return result
		TYPE_ARRAY:
			if depth >= _serialize_depth_limit:
				return TRUNCATED_DEPTH_MARKER % _serialize_depth_limit
			var a: Array = value
			if _on_serialize_path(a):
				return TRUNCATED_CYCLE_MARKER
			_serialize_path.append(a)
			var result := []
			for i: int in a.size():
				if not _take_serialize_element():
					result.append(TRUNCATED_ELEMENTS_MARKER % (a.size() - i))
					break
				result.append(_serialize_bounded(a[i], depth + 1))
			_serialize_path.pop_back()
			return result
		TYPE_OBJECT:
			if value is Node:
				var node: Node = value
				# get_path() on a node outside the tree prints an engine error, so that case gives "" without the call.
				var node_path := str(node.get_path()) if node.is_inside_tree() else ""
				return {"class": node.get_class(), "name": String(node.name), "path": node_path}
			elif value is Resource:
				var res: Resource = value
				return {"class": res.get_class(), "path": res.resource_path}
			else:
				return _serialize_plain_object(value, depth)
		_:
			if typeof(value) in _PACKED_READ_TYPES:
				return _serialize_packed(value, depth)
			if _has_non_finite_text_form(value):
				_non_finite_count += 1
				return null
			# Everything else goes out as text (Rect2, Quaternion, transforms, a packed type outside _PACKED_READ_TYPES), bounded by the string limit.
			return _bound_text(str(value))

func _handle_shutdown(peer: PeerState) -> void:
	_shutting_down = true
	_send_response(peer, {"status": "shutting_down"})
	# Let the response flush first. The Node side sends nothing after a shutdown, so a command arriving in this window is theoretical; if one did, the write fails and it sees BridgeDisconnectedError.
	await get_tree().process_frame
	await get_tree().process_frame
	_close_all_peers()
	if tcp_server != null:
		tcp_server.stop()
	queue_free()

func _send_response(peer: PeerState, data: Dictionary) -> void:
	if _non_finite_count > 0:
		data[NON_FINITE_COUNT_FIELD] = _non_finite_count
	_non_finite_count = 0
	var resp := JSON.stringify(data)
	var body := resp.to_utf8_buffer()
	if body.size() > MAX_FRAME_BYTES:
		# The caller is waiting on a reply; none would leave it to wait out its timeout and conclude the game stopped, so it gets a small error naming the size.
		push_error("McpBridge: Response of %d bytes exceeds %d; sending an error in its place" % [body.size(), MAX_FRAME_BYTES])
		body = JSON.stringify({"error": OVERSIZE_RESPONSE_ERROR % [body.size(), MAX_FRAME_BYTES], OVERSIZE_RESPONSE_FIELD: true}).to_utf8_buffer()
	if peer.stream != null and peer.stream.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		var header := PackedByteArray()
		header.resize(FRAME_HEADER_BYTES)
		var size := body.size()
		header[0] = (size >> 24) & 0xFF
		header[1] = (size >> 16) & 0xFF
		header[2] = (size >> 8) & 0xFF
		header[3] = size & 0xFF
		peer.stream.put_data(header)
		peer.stream.put_data(body)
	peer.handling = false

func _close_all_peers() -> void:
	for peer: PeerState in _peers:
		if peer.stream != null:
			peer.stream.disconnect_from_host()
			peer.stream = null
	_peers.clear()

func _exit_tree() -> void:
	if not _shutting_down:
		push_warning("McpBridge: removed from tree without shutdown - bridge connection will be lost")
	_close_all_peers()
	if tcp_server != null:
		tcp_server.stop()
		tcp_server = null
		print("McpBridge: Stopped")
