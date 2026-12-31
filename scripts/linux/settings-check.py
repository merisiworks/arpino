#!/usr/bin/python3 -I
"""settings-check.py <arpino-settings> [picture directory]. A real, isolated
Qt window. Only the private accessibility connection drives its controls."""
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import time

here = Path(__file__).resolve()
if sys.argv[1:2] != ["--inside"]:
    os.execv(here.with_name("nested-kwin.sh"), ["nested-kwin.sh", str(here), "--inside", *sys.argv[1:]])

assert os.environ["WAYLAND_DISPLAY"].startswith("arpino-nested-")
access = runpy.run_path(str(here.with_name("accessible-session.py")))
find, activate = access["find"], access["activate"]
import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, GLib

program = Path(sys.argv[2]).resolve()
pictures = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else None
directory = Path(os.environ["XDG_CONFIG_HOME"]) / "arpino"
settings = directory / "config.json"
assert not settings.exists()
assert Path.home() == directory.parent.parent
os.chdir(Path.home())
desktop = Atspi.get_desktop(0)

def wait(test, timeout=3):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        while GLib.MainContext.default().iteration(False):
            pass
        if result := test():
            return result
        time.sleep(0.015)
    raise RuntimeError("Qt did not update in time")

def control(role, name):
    return wait(lambda: find(desktop, role, name))

def pane(name):
    activate(control("list item", name))
    control("label", name)
    time.sleep(0.1)
    if pictures:
        subprocess.run([screenshot, pictures / f"settings-{name.lower().replace(' ', '-')}.png"], check=True)

def button(name):
    return control("button", name)

def enabled(node):
    return node.get_state_set().contains(Atspi.StateType.ENABLED)

def checked(node):
    return node.get_state_set().contains(Atspi.StateType.CHECKED)

def choose(name, path, exporting=False):
    activate(button(name))
    dialog = control("dialog", name)
    access["choose_file"](dialog, path, wait, exporting)
    wait(lambda: not find(desktop, "dialog", name))

def file_status(text):
    wait(lambda: text in control("label", "Configuration file status").get_description())

def capture(name):
    if pictures:
        # Let KWin finish animating the previous editor or chooser away.
        time.sleep(0.45)
        subprocess.run([screenshot, pictures / f"settings-{name}.png"], check=True)

exported = Path.home() / "My settings.json"
mac = Path.home() / "Mac layout.json"

def permissions():
    # The private Wayland session is available, the input devices and login
    # service are absent. Neither a first check nor a refresh may write settings.
    command = ["bwrap", "--bind", "/", "/", "--dev", "/dev", "--dir", "/dev/input", "--die-with-parent",
               program.with_name("arpino"), "--check", "--window"]
    with subprocess.Popen(command) as window:
        try:
            dialog = control("dialog", "Check Permissions")
            refresh = button("Check Again")
            labels = ("Keyboard and pointer access", "Virtual input", "Wayland displays", "Pointer position",
                      "Lock screen and sleep", "Desktop tools", "Configuration",
                      "Pointer Actions are saved off. A new launch starts in preview.")

            def completed_report(previous):
                # Check Again is asynchronous. The old summary and enabled
                # button can still be present when the accessibility action
                # returns. Qt builds a fresh page of labels for each result.
                try:
                    if not enabled(refresh) or not find(dialog, "label", "3 checks need attention"):
                        return None
                    first = find(dialog, "label", labels[0])
                    if not first or first == previous:
                        return None
                    if all(find(dialog, "label", text) for text in labels[1:]):
                        return first
                except GLib.Error:
                    # An object from the outgoing page was removed mid-read.
                    return None

            previous = wait(lambda: completed_report(None), 8)
            capture("permissions")
            activate(refresh)
            wait(lambda: completed_report(previous), 8)
            activate(button("Close"))
            assert window.wait(timeout=3) == 0
            assert not settings.exists() and not (directory / "pointer-actions.json").exists()
            assert not (directory / "getting-started.json").exists()
        finally:
            if window.poll() is None:
                window.kill()
    print("PASS   Read-only permission check and refresh report missing hardware and login service", flush=True)

