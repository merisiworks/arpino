#!/usr/bin/python3 -I
"""window-check.py <arpino-selftest> [picture directory]. Needs PyGObject,
GTK 4, AT-SPI, KWin and kscreen-doctor. With --displays, libei sends clicks
and Left Shift only to the private virtual compositor. No kernel input devices are opened."""
import runpy
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time

if sys.argv[1:2] == ["--displays"]:
    here = Path(__file__).resolve()
    os.execv(here.with_name("nested-kwin.sh"), ["nested-kwin.sh", "--test-displays", str(here),
                                                "--inside-displays", *sys.argv[2:]])

multi = sys.argv[1:2] == ["--inside-displays"]
if not multi and sys.argv[1:2] != ["--inside"]:
    here = Path(__file__).resolve()
    os.environ.update(XKB_DEFAULT_LAYOUT="us,de,fr", XKB_DEFAULT_VARIANT="", XKB_DEFAULT_OPTIONS="")
    os.execv(here.with_name("nested-kwin.sh"), ["nested-kwin.sh", str(here), "--inside", *sys.argv[1:]])

assert os.environ["WAYLAND_DISPLAY"].startswith("arpino-nested-")
os.environ.update(LC_ALL="C.UTF-8", LANGUAGE="C")  # Names of GTK's own window controls.
access = runpy.run_path(str(Path(__file__).with_name("accessible-session.py")))
Atspi = access["Atspi"]

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, GLib, Gtk

program = Path(sys.argv[2]).resolve()
pictures = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else None
if not multi:
    subprocess.run([program, "--legend-check"], check=True, timeout=5)

def spin(seconds):
    # A real GTK application answers AT-SPI on its main loop. Polling here
    # adds a sleep to every synchronous bus exchange and can turn even this
    # small test window into a slow, labels-only application.
    loop = GLib.MainLoop()
    GLib.timeout_add(round(seconds * 1000), lambda: loop.quit() or False)
    loop.run()

def read_status(process, expected):
    until = time.monotonic() + 7
    while not select.select([process.stdout], [], [], 0)[0] and time.monotonic() < until:
        spin(0.002)
    assert select.select([process.stdout], [], [], 0)[0], "self-test did not respond"
    line = process.stdout.readline()
    print(line.decode().strip(), flush=True)
    data = json.loads(line)
    assert data["result"] == expected, (expected, data)
    return data["detail"]

def capture(name, output=None):
    subprocess.run([screenshot, name, *([output] if output else [])], check=True, timeout=5)

def check_click(process, stage, disable, clicks):
    # The helper only accepts the test KWin process on this private bus.
    extend = stage.startswith("range")
    command = [pointer, "--range"] if extend else [pointer]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0) as device:
        try:
            assert select.select([device.stdout], [], [], 3)[0] and device.stdout.readline() == b"ready\n"
            process.stdin.write((stage + "\n").encode())
            position = read_status(process, "move")
            device.stdin.write(f"move {position}\n".encode())
            read_status(process, "arrived")
            if stage == "click-disable":
                disable()
            process.stdin.write(b"continue\n")
            if extend:
                read_status(process, "shift-down")
                device.stdin.write(b"shift-down\n")
                if stage == "range-disable":
                    read_status(process, "shift-ready")
                    disable()
                    process.stdin.write(b"changed\n")
            if stage == "click-disable":
                read_status(process, "cancel")
                device.stdin.write(b"cancel\n")
            elif stage != "range-disable":
                read_status(process, "down")
                device.stdin.write(b"down\n")
                read_status(process, "up")
                device.stdin.write(b"up\n")
            if extend:
                read_status(process, "shift-up")
                device.stdin.write(b"shift-up\n")
                if stage == "range-disable":
                    read_status(process, "cancel")
            assert select.select([device.stdout], [], [], 3)[0] and device.stdout.readline() == b"done\n"
            assert device.wait(timeout=2) == 0
            # A failed final gate can stop the helper before it reads "done".
            # Read the failure here so a broken pipe cannot hide the reason.
            read_status(process, "confirm")
            spin(0.15)
            expected = {"click": ["First"], "range": [(edge, 1, Gdk.ModifierType.SHIFT_MASK)
                                                        for edge in ("pressed", "released")]}
            assert clicks == expected.get(stage, []), (stage, clicks)
            process.stdin.write(b"done\n")
        finally:
            if device.poll() is None:
                device.kill()

