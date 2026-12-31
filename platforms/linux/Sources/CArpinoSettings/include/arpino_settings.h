#pragma once
#ifdef __cplusplus
extern "C" {
#endif

// Each validated patch, undo or redo is a single save. Free every reply.
typedef char *(*ArpinoSettingsUpdate)(void *editor, const char *patch);
// -1 reads, 0 turns off, 1 turns on. Always returns what was read back.
// -2 is an uninstalled copy, -1 is an entry managed outside Arpino.
typedef int (*ArpinoLoginUpdate)(int request);
// The editor reads the selected path, compiles it and holds the reviewed
// replacement. Apply takes only the single-use review ID. Free every reply.
typedef enum {
    ARPINO_FILE_IMPORT, ARPINO_FILE_RESTORE, ARPINO_FILE_EXPORT, ARPINO_FILE_APPLY, ARPINO_FILE_CANCEL
} ArpinoFileOperation;
typedef char *(*ArpinoSettingsFiles)(void *editor, ArpinoFileOperation operation, const char *argument);
// Called only for the tray's child, before creating any Qt threads.
int arpino_settings_attach(int owner_pid);
int arpino_guide_run(int argc, char **argv);
int arpino_permissions_run(int argc, char **argv);
int arpino_settings_run(int argc, char **argv, const char *initial,
                        ArpinoSettingsUpdate update,
                        ArpinoSettingsFiles files, void *editor, ArpinoLoginUpdate login);

#ifdef __cplusplus
}
#endif