def login_setting():
    from gi.repository import GioUnix
    # The test home lives inside nested-kwin.sh. Generate and inspect the
    # desktop files only. No generated unit is loaded, enabled or run.
    assert Path.home() == Path(os.environ["XDG_RUNTIME_DIR"]).parent
    data = Path.home() / 'App data 100% "$test" \\storage'
    env = dict(os.environ, XDG_DATA_HOME=str(data), XDG_CONFIG_DIRS=str(Path.home() / "system"))
    desktop_id = "works.merisi.arpino.desktop"
    login = directory.parent / "autostart" / desktop_id
    menu = data / "applications" / desktop_id
    assert not login.exists()
    subprocess.run([here.with_name("install.sh"), program.parent], env=env, check=True, stdout=subprocess.DEVNULL)
    assert not login.exists() and GioUnix.DesktopAppInfo.new_from_filename(str(menu))
    for enable in (True, False):
        with subprocess.Popen([data / "arpino/arpino-settings"], env=env) as window:
            try:
                toggle = control("check box", "Open Arpino at login")
                assert enabled(toggle) and checked(toggle) != enable
                activate(toggle)
                wait(lambda toggle=toggle, enable=enable: checked(toggle) == enable and login.exists() == enable)
                if enable:
                    capture("login")
                    assert login.stat().st_mode & 0o777 == 0o600
                    assert GioUnix.DesktopAppInfo.new_from_filename(str(login))
                    subprocess.run(["desktop-file-validate", menu, login], env=env, check=True)
                    generator = Path("/usr/lib/systemd/user-generators/systemd-xdg-autostart-generator")
                    outputs = [Path.home() / name for name in ("normal", "early", "late")]
                    for folder in outputs:
                        folder.mkdir()
                    subprocess.run([generator, *outputs], env=env, check=True, timeout=5)
                    units = [path for folder in outputs for path in folder.glob("*arpino*@autostart.service")]
                    assert len(units) == 1 and "--at-login" in units[0].read_text()
                assert not enabled(button("Undo"))
                activate(button("Close"))
                assert window.wait(timeout=3) == 0
            finally:
                if window.poll() is None:
                    window.kill()
    assert not settings.exists() and not (directory / "pointer-actions.json").exists()
    subprocess.run([here.with_name("uninstall.sh")], env=env, check=True, stdout=subprocess.DEVNULL)
    print("PASS   Installed login opt-in, literal paths, desktop validation, private generator and removal", flush=True)

def transfer(window):
    current = settings.read_bytes()
    linux = json.loads(current)
    backups = [f.read_bytes() for f in (directory / "backups").glob("*.json")]
    pane("General")
    assert enabled(button("Export Configuration"))
    choose("Export Configuration", exported, True)
    wait(exported.exists)
    assert json.loads(exported.read_bytes()) == linux and exported.stat().st_mode & 0o777 == 0o600
    copy = exported.read_bytes()
    choose("Export Configuration", exported, True)
    file_status("already exists")
    assert exported.read_bytes() == copy and settings.read_bytes() == current
    source = here.parents[2] / "platforms/linux/Tests/Fixtures/config-v1.macos.default.json"
    data = json.loads(source.read_bytes())
    data["activation"]["modifier"] = "rightOption"
    data["quickActivation"]["modifier"] = "rightCommand"
    data["appearance"]["backdrop"]["masterOpacity"] = 0.75
    mac.write_text(json.dumps(data))
    choose("Restore Exported Configuration", mac)
    file_status("Use Import Configuration")
    print("PASS   Export saved layout to a new private file and refuse overwrite or full Mac restore", flush=True)
    choose("Import Configuration", mac)
    control("dialog", "Review Configuration Import")
    capture("import")
    activate(button("Cancel"))
    file_status("cancelled")
    assert [f.read_bytes() for f in (directory / "backups").glob("*.json")] == backups and settings.read_bytes() == current
    choose("Import Configuration", mac)
    approved = button("Apply Import")
    mac.write_text(json.dumps(data) + "\n")
    activate(approved)
    file_status("changed after review")
    assert [f.read_bytes() for f in (directory / "backups").glob("*.json")] == backups and settings.read_bytes() == current
    print("PASS   Cancel and stale selection both leave the original and backups alone", flush=True)
    choose("Import Configuration", mac)
    activate(button("Apply Import"))
    assert window.wait(timeout=3) == 0
    saved = json.loads(settings.read_bytes())
    assert saved["shortcuts"]["pause"] == linux["shortcuts"]["pause"]
    assert saved["shortcuts"]["grid"] == "tap rightOption" and saved["shortcuts"]["quickMode"] == "tap rightControl"
    assert saved["appearance"]["opacity"] == 0.75 and json.loads(mac.read_bytes()) == data
    assert current in [f.read_bytes() for f in (directory / "backups").glob("*.json")]
    assert not (directory / "pointer-actions.json").exists()
    print("PASS   Approved Mac import maps tap keys, preserves Linux pause and backs up the exact file", flush=True)