def check(stage, change, mode="window", output=None, clicks=None):
    command = [program, f"--{mode}-check"]
    if output:
        command = [program, "--quick-monitor-check" if mode == "quick" else "--monitor-check", output]
        other = "Virtual-1" if output == "Virtual-0" else "Virtual-0"
        before = Path(work) / "before.png"
        untouched = Path(work) / "other.png"
        capture(before, output)
        capture(untouched, other)
    with subprocess.Popen(command, stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, bufsize=0) as process:
        try:
            read_status(process, "shown")
            if pictures or output:
                spin(0.25)
                shown = (pictures or Path(work)) / f"{mode}-{stage}.png"
                capture(shown, output)
                if output:
                    after = Path(work) / "other-shown.png"
                    capture(after, other)
                    assert before.read_bytes() != shown.read_bytes(), f"no overlay on {output}"
                    assert untouched.read_bytes() == after.read_bytes(), f"unexpected overlay on {other}"
            if clicks is not None:
                check_click(process, stage, change, clicks)
            else:
                change()
                if mode == "quick":
                    spin(0.15)
                    process.stdin.write((stage + "\n").encode())
            read_status(process, "passed")
            assert process.wait(timeout=3) == 0
        finally:
            if process.poll() is None:
                process.kill()

def panel(width, height):
    window = Gtk.Window()
    window.set_title("Window Grid test")
    window.set_default_size(width, height)
    window.set_child(Gtk.Label(label="Window Grid"))
    return window

