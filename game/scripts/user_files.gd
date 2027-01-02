class_name UserFiles
extends RefCounted
## Folder for settings and flight reports. The test pilot uses its own, so it never touches real ones.

static var folder := "user://"


## Each scenario has a folder of its own, so several can run at the same time.
static func use_test_folder(scenario: String) -> void:
	folder = "user://test/" + scenario.validate_filename()
	for part: String in [folder, folder.path_join("inav")]:
		DirAccess.make_dir_recursive_absolute(part)
		for file in DirAccess.get_files_at(part):
			if file != "process.txt":  # names a firmware that a killed run left behind
				DirAccess.remove_absolute(part.path_join(file))


static func path(file: String) -> String:
	return folder.path_join(file)