def restore(window, recovery):
    title = "Restore Arpino Settings" if recovery else "Arpino Settings"
    wait(lambda: control("dialog", title).get_process_id() == window.pid)
    if recovery:
        assert not find(desktop, "button", "Import Configuration")
        assert not find(desktop, "button", "Export Configuration")
        capture("recovery")
    current = settings.read_bytes()
    choose("Restore Exported Configuration", exported)
    control("dialog", "Review Configuration Restore")
    if recovery:
        capture("restore")
    assert settings.read_bytes() == current
    activate(button("Restore Configuration"))
    assert window.wait(timeout=3) == 0
    assert settings.read_bytes() == exported.read_bytes()
    assert current in [f.read_bytes() for f in (directory / "backups").glob("*.json")]
    assert json.loads(settings.read_bytes())["controls"]["moveToOnlyControl"] is False
    assert not (directory / "pointer-actions.json").exists()

def legacy_actions():
    legacy = json.loads((program.parent / "config-v1.linux.default.json").read_bytes())
    legacy["platformProfile"] = "windows"
    legacy["activation"]["trigger"] = "doubleTap"
    legacy["dragControl"]["gesture"] = "hold"
    legacy.pop("inOverlayActions")
    settings.write_text(json.dumps(legacy))
    original = settings.read_bytes()
    with subprocess.Popen([program]) as window:
        try:
            wait(lambda: control("dialog", "Arpino Settings").get_process_id() == window.pid)
            activate(control("list item", "Appearance"))
            assert checked(control("check box", "Blur behind grid"))
            activate(control("list item", "Actions"))
            assert enabled(button("Use Recommended Layout")) and not enabled(button("Undo"))
            capture("legacy")
            assert settings.read_bytes() == original
            activate(control("list item", "Shortcuts"))
            activate(button("Restore Opening Defaults"))
            wait(lambda: enabled(button("Undo")))
            saved = json.loads(settings.read_bytes())
            assert saved["shortcuts"]["grid"] == "tap rightControl" and saved["drag"]["gesture"] == "hold"
            assert original in [p.read_bytes() for p in (directory / "backups").glob("*.json")]
            assert not (directory / "pointer-actions.json").exists()
            activate(button("Close"))
            assert window.wait(timeout=3) == 0
        finally:
            if window.poll() is None:
                window.kill()
    print("PASS   Legacy layout upgrades only after an edit, preserving the drag key and exact backup", flush=True)