def check_guide():
    # The cover window below belongs to this very GLib loop. Walking its
    # accessibility tree synchronously would block its own replies.
    desktop = Atspi.get_desktop(0)
    app = None
    def control(role, name):
        nonlocal app
        end = time.monotonic() + 4
        while time.monotonic() < end:
            spin(0.025)
            if not app:
                for i in range(desktop.get_child_count()):
                    candidate = desktop.get_child_at_index(i)
                    if candidate and candidate.get_process_id() != os.getpid():
                        app = candidate
                        break
            if app and (result := access["find"](app, role, name)):
                return result
        raise RuntimeError(f"Missing {role}: {name}")

    with subprocess.Popen([program, "--guide-check"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, bufsize=0) as process:
        try:
            read_status(process, "shown")
            control("label", "Find buttons and links")
            access["activate"](control("button", "Not now"))
            target = control("button", "Practice button")
            control("label", "Preview only")
            spin(0.2)
            rect = target.get_extents(Atspi.CoordType.WINDOW)
            assert rect.width > 100 and rect.height > 40
            process.stdin.write(f"{rect.x + rect.width // 2} {rect.y + rect.height // 2}\n".encode())
            aimed = "On target. Press Escape to close the grid."
            control("label", aimed)
            cover = panel(1024, 768)
            cover.present()
            spin(0.25)
            process.stdin.write(b"covered\n")
            control("label", "Watch the mark as the grid narrows.")
            # Expose the guide while the other process still owns focus.
            cover.set_default_size(280, 180)
            spin(0.2)
            position(20)
            process.stdin.write(b"uncovered\n")
            read_status(process, "targeted")
            cover.close()
            spin(0.3)
            process.stdin.write(b"again\n")
            control("label", aimed)
            process.stdin.write(b"hide\n")
            control("label", "Try a real click")
            access["activate"](control("button", "Skip guide"))
            access["activate"](control("button", "Close"))
            read_status(process, "passed")
            assert process.wait(timeout=3) == 0
        finally:
            if process.poll() is None:
                process.kill()
    spin(0.15)

def check_header():
    window = panel(820, 530)
    header = Gtk.HeaderBar()
    header.set_decoration_layout(":minimize,maximize,close")
    window.set_titlebar(header)
    window.present()
    spin(0.45)
    # Reuse the old Close location for Maximize. Stale labels must never
    # authorize the new occupants, even when all of them are buttons.
    check("header", lambda: header.set_decoration_layout(":minimize,maximize"), mode="quick")
    window.close()
    spin(0.2)

def check_controls(stage, output=None):
    window = Gtk.Window()
    window.set_title("Quick Mode test")
    window.set_default_size(800, 500)
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=22)
    extend = stage.startswith("range")
    clicks = [] if extend or stage in ("click", "click-disable") else None
    first = Gtk.Button(label="First")
    for widget in (first, Gtk.Button(label="Second"), Gtk.Entry(), Gtk.CheckButton(label="Enable"),
                   Gtk.Switch(), Gtk.Button(label="Disabled", sensitive=False)):
        if clicks is not None and isinstance(widget, Gtk.Button):
            widget.connect("clicked", lambda button: clicks.append(button.get_label()))
        box.append(widget)
    if stage != "rename" and not extend:
        box.append(Gtk.PasswordEntry())
    rows = Gtk.ListBox()
    labels = [("Selectable row", True), ("Disabled row", False)]
    if extend:
        # A list that uses a click for selection. The GTK default activates
        # rows on one click and skips the range-selection gesture.
        rows.set_activate_on_single_click(False)
        rows.set_selection_mode(Gtk.SelectionMode.MULTIPLE)
        labels = [("First row", True), ("Middle row", True), ("Last row", True)]
        capture_press = Gtk.GestureClick()
        capture_press.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        for edge in ("pressed", "released"):
            capture_press.connect(edge, lambda gesture, n, x, y, edge=edge: clicks.append(
                (edge, gesture.get_current_button(),
                 gesture.get_current_event_state() & Gtk.accelerator_get_default_mod_mask())))
        rows.add_controller(capture_press)
    for label, sensitive in labels:
        row = Gtk.ListBoxRow(sensitive=sensitive)
        row.set_child(Gtk.Label(label=label, height_request=34))
        rows.append(row)
    box.append(rows)
    window.set_child(box)
    window.present()
    spin(0.55)
    if output:
        # Give the positive and negative cases distinct destinations so each
        # readback must observe a change, even on the same virtual desktop.
        position(2088 if stage.endswith("-disable") else 2100)
    if extend:
        first_row = rows.get_row_at_index(0)
        first_row.grab_focus()
        rows.select_row(first_row)
        spin(0.12)
        assert rows.get_selected_rows() == [first_row]

    def change():
        if stage == "move":
            first.set_margin_top(24)
        elif stage == "replace":
            box.remove(first)
            box.prepend(Gtk.Button(label="First"))
        elif stage == "rename":
            first.set_label("Other")
        elif extend:
            rows.get_row_at_index(2).set_sensitive(False)
        else:
            first.set_sensitive(False)
            rows.get_row_at_index(0).set_sensitive(False)

    if stage in ("disable", "rename", "right-control"):
        # Exercise the same KWin and AT-SPI adapters as the current listener.
        with subprocess.Popen([program, "--public-controls", stage], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, bufsize=0) as current:
            try:
                read_status(current, "shown")
                change()
                spin(0.18)
                current.stdin.write(b"changed\n")
                read_status(current, "passed")
                assert current.wait(timeout=3) == 0
            finally:
                if current.poll() is None:
                    current.kill()
        first.set_label("First")
        first.set_sensitive(True)
        rows.get_row_at_index(0).set_sensitive(True)
        spin(0.18)
    check(stage, change, mode="quick", output=output, clicks=clicks)
    if extend:
        selected = [row.get_index() for row in rows.get_selected_rows()]
        assert selected == ([0, 1, 2] if stage == "range" else [0]), (stage, selected)
        if pictures:
            capture(pictures / f"gtk-{stage}.png", output)
    window.close()
    spin(0.15)

