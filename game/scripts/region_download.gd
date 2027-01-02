class_name RegionDownload
extends Node
## Loads real regions once from the releases of this project, because they are too large for the repository.

signal changed(text: String)  # what the menu shows; empty when nothing is going on
signal finished(folder: String)

const PACKAGES := [{
	"name": "karlsruhe-1",
	"title": "Karlsruhe bis Pfinztal",
	"url": "https://github.com/szymansk/da3Dalus_simulation/releases/download/region-karlsruhe-1/karlsruhe-1.zip",
	"sha256": "113893d8fa168d57a89cd6c9bd90dab02e5cd4cc9a55f8d19037f3ab5f497ad2",
}]

var root := "user://regions"

var _request: HTTPRequest
var _package := {}
var _task := -1
var _problem := ""


func fetch_missing() -> void:
	for package: Dictionary in PACKAGES:
		if not FileAccess.file_exists(root.path_join(package.name).path_join("region.json")):
			fetch(package)


func fetch(package: Dictionary) -> void:
	_package = package
	DirAccess.make_dir_recursive_absolute(root)
	_request = HTTPRequest.new()
	_request.use_threads = true
	_request.download_chunk_size = 1 << 20
	_request.download_file = _archive()
	add_child(_request)
	_request.request_completed.connect(_on_loaded)
	var error := _request.request(package.url)
	if error != OK:
		_give_up("keine Verbindung")


func is_busy() -> bool:
	return _request != null or _task >= 0


func _archive() -> String:
	return root.path_join(_package.name + ".zip.part")


func _process(_delta: float) -> void:
	if _task >= 0:
		if WorkerThreadPool.is_task_completed(_task):
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			DirAccess.remove_absolute(_archive())
			if _problem != "":
				_give_up(_problem)
			else:
				changed.emit("")
				finished.emit(root.path_join(_package.name))
	elif _request:
		var loaded := _request.get_downloaded_bytes() / 1e6
		var total := _request.get_body_size() / 1e6
		changed.emit("%s wird einmalig geladen: %d%s MB" % [_package.title, loaded, " von %d" % total if total > 0 else ""])


func _on_loaded(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	_request.queue_free()
	_request = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		DirAccess.remove_absolute(_archive())
		_give_up("keine Verbindung" if result != HTTPRequest.RESULT_SUCCESS else "Antwort %d" % code)
		return
	changed.emit("%s wird ausgepackt" % _package.title)
	_task = WorkerThreadPool.add_task(_unpack)


## The folder gets its final name only when it is complete.
func _unpack() -> void:
	_problem = ""
	if FileAccess.get_sha256(_archive()) != _package.sha256:
		_problem = "Datei beschädigt"
		return
	var reader := ZIPReader.new()
	if reader.open(_archive()) != OK:
		_problem = "Datei nicht lesbar"
		return
	var unfinished := root.path_join(_package.name + ".part")
	DirAccess.make_dir_recursive_absolute(unfinished)
	for name in reader.get_files():
		if name != name.get_file():
			continue  # a region has no folders
		var file := FileAccess.open(unfinished.path_join(name), FileAccess.WRITE)
		if file == null or not file.store_buffer(reader.read_file(name)):
			_problem = "nicht genug Platz"
			break
	reader.close()
	if _problem == "" and DirAccess.rename_absolute(unfinished, root.path_join(_package.name)) != OK:
		_problem = "Ordner nicht schreibbar"


func _give_up(reason: String) -> void:
	_request = null
	changed.emit("%s fehlt noch (%s). Der nächste Start versucht es wieder." % [_package.title, reason])


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