def desktop_accessibility():
    # Only the throwaway bus started by accessible-session.py. Keep Qt on
    # this bus even when the desktop property itself is off.
    assert access["bus"].startswith("unix:path=" + os.environ["XDG_RUNTIME_DIR"] + "/")
    def status():
        value = subprocess.check_output(["busctl", "--user", "get-property", "org.a11y.Bus",
                                         "/org/a11y/bus", "org.a11y.Status", "IsEnabled"], text=True)
        assert value.strip() in ("b true", "b false")
        return value.strip() == "b true"

    original = status()
    for current in (original, not original):
        with subprocess.Popen([program]) as window:
            try:
                wait(lambda: control("dialog", "Arpino Settings").get_process_id() == window.pid)
                box = control("check box", "Enable desktop accessibility")
                wait(lambda: enabled(box) and checked(box) == current)
                confirm = "Turn Off Accessibility" if current else "Enable Accessibility"
                activate(box)
                button(confirm)
                cancel = button("Cancel")
                wait(lambda: access["focused_default"](cancel))
                activate(cancel)
                wait(lambda: not find(desktop, "button", confirm))
                assert status() == checked(box) == current
                activate(box)
                activate(button(confirm))
                wait(lambda: enabled(box) and checked(box) != current and status() != current)
                assert not enabled(button("Undo")) and not settings.exists()
                assert not (directory / "pointer-actions.json").exists()
                activate(button("Close"))
                assert window.wait(timeout=3) == 0
            finally:
                if window.poll() is None:
                    window.kill()
    assert status() == original
    print("PASS   Desktop accessibility follows the session, with confirmation and no profile writes", flush=True)