def position(x):
    # Only move this test's own GTK window on the private session bus.
    script = Path(work) / "place.js"
    script.write_text(f"""
        const w = workspace.activeWindow;
        if (w && Number(w.pid) === {os.getpid()}) {{
            const g = w.frameGeometry;
            w.frameGeometry = {{x: {x}, y: 60, width: g.width, height: g.height}};
        }}
    """)
    call = ["busctl", "--user", "call", "org.kde.KWin"]
    scripting = [*call, "/Scripting", "org.kde.kwin.Scripting"]
    result = subprocess.check_output([*scripting, "loadScript", "ss", script, "test-placement"], text=True)
    try:
        subprocess.run([*call, "/Scripting/Script" + result.split()[1], "org.kde.kwin.Script", "run"],
                       check=True, timeout=5)
        spin(0.35)
    finally:
        subprocess.check_call([*scripting, "unloadScript", "s", "test-placement"], stdout=subprocess.DEVNULL)

def check_displays():
    assert Path(os.environ["XDG_RUNTIME_DIR"]) == Path.home() / "run"
    def configure(*options):
        subprocess.run(["kscreen-doctor", *options], check=True, timeout=10)
        spin(0.4)
    configure("output.Virtual-0.position.0,0", "output.Virtual-1.scale.1.45", "output.Virtual-1.position.1920,0")
    window = panel(790, 470)
    window.present()
    spin(0.55)
    position(510)
    check("left", lambda: position(2100), output="Virtual-0")
    check("right", lambda: position(1610), output="Virtual-1")
    subprocess.run([program, "--monitor-check", "spanning"], check=True, timeout=5)
    position(510)
    check("other-rescaled", lambda: configure("output.Virtual-1.scale.1.25"), output="Virtual-0")
    window.close()
    spin(0.2)
    configure("output.Virtual-1.scale.1.45")
    check_controls("right-control", output="Virtual-1")
    check_controls("click", output="Virtual-1")
    check_controls("click-disable", output="Virtual-1")
    print("PASS   GTK received exactly one confirmed click through the overlay and no stale click", flush=True)
    check_controls("range", output="Virtual-1")
    check_controls("range-disable", output="Virtual-1")
    print("PASS   GTK extended the selection across three rows and refused a row disabled with Shift held", flush=True)
    print("PASS   Mixed-scale displays, placement, overlap and layout revocation", flush=True)

with tempfile.TemporaryDirectory() as work:
    if pictures or multi:
        screenshot = Path(work) / "screenshot"
        source = Path(__file__).with_name("screenshot.c")
        flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "cairo", "libsystemd"], text=True)
        subprocess.run(["cc", "-o", screenshot, source, *flags.split()], check=True)
    if pictures:
        pictures.mkdir(parents=True, exist_ok=True)
    if multi:
        pointer = Path(work) / "virtual-click"
        source = Path(__file__).with_name("virtual-click.c")
        flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "libei-1.0", "libsystemd"], text=True)
        subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", "-o", pointer, source, *flags.split()], check=True)
        check_displays()
    else:
        check_guide()
        check_header()
        check_controls("disable")
        window = panel(1160, 760)
        window.present()
        spin(0.6)
        check("resize", lambda: window.set_default_size(920, 580))
        subprocess.run(["kscreen-doctor", "output.1.scale.1.45"], check=True, timeout=10)
        spin(0.6)
        other = panel(720, 440)
        check("focus", other.present)
        spin(0.3)
        check("close", other.close)
        window.close()
        check_guide()
        check_controls("move")
        check_controls("replace")
        check_controls("rename")
