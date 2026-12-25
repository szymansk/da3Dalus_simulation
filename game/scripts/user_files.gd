class_name UserFiles
extends RefCounted
## Folder for settings and flight reports. The test pilot uses its own, so it never touches real ones.

static var folder := "user://"


static func use_test_folder() -> void:
	folder = "user://test"
	DirAccess.make_dir_recursive_absolute(folder)
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))


static func path(file: String) -> String:
	return folder.path_join(file)