def test(window):
    wait(lambda: control("dialog", "Arpino Settings").get_process_id() == window.pid)
    assert not enabled(button("Undo"))
    wait(lambda: control("dialog", "Arpino Settings").get_state_set().contains(Atspi.StateType.ACTIVE))
    pane("General")
    assert not enabled(control("check box", "Open Arpino at login"))
    assert enabled(button("Import Configuration")) and enabled(button("Restore Exported Configuration"))
    assert enabled(button("Export Configuration")) and not enabled(button("Open Settings Folder"))
    before = Path.home() / "Default settings.json"
    choose("Export Configuration", before, True)
    wait(before.exists)
    defaults = json.loads(before.read_bytes())
    assert defaults["shortcuts"]["grid"] == "tap rightControl"
    assert defaults["appearance"] == {"translucent": False}
    assert not settings.exists() and not enabled(button("Undo"))
    print("PASS   Export defaults without writing the active settings file", flush=True)
    guidance = directory / "guidance.json"
    guided = control("radio button", "Guided")
    exact = control("radio button", "Off")
    move = control("check box", "Move the pointer to the only control in the chosen cell")
    assert checked(guided) and checked(move) and not checked(exact) and not guidance.exists()
    activate(move)
    wait(lambda: settings.exists() and not checked(move))
    assert enabled(button("Open Settings Folder"))
    first = settings.read_bytes()
    assert json.loads(first)["controls"]["moveToOnlyControl"] is False
    activate(exact)
    wait(lambda: checked(exact) and not enabled(move))
    assert json.loads(settings.read_bytes())["controls"] == {"guided": False, "moveToOnlyControl": False}
    activate(button("Undo"))
    wait(lambda: checked(guided) and enabled(move) and settings.read_bytes() == first)
    activate(button("Redo"))
    wait(lambda: checked(exact) and not enabled(move))
    activate(guided)
    wait(lambda: enabled(move) and not checked(move))
    assert not guidance.exists() and not (directory / "pointer-actions.json").exists()
    print("PASS   Automatic saves and undo/redo update guidance without granting pointer access", flush=True)
    pane("Shortcuts")
    subprocess.run([program.with_name("arpino-selftest"), "--qt-quick-check"], check=True, timeout=5)
    for name in ("Actions", "Grid keys", "Movement", "Free Mode keys", "Appearance"):
        pane(name)
    assert not find(desktop, "label", "Shortcuts")
    hints = control("check box", "Show on-screen hints")
    assert checked(hints)
    before = settings.read_bytes()
    activate(hints)
    wait(lambda: not checked(hints))
    assert json.loads(settings.read_bytes())["appearance"]["hints"] is False
    pane("General")
    assert enabled(button("Import Configuration")) and enabled(button("Restore Exported Configuration"))
    pane("Shortcuts")
    assert not find(desktop, "check box", "Show on-screen hints")
    pane("Appearance")
    assert not checked(hints)
    default = control("check box", "Arpino")
    contrast = control("check box", "Preview high contrast")
    assert checked(default) and not checked(contrast)
    activate(button("Undo"))
    wait(lambda: checked(hints) and settings.read_bytes() == before)
    print("PASS   Pane navigation, inactive controls, save and exact undo", flush=True)
    blur = control("check box", "Blur behind grid")
    assert not checked(blur)
    activate(blur)
    wait(lambda: checked(blur) and json.loads(settings.read_bytes())["appearance"]["translucent"] is True)
    activate(button("Undo"))
    wait(lambda: not checked(blur) and settings.read_bytes() == before)
    print("PASS   Grid blur starts off, can be enabled and returns to the original file on undo", flush=True)
    animation = control("check box", "UI animations")
    replay = button("Replay opening")
    assert checked(animation) and enabled(replay)
    activate(replay)
    assert settings.read_bytes() == before
    kde = directory.parent / "kdeglobals"
    assert kde.parent.parent == Path(os.environ["XDG_RUNTIME_DIR"]).parent
    original = kde.read_bytes() if kde.exists() else None
    try:
        kde.write_text("[KDE]\nAnimationDurationFactor=0\n")
        activate(replay)
        wait(lambda: not enabled(replay))
        assert checked(animation) and settings.read_bytes() == before
    finally:
        if original is None:
            kde.unlink()
        else:
            kde.write_bytes(original)
    activate(contrast)
    wait(lambda: checked(contrast) and enabled(replay))
    print("PASS   Replay observes Plasma Instant without changing the file", flush=True)
    assert settings.read_bytes() == before
    previous = default
    for name in ("Monochrome", "Solarized Light", "Solarized Dark", "Dracula", "Gorp", "Terminal"):
        swatch = control("check box", name)
        activate(swatch)
        control("label", "Colorway · " + name)
        assert checked(swatch) and not checked(previous) and enabled(button("Undo"))
        assert json.loads(settings.read_bytes())["appearance"]["colorway"] == name[0].lower() + name[1:].replace(" ", "")
        previous = swatch
    if pictures:
        subprocess.run([screenshot, pictures / "settings-high-contrast.png"], check=True)
    print("PASS   All seven colorways are accessible and save just the selected palette", flush=True)
    glow = control("check box", "Rainbow edge glow")
    assert checked(glow)
    activate(glow)
    wait(lambda: not checked(glow))
    activate(animation)
    wait(lambda: not checked(animation) and not enabled(replay))
    activate(hints)
    wait(lambda: not checked(hints))
    data = json.loads(settings.read_bytes())
    assert data["appearance"] == {
        **defaults["appearance"], "hints": False, "colorway": "terminal", "edgeGlow": False, "animations": False
    }
    assert not (directory / "pointer-actions.json").exists()
    print("PASS   Changes save only affected fields and leave Pointer Actions alone", flush=True)
    transfer(window)

with tempfile.TemporaryDirectory() as tmp:
    if pictures:
        pictures.mkdir(parents=True, exist_ok=True)
        screenshot = Path(tmp) / "screenshot"
        flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "cairo", "libsystemd"], text=True)
        subprocess.run(["cc", "-o", screenshot, here.with_name("screenshot.c"), *flags.split()], check=True)
    permissions()
    login_setting()
    desktop_accessibility()
    for run in ("edit", "restore", "recovery"):
        if run == "recovery":
            settings.write_text("{ damaged")
        with subprocess.Popen([program]) as window:
            try:
                if run == "edit":
                    test(window)
                else:
                    restore(window, run == "recovery")
            finally:
                if window.poll() is None:
                    window.kill()
    print("PASS   Restore the full export over good or damaged settings, retaining guidance and backups", flush=True)
    legacy_actions()
