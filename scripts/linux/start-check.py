#!/usr/bin/python3 -I
"""start-check.py [--welcome] <arpino>: runs Arpino inside a private desktop.

/dev/input is an empty folder for it, so it sees no keyboard; the KWin, both
buses with the login service and lock screen on them, the settings and the
runtime folder are throw-away ones. Checks what the self-test cannot: starting,
which login it belongs to, the lock screen, sleep, the tray icon and its menu and
who may use it, a second start, reading a changed settings file, and quitting.
That KWin has no input devices, so a stand-in on the bus says it has Arpino's.
--welcome also removes /dev/uinput to test first launch without access.
Needs bubblewrap, python-gobject and GdkPixbuf."""
import fcntl, json, os, runpy, select, shutil, signal, socket, subprocess, sys, tempfile, time
from pathlib import Path

welcome_only = sys.argv[1:2] == ["--welcome"]
if welcome_only:
    del sys.argv[1]
if len(sys.argv) == 2:
    # /dev/input is hidden, but uinput devices still appear on the host.
    # Keep the host's instance lock in this parent until the private desktop
    # exits. The welcome-only case has no uinput access.
    if not welcome_only and (runtime := os.environ.get("XDG_RUNTIME_DIR")):
        lock = os.open(os.path.join(runtime, "arpino.lock"),
                       os.O_RDWR | os.O_CREAT | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Quit Arpino before the startup checks. They use host uinput.", file=sys.stderr)
            sys.exit(3)
    work = tempfile.mkdtemp(prefix="arpino-start-")
    try:
        for name in ("run", "config", "cache", "data", "state"):
            os.mkdir(f"{work}/{name}", 0o700)
        with open(f"{work}/bus.conf", "w") as f:
            f.write('<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" '
                    '"http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd"><busconfig><type>session</type>'
                    f'<listen>unix:path={work}/run/bus</listen><auth>EXTERNAL</auth><policy context="default">'
                    '<allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/>'
                    '</policy></busconfig>')
        env = {k: v for k, v in os.environ.items() if k not in ("DISPLAY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET", "DBUS_SESSION_BUS_ADDRESS", "AT_SPI_BUS_ADDRESS")}
        env.update(HOME=work, DBUS_SYSTEM_BUS_ADDRESS=f"unix:path={work}/run/no-system-bus",
                   XDG_RUNTIME_DIR=f"{work}/run", XDG_CONFIG_HOME=f"{work}/config", XDG_CACHE_HOME=f"{work}/cache",
                   XDG_DATA_HOME=f"{work}/data", XDG_STATE_HOME=f"{work}/state")
        # Both launches share one private user namespace, just as they do
        # on the desktop. The listener must be able to stat the new exe.
        devices = ["--unshare-pid", "--proc", "/proc", "--dev", "/dev"] if welcome_only else []
        mode = ["--welcome"] if welcome_only else []
        sys.exit(subprocess.run(
            ["bwrap", "--dev-bind", "/", "/", *devices, "--tmpfs", "/dev/input", "--die-with-parent",
             "timeout", "90", "dbus-run-session", f"--config-file={work}/bus.conf", "--",
             sys.executable, "-I", os.path.realpath(__file__), *mode, os.path.realpath(sys.argv[1]), work], env=env).returncode)
    finally:
        shutil.rmtree(work)

import gi
gi.require_version("Gio", "2.0")
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf, Gio, GLib

arpino, work = sys.argv[1:]
if (not any(line.split()[4] == "/dev/input" and " - tmpfs " in line
            for line in Path("/proc/self/mountinfo").read_text().splitlines()) or os.listdir("/dev/input")
        or os.environ.get("XDG_RUNTIME_DIR") != work + "/run"):
    sys.exit("the test needs a private runtime and empty tmpfs over /dev/input")
failures = 0

# PyGObject reports callback exceptions without failing the process. Count
# those too, including errors in a stand-in after the main assertion passed.
def callback_error(kind, value, trace):
    global failures
    failures += 1
    sys.__excepthook__(kind, value, trace)
sys.excepthook = callback_error

def report(name, ok, detail):
    global failures
    failures += not ok
    print(json.dumps({"check": name, "detail": detail, "result": "passed" if ok else "FAILED"},
                     ensure_ascii=False), flush=True)

bus = Gio.bus_get_sync(Gio.BusType.SESSION)
loop = GLib.MainContext.default()

def wait(until, seconds=5):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        while loop.iteration(False):
            pass
        look_for_devices()
        try:
            value = until()
        except GLib.Error as error:
            # Qt can remove a dialog between enumerating it and asking
            # for its role. Retry the entire observation, even for absence.
            if error.domain != "atspi_error":
                raise
            value = None
        if value:
            return value
        # This thread also answers KWin and logind queries. Sleeping here
        # stalls each of the twelve sequential device checks on Resume.
        # Keep serving D-Bus during the interval between observations.
        pump = GLib.MainLoop.new(loop, False)
        GLib.timeout_add(10, pump.quit)
        pump.run()
    return None

# A stand-in for KWin's list of open input devices.
device_xml = Gio.DBusNodeInfo.new_for_xml(
    '<node><interface name="org.kde.KWin.InputDevice"><property name="vendor" type="u" access="read"/>'
    '<property name="product" type="u" access="read"/><property name="enabled" type="b" access="read"/>'
    '</interface></node>')
accepts, kwin_devices = [True], {}
turns = [None]  # or a list: KWin shuts each device when it is asked about the next
def fact(event, facts, name):
    if name == "enabled" and turns[0] is not None:
        if event not in turns[0]:
            turns[0].append(event)
        return GLib.Variant("b", event == turns[0][-1])
    return facts[name]
def look_for_devices():
    there = {}
    for event in os.listdir("/sys/class/input"):
        try:
            with open(f"/sys/class/input/{event}/device/phys") as f:
                if event.startswith("event") and f.read().startswith("works.merisi.arpino/"):
                    there[event] = {name: GLib.Variant("u", int(open(f"/sys/class/input/{event}/device/id/{name}").read(), 16))
                                    for name in ("vendor", "product")} | {"enabled": GLib.Variant("b", True)}
        except OSError:
            pass
    for event in [e for e in kwin_devices if not accepts[0] or there.get(e) != kwin_devices[e][0]]:
        bus.unregister_object(kwin_devices.pop(event)[1])
    for event, facts in there.items():
        if accepts[0] and event not in kwin_devices:
            kwin_devices[event] = (facts, bus.register_object(
                f"/org/kde/KWin/InputDevice/{event}", device_xml.interfaces[0], None,
                lambda c, s, path, i, p, event=event, facts=facts: fact(event, facts, p)))

# A stand-in for the system tray.
items, notes = [], []
watcher = Gio.DBusNodeInfo.new_for_xml(
    '<node><interface name="org.kde.StatusNotifierWatcher"><method name="RegisterStatusNotifierItem">'
    '<arg type="s" direction="in"/></method></interface><interface name="org.freedesktop.Notifications">'
    '<method name="Notify"><arg type="s" direction="in"/><arg type="u" direction="in"/><arg type="s" direction="in"/>'
    '<arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="as" direction="in"/>'
    '<arg type="a{sv}" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="out"/>'
    '</method></interface></node>')

def called(connection, sender, path, interface, method, arguments, invocation):
    if method == "Notify":
        notes.append(arguments.unpack()[3:5])
        invocation.return_value(GLib.Variant("(u)", (1,)))
    else:
        items.append((sender, arguments.unpack()[0]))
        invocation.return_value(None)

bus.register_object("/StatusNotifierWatcher", watcher.interfaces[0], called)
bus.register_object("/org/freedesktop/Notifications", watcher.interfaces[1], called)
Gio.bus_own_name_on_connection(bus, "org.kde.StatusNotifierWatcher", 0)
Gio.bus_own_name_on_connection(bus, "org.freedesktop.Notifications", 0)

# Stand-ins for the login service and the lock screen.
logind = Gio.DBusNodeInfo.new_for_xml(
    '<node><interface name="org.freedesktop.login1.Manager"><method name="GetSession"><arg type="s" direction="in"/>'
    '<arg type="o" direction="out"/></method><method name="Inhibit"><arg type="s" direction="in"/>'
    '<arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/>'
    '<arg type="h" direction="out"/></method><property name="PreparingForSleep" type="b" access="read"/></interface><interface name="org.freedesktop.login1.Session">'
    '<property name="User" type="(uo)" access="read"/><property name="Type" type="s" access="read"/>'
    '<property name="Class" type="s" access="read"/><property name="Active" type="b" access="read"/>'
    '<property name="LockedHint" type="b" access="read"/></interface><interface name="org.freedesktop.login1.User">'
    '<property name="Display" type="(so)" access="read"/></interface><interface name="org.freedesktop.ScreenSaver">'
    '<method name="GetActive"><arg type="b" direction="out"/></method></interface></node>')
root = "/org/freedesktop/login1"
uid = os.getuid()
user = f"{root}/user/_{uid}"
def login(kind="wayland", owner=uid, group="user"):
    return {"User": ("(uo)", (owner, user)), "Type": ("s", kind), "Class": ("s", group),
            "Active": ("b", True), "LockedHint": ("b", False)}
sessions = {"desk": login(), "shell": login("tty"), "other": login(owner=uid + 1), "second": login()}
display = ["desk"]
covered = [False]
preparing = [False]  # a sleep is under way, by the word of the login service

held_back = []  # for each promise that sleep waits: a pipe that ends when it is given up
def sleep_may_begin():
    return all(select.select([end], [], [], 0)[0] for end in held_back)

def get_session(connection, sender, path, interface, method, arguments, invocation):
    if method == "Inhibit":
        end, theirs = os.pipe()
        held_back.append(end)
        invocation.return_value_with_unix_fd_list(GLib.Variant("(h)", (0,)), Gio.UnixFDList.new_from_array([theirs]))
        return
    name = arguments.unpack()[0]
    if name in sessions:
        invocation.return_value(GLib.Variant("(o)", (f"{root}/session/{name}",)))
    else:
        invocation.return_dbus_error("org.freedesktop.login1.NoSuchSession", "none")

bus.register_object(root, logind.interfaces[0], get_session, lambda *a: GLib.Variant("b", preparing[0]))
for name in sessions:
    bus.register_object(f"{root}/session/{name}", logind.interfaces[1], None,
                        lambda c, s, path, i, p: GLib.Variant(*sessions[path.split("/")[-1]][p]))
bus.register_object(user, logind.interfaces[2], None,
                    lambda *a: GLib.Variant("(so)", (display[0], f"{root}/session/{display[0]}")))
answer_after = [0]  # milliseconds the lock screen takes to say whether it is up
def get_active(*a):
    say = lambda: a[-1].return_value(GLib.Variant("(b)", (covered[0],)))
    if answer_after[0]:
        GLib.timeout_add(answer_after[0], lambda: bool(say()))
    else:
        say()
bus.register_object("/ScreenSaver", logind.interfaces[3], get_active)
def own(name):
    return Gio.bus_own_name_on_connection(bus, name, 0)
names = {name: own(name) for name in ("org.freedesktop.login1", "org.freedesktop.ScreenSaver",
                                     "org.kde.KWin", "org.kde.keyboard")}
layout_xml = Gio.DBusNodeInfo.new_for_xml("""<node><interface name="org.kde.KeyboardLayouts">
    <method name="getLayout"><arg type="u" direction="out"/></method>
    <signal name="layoutChanged"><arg type="u"/></signal>
    </interface></node>""")
keyboard_group = [0]
bus.register_object("/Layouts", layout_xml.interfaces[0], lambda *args: args[-1].return_value(
    GLib.Variant("(u)", (keyboard_group[0],))))
def use_group(index):
    keyboard_group[0] = index
    bus.emit_signal(None, "/Layouts", "org.kde.KeyboardLayouts", "layoutChanged", GLib.Variant("(u)", (index,)))
portal = runpy.run_path(os.path.join(os.path.dirname(__file__), "shortcut-portal.py"))["Portal"](bus)

def ask(owner, path, interface, method, arguments, kind=None):
    # Answering Arpino's own questions meanwhile.
    done = []
    bus.call(owner, path, interface, method, arguments, kind, 0, 3000, None, lambda source, result: done.append(result))
    wait(lambda: done, 4)
    return bus.call_finish(done[0]).unpack()

def item(owner, name):
    return ask(owner, "/StatusNotifierItem", "org.freedesktop.DBus.Properties", "Get",
               GLib.Variant("(ss)", ("org.kde.StatusNotifierItem", name)))[0]

def desktop_accessibility():
    return ask("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Get",
               GLib.Variant("(ss)", ("org.a11y.Status", "IsEnabled")))[0]

def check_mark(owner, description, *, solid=False, dark=False, warning=False):
    """Read the actual StatusNotifierItem, including its straight-alpha ARGB bytes."""
    images = item(owner, "IconPixmap")
    sizes = {w for w, h, pixels in images if w == h and len(pixels) == 4 * w * h}
    if not {16, 22, 24, 32, 44, 48, 64} <= sizes:
        report(description, False, f"Missing tray sizes, received {sorted(sizes)}")
        return
    pixels = next(p for w, h, p in images if w == h == 44)
    def color(x, y):
        i = 4 * (y * 44 + x)
        return pixels[i:i + 4]
    def ink(x, y, opacity):
        a, r, g, b = color(x, y)
        return abs(a - opacity) <= 2 and r == g == b and (r < 45 if dark else r > 250)
    dots = [(20, 4), (10, 6), (16, 11), (27, 10), (10, 17), (17, 21), (11, 26)]
    ok = ink(29, 28, 255) and all(ink(x, y, 255 if solid else 89) for x, y in dots)
    a, r, g, b = color(11, 37)
    ok = ok and ((a == 255 and r > 220 and b < g < 120) if warning else a == 0)
    detail = f"{sorted(sizes)} px, {'solid' if solid else 'dimmed'} dots"
    if solid and not dark and not warning:
        # The 44 px sample fits the Mac menu bar template at its native 2x size.
        asset = Path(__file__).resolve().parents[2] / "Resources/MenuBarIcon@2x.png"
        template = GdkPixbuf.Pixbuf.new_from_file(str(asset))
        assert template.get_width() == 28 and template.get_height() == 40 and template.get_has_alpha()
        mask = template.get_pixels()[3::4]
        # Compare white coverage, ignoring the contrasting edge on Linux.
        error = 0
        for y in range(44):
            for x in range(44):
                target = mask[(y - 2) * 28 + x - 8] if 8 <= x < 36 and 2 <= y < 42 else 0
                a, r, _, _ = color(x, y)
                error += abs(a * r / 255 - target)
        ok = ok and error < 0.08 * sum(mask)
        detail += f", {error / sum(mask):.1%} coverage difference from Mac StatusIcon"
    report(description, ok, detail)

def menu(owner):
    path = item(owner, "Menu")
    _, (_, _, children) = ask(owner, path, "com.canonical.dbusmenu", "GetLayout", GLib.Variant("(iias)", (0, -1, [])))
    return path, [(c[0], c[1].get("label", "—"), c[1].get("enabled", True)) for c in children]

def welcome_checks(command, access, desktop):
    """Exercise a real installed copy without a way to create input devices."""
    assert not os.path.exists("/dev/uinput") and Path.home() == Path(work)
    directory = Path(work) / "config/arpino"
    marker = directory / "getting-started.json"
    login = directory.parent / "autostart/works.merisi.arpino.desktop"
    installed = Path(work) / "data/arpino/arpino"
    env = dict(os.environ, XDG_SESSION_TYPE="wayland", XDG_CURRENT_DESKTOP="KDE",
               XDG_CONFIG_DIRS=str(Path(work) / "system"))
    subprocess.run([Path(__file__).with_name("install.sh"), Path(arpino).parent],
                   env=env, check=True, stdout=subprocess.DEVNULL)

    def control(role, name):
        node = wait(lambda: access["find"](desktop, role, name))
        assert node, (role, name)
        return node

    def press(name):
        access["activate"](control("button", name))

    # Use the same menu entry and exact opt-in the real launcher checks.
    editor = subprocess.Popen([installed.with_name("arpino-settings")], env=env)
    try:
        access["activate"](control("check box", "Open Arpino at login"))
        assert wait(login.exists)
        press("Close")
        assert wait(lambda: editor.poll() == 0)
    finally:
        if editor.poll() is None:
            editor.kill()
            editor.wait()
    assert not marker.exists()
    for scenario in ("login", "locked", "sleeping", "inactive", "first", "again", "damaged"):
        items.clear()
        covered[0] = scenario == "locked"
        preparing[0] = scenario == "sleeping"
        sessions["desk"]["Active"] = ("b", scenario != "inactive")
        if scenario == "damaged":
            marker.write_text("{broken")
        args = ["--at-login"] if scenario == "login" else []
        process = subprocess.Popen([*command[:-1], installed, *args], env=env)
        try:
            owner = wait(lambda: items and items[0][0])
            assert owner, (scenario, process.poll())
            def choose_item(name, owner=owner):
                path, lines = menu(owner)
                key = next(i for i, label, enabled in lines if enabled and label == name)
                ask(owner, path, "com.canonical.dbusmenu", "Event",
                    GLib.Variant("(isvu)", (key, "clicked", GLib.Variant("i", 0), 0)))
            if scenario in ("login", "locked", "sleeping", "inactive"):
                shown = wait(lambda: marker.exists() or access["find"](desktop, "dialog", "Getting Started with Arpino"), 0.55)
                report(f"{scenario} launch leaves the first offer pending", not shown and process.poll() is None,
                       "No automatic window or preference write")
                if scenario == "sleeping":
                    report("Starting asleep promptly releases the sleep inhibitor",
                           bool(held_back and wait(sleep_may_begin)), "No active output")
            else:
                if scenario != "first":
                    shown = wait(lambda: access["find"](desktop, "dialog", "Getting Started with Arpino"), 0.55)
                    report(f"No repeated welcome on restart ({scenario})", not shown, "Tray available")
                    choose_item("Getting Started…")
                control("label", "Find buttons and links")
                if scenario == "first":
                    enable = "Enable Desktop Accessibility…"
                    press(enable)
                    control("button", "Enable Accessibility")
                    cancel = control("button", "Cancel")
                    assert wait(lambda: access["focused_default"](cancel))
                    access["activate"](cancel)
                    assert wait(lambda: not access["find"](desktop, "button", "Enable Accessibility"))
                    press("Not now")
                    control("label", "Check desktop access")
                    report("Declining discovery still reaches device setup", desktop_accessibility() is False,
                           "Cancel and Not now leave the desktop alone")
                    press("Back")
                    press(enable)
                    press("Enable Accessibility")
                control("label", "Desktop accessibility is on for your account.")
                control("label", "Choose Next to check device access before trying the grid or Quick Mode.")
                assert desktop_accessibility() is True
                assert not access["find"](desktop, "button", "Enable Desktop Accessibility…")
                assert not access["find"](desktop, "check box", "Enable desktop accessibility")
                press("Next")
                control("label", "Check desktop access")
                lines = menu(owner)[1]
                protected = not any(enabled and label == "Turn On Pointer Actions" for _, label, enabled in lines)
                report(f"Missing uinput permits guidance and blocks output ({scenario})",
                       protected and not (directory / "pointer-actions.json").exists()
                       and not access["find"](desktop, "button", "Practice button"), "No practice click offered")
                if scenario == "first":
                    assert json.loads(marker.read_bytes()) == {"version": 1, "automaticOffersSuppressed": True}
                    press("Check Permissions…")
                    control("label", "Virtual input")
                    control("label", "Desktop accessibility is on. Apps choose which controls to expose.")
                    press("Close")
                    assert wait(lambda: not access["find"](desktop, "dialog", "Check Permissions"))
                    control("label", "Check desktop access")
                    report("First welcome opens Check Permissions without a listener",
                           not (directory / "config.json").exists(), "No layout saved")
                if scenario == "damaged":
                    assert marker.read_text() == "{broken"
                press("Skip guide")
                control("label", "Keep the shortcuts handy")
                press("Close")
                assert wait(lambda: not access["find"](desktop, "dialog", "Getting Started with Arpino"))
            choose_item("Quit Arpino")
            assert wait(lambda process=process: process.poll() == 0)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()

# On a bus of its own, where it may have its name.
kwin = subprocess.Popen(["dbus-run-session", "--", "kwin_wayland", "--virtual", "--width", "1920", "--height", "1080", "--no-lockscreen",
                         "--no-global-shortcuts", "--socket", "arpino-start"],
                        stdout=open(f"{work}/kwin.log", "w"), stderr=subprocess.STDOUT, start_new_session=True,
                        env=dict(os.environ, XKB_DEFAULT_LAYOUT="us,de,fr", XKB_DEFAULT_VARIANT="", XKB_DEFAULT_OPTIONS=""))
app = None
try:
    if not wait(lambda: os.path.exists(f"{work}/run/arpino-start"), 10):
        sys.exit("the test KWin did not start")
    time.sleep(1)
    os.environ.update(WAYLAND_DISPLAY="arpino-start", QT_QPA_PLATFORM="wayland")
    access = runpy.run_path(os.path.join(os.path.dirname(__file__), "accessible-session.py"))
    desktop = access["Atspi"].get_desktop(0)
    command = ["/usr/bin/env", "WAYLAND_DISPLAY=arpino-start",
               "DBUS_SYSTEM_BUS_ADDRESS=" + os.environ["DBUS_SESSION_BUS_ADDRESS"],
               "XDG_SESSION_ID=shell", arpino]
    seen = subprocess.run(command[:-1] + ["ls", "-A", "/dev/input"], capture_output=True, text=True)
    if seen.returncode or seen.stdout.strip():
        sys.exit("the keyboards could not be hidden; nothing was started")
    if welcome_only:
        # This bus has no automatic service activation. Use the private
        # account's preferences for the confirmed change in Getting Started.
        if Path("/usr/lib/dconf-service").exists():
            access["launch"]("/usr/lib/dconf-service")
            access["wait_for"]("--user", "ca.desrt.dconf")
        welcome_checks(command, access, desktop)
        sys.exit(1 if failures else 0)
    # Which login? A wrong answer would follow the wrong lock screen.
    def refuses(session, shown):
        display[0] = shown
        words = ["XDG_SESSION_ID=" + session if w == "XDG_SESSION_ID=shell" else w for w in command]
        process = subprocess.Popen(words, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        ended = wait(lambda: process.poll() is not None, 8)
        if not ended:
            process.kill()
            time.sleep(1)
        return (process.communicate()[0].strip().splitlines() or ["it started"])[0] if ended and process.returncode else None
    reasons = [refuses("second", "desk"), refuses("shell", "other"), refuses("shell", "shell")]
    display[0] = "desk"
    report("does not start for an unclear login", all(reasons), json.dumps(
        dict(zip(["two desktops", "another person's", "only a remote shell"], reasons, strict=True)), ensure_ascii=False))
    notes.clear()
    items.clear()

    log = open(f"{work}/arpino.log", "w+")
    begun = time.monotonic()
    app = subprocess.Popen(command, stdout=log, stderr=log)
    found = wait(lambda: items and items[0][0])
    report("starts and shows its tray icon", bool(found) and app.poll() is None,
           f"after {(time.monotonic() - begun) * 1000:.0f} ms" if found else open(log.name).read())
    if found:
        def guide_ui(role, name):
            return wait(lambda: access["find"](desktop, role, name), 3)
        def open_practice():
            assert guide_ui("label", "Find buttons and links")
            assert not access["find"](desktop, "button", "Practice button")
            access["activate"](guide_ui("button", "Not now"))
            return guide_ui("button", "Practice button")
        practice = open_practice()
        marker = Path(work) / "config/arpino/getting-started.json"
        first = practice and guide_ui("label", "Preview only") and guide_ui("label", "Open the grid")
        if first:
            access["activate"](guide_ui("button", "Skip guide"))
            access["activate"](guide_ui("button", "Close"))
        report("First launch offers Getting Started once in preview",
               bool(first and marker.exists() and desktop_accessibility() is False
                    and not (marker.parent / "pointer-actions.json").exists()
                    and wait(lambda: any(label == "Getting Started…" and enabled
                                         for _, label, enabled in menu(found)[1]))),
               "Offer saved before practice, no change to Pointer Actions")
        path, lines = menu(found)
        report("tray menu", len(lines) > 2 and not item(found, "IconName"), json.dumps(
            {"tooltip": item(found, "ToolTip")[2:], "status": item(found, "Status"), "menu": lines}, ensure_ascii=False))
        check_mark(found, "tray shows Arpino's hand with dimmed dots in preview")
        changes = []
        subscription = bus.signal_subscribe(found, "org.kde.StatusNotifierItem", "NewIcon",
            "/StatusNotifierItem", None, Gio.DBusSignalFlags.NONE, lambda *_: changes.append(True))
        palette = Path(work) / "config/kdeglobals"
        for background, dark in (("240,240,240", True), ("32,35,38", False)):
            changes.clear()
            palette.write_text(f"[Colors:Window]\nBackgroundNormal={background}\n")
            bus.emit_signal(None, "/kdeglobals", "org.kde.kconfig.notify", "ConfigChanged",
                            GLib.Variant("(a{saay})", ({"Colors:Window": [b"BackgroundNormal"]},)))
            report("KDE palette change refreshes the tray", bool(wait(lambda: changes, 2)), background)
            check_mark(found, f"tray contrast on {background}", dark=dark)
        bus.signal_unsubscribe(subscription)
        palette.unlink()

        def tip():
            return " ".join(str(part) for part in item(found, "ToolTip")[2:])
        usual = tip()
        def goes(change, back):
            """Whether Arpino closes after `change` and works after `back`."""
            change()
            closed = wait(lambda: tip() != usual, 4) and tip()
            back()
            return closed if closed and wait(lambda: tip() == usual, 4) else None
        def set_fact(name, value):
            sessions["desk"][name] = ("b", value)
            bus.emit_signal(None, f"{root}/session/desk", "org.freedesktop.DBus.Properties", "PropertiesChanged",
                            GLib.Variant("(sa{sv}as)", ("org.freedesktop.login1.Session", {}, [name])))
        def cover(value):
            covered[0] = value
            bus.emit_signal(None, "/ScreenSaver", "org.freedesktop.ScreenSaver", "ActiveChanged",
                            GLib.Variant("(b)", (value,)))
        def vanish(name):
            return lambda: Gio.bus_unown_name(names[name])
        def appear(name):
            return lambda: names.update({name: own(name)})
        for title, change, back in [
            ("locked", lambda: set_fact("LockedHint", True), lambda: set_fact("LockedHint", False)),
            ("lock screen up", lambda: cover(True), lambda: cover(False)),
            ("another login in front", lambda: set_fact("Active", False), lambda: set_fact("Active", True)),
            ("login service gone", vanish("org.freedesktop.login1"), appear("org.freedesktop.login1")),
            ("lock screen service gone", vanish("org.freedesktop.ScreenSaver"), appear("org.freedesktop.ScreenSaver")),
        ]:
            closed = goes(change, back)
            report(f"{title}: closed, then back", bool(closed), json.dumps([usual, closed], ensure_ascii=False))

        # Asleep until the machine says that it is awake, whatever else is read
        # meanwhile, and then not before the lock screen is known.
        def sleeps(value):
            return lambda: bus.emit_signal(None, root, "org.freedesktop.login1.Manager", "PrepareForSleep",
                                           GLib.Variant("(b)", (value,)))
        def stays_closed():
            return not wait(lambda: tip() == usual, 0.7)
        # Then nobody says that the machine is awake. It stays asleep until the
        # person chooses Resume.
        def restart():
            vanish("org.freedesktop.login1")()
            wait(lambda: False, 0.3)
            appear("org.freedesktop.login1")()
        def choose(word):
            chosen = [i for i, label, enabled in menu(found)[1] if word in label and enabled]
            for i in chosen[:1]:
                ask(found, path, "com.canonical.dbusmenu", "Event", GLib.Variant("(isvu)", (i, "clicked", GLib.Variant("i", 0), 0)))
        said_so = []
        def by_hand():
            said_so.append(any("not told that the computer is awake" in label for _, label, _ in menu(found)[1]))
            choose("Resume")
        for title, news, back in [
            ("news of the session", lambda: (set_fact("LockedHint", True), set_fact("LockedHint", False)), sleeps(False)),
            ("the lock screen comes and goes", lambda: (cover(True), cover(False)), sleeps(False)),
            ("a signal that says nothing", lambda: bus.emit_signal(
                None, root, "org.freedesktop.login1.Manager", "PrepareForSleep", GLib.Variant("(s)", ("?",))), sleeps(False)),
            ("the login service starts anew, and a word", restart, sleeps(False)),
            ("the login service starts anew", restart, by_hand),
        ]:
            sleeps(True)()
            closed = wait(lambda: tip() != usual, 4) and stays_closed()
            news()
            kept = stays_closed()
            back()
            report(f"asleep, then {title}", bool(closed) and kept and bool(wait(lambda: tip() == usual, 4)),
                   "closed all the time, and back after waking" if closed and kept else f"closed {bool(closed)}, still {kept}")
        report("and that is said, with the way out", said_so == [True] and menu(found)[1] == lines, "Resume, and the line is gone again")
        # The login service has just started anew and has to be asked again to
        # wait. Then awake for a moment only, while the lock screen is silent.
        waited = [not sleep_may_begin()]
        sleeps(True)()
        waited.append(bool(wait(sleep_may_begin, 1)))
        answer_after[0] = 700
        count = len(held_back)
        sleeps(False)()
        waited.append(bool(wait(lambda: len(held_back) > count and not sleep_may_begin(), 1)))
        sleeps(True)()
        waited.append(bool(wait(sleep_may_begin, 1)))
        answer_after[0] = 0
        sleeps(False)()
        report("sleep waits for Arpino to let go, no longer", waited == [True] * 4 and bool(wait(lambda: tip() == usual, 4)),
               f"held back while awake, let go at each of two sleeps in a row: {waited}")

        # Nobody announces a sleep that began before Arpino did; it is read.
        preparing[0] = True
        set_fact("LockedHint", False)
        closed = wait(lambda: tip() != usual, 4) and stays_closed()
        preparing[0] = False
        sleeps(False)()
        report("a sleep that was not announced", bool(closed) and bool(wait(lambda: tip() == usual, 4)),
               "closed all the time, and back after waking" if closed else "it was not noticed")

        cover(True)
        wait(lambda: tip() != usual, 4)
        sleeps(True)()
        sleeps(False)()
        kept = stays_closed()
        cover(False)
        report("awake with the lock screen up", kept and bool(wait(lambda: tip() == usual, 4)), "closed until it was unlocked")

        # One bad sign is enough; the other questions may take their time. The
        # icon says that it changed as soon as Arpino has let everything go.
        changes = []
        heard = bus.signal_subscribe(found, "org.kde.StatusNotifierItem", "NewToolTip", None, None, 0,
                                     lambda *a: changes.append(time.monotonic()))
        answer_after[0] = 700
        begun = time.monotonic()
        set_fact("Active", False)
        wait(lambda: changes, 4)
        took = (changes[0] - begun) * 1000 if changes else None
        closed = wait(lambda: tip() != usual, 4)
        changes.clear()
        begun = time.monotonic()
        set_fact("Active", True)
        wait(lambda: changes, 4)
        opened = (changes[0] - begun) * 1000 if changes else None
        back = wait(lambda: tip() == usual, 4)
        answer_after[0] = 0
        bus.signal_unsubscribe(heard)
        report("closed before a slow lock screen answers",
               bool(closed) and took is not None and took < 200 and bool(back) and opened is not None and opened >= 690,
               f"closed after {took} ms, open again after {opened} ms; the answer took 700")

        # Asking what works must not touch the Arpino that runs.
        def scripts():
            return sorted(name for name in os.listdir(f"{work}/run") if name.startswith("arpino-cursor"))
        before = scripts()
        def diagnostics(*options):
            check = subprocess.Popen(command + ["--check", *options], stdout=subprocess.PIPE, stderr=log, text=True)
            if not wait(lambda: check.poll() is not None, 10):
                check.kill()
            return check.wait(), check.communicate()[0].strip().splitlines()
        result, said = diagnostics()
        report("--check beside a running Arpino", scripts() == before and len(before) == 1 and app.poll() is None
               and tip() == usual and menu(found)[1] == lines and "Saved Pointer Actions off" in " ".join(said)
               and "Settings and Getting Started are present" in " ".join(said),
               json.dumps({"exit": result, "said": said, "scripts": [before, scripts()]}, ensure_ascii=False))
        code, document = diagnostics("--json")
        summary = json.loads("".join(document))
        checks = {check["title"]: check for check in summary["checks"]}
        report("private access report catches hidden keyboards and omits device names and personal paths",
               code == result == 1 and summary["format"] == 1 and len(checks) == 7 and
               not checks["Keyboard and pointer access"]["ok"] and checks["Wayland displays"]["ok"] and
               not summary["savedPointerActions"] and work not in str(summary) and "Keyboards:" not in str(summary)
               and "Screen " not in str(summary), str(summary))
        access_title = "Check Permissions"
        def permission_control(role, name):
            def find_control():
                dialog = access["find"](desktop, "dialog", access_title)
                if dialog:
                    return access["find"](dialog, role, name)
            return wait(find_control, 5)
        def close_permissions():
            close = permission_control("button", "Close")
            if close:
                access["activate"](close)
            return close and wait(lambda: not access["find"](desktop, "dialog", access_title), 3)
        standalone = subprocess.Popen(command + ["--check", "--window"], stdout=log, stderr=log)
        try:
            no_keyboard = permission_control("label", checks["Keyboard and pointer access"]["detail"])
            closed = close_permissions()
            report("standalone Check Permissions works without access to a keyboard",
                   bool(no_keyboard and closed and wait(lambda: standalone.poll() == 0) and
                        menu(found)[1] == lines and tip() == usual and scripts() == before), tip())
        finally:
            if standalone.poll() is None:
                standalone.kill()
                standalone.wait()

        # A program that is not the tray may look at the menu but not use it.
        stranger = Gio.DBusConnection.new_for_address_sync(
            os.environ["DBUS_SESSION_BUS_ADDRESS"], Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT
            | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)
        answers = []
        everything = [i for i, label, enabled in lines if label != "—" and enabled]
        for i in everything:
            click = GLib.Variant("i", 0)
            for method, arguments in [("Event", GLib.Variant("(isvu)", (i, "clicked", click, 0))),
                                      ("EventGroup", GLib.Variant("(a(isvu))", ([(i, "clicked", click, 0)],)))]:
                try:
                    stranger.call_sync(found, path, "com.canonical.dbusmenu", method, arguments, None, 0, 2000)
                    answers.append(next(label for number, label, _ in lines if number == i))
                except GLib.Error as error:
                    if "Only the system tray" not in error.message:
                        answers.append(error.message)
        time.sleep(0.3)
        report("another program cannot use the menu", not answers and app.poll() is None and menu(found)[1] == lines,
               f"refused {2 * len(everything)} of {2 * len(everything)}" if not answers else f"let through: {answers}")

        def launch_again(args=command):
            second = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            if not wait(lambda: second.poll() is not None, 5):
                second.kill()
                second.wait()
                raise RuntimeError("second launch did not return")
            out, err = second.communicate()
            assert second.returncode == 0 and "already running" in out, (out, err)
            return "Requested Getting Started" in out
        display_socket = os.stat(f"{work}/run/arpino-start")
        with socket.socket(socket.AF_UNIX) as outsider:
            outsider.settimeout(2)
            outsider.connect(f"\0works.merisi.arpino.{os.geteuid()}.{display_socket.st_dev}.{display_socket.st_ino}")
            refused = outsider.recv(1) == b""
        report("the guide rejects a request from an unrelated process",
               refused and menu(found)[1] == lines, tip())
        # Even a byte-for-byte copy must leave the current app in charge.
        copy = shutil.copy2(arpino, f"{work}/other-arpino")
        mismatch = not launch_again([*command[:-1], copy])
        report("a different installation reports the existing tray app",
               bool(mismatch and wait(lambda: notes, 2) and menu(found)[1] == lines), str(notes))
        notes.clear()
        delivered = launch_again()
        practice = open_practice() if delivered else None
        if practice:
            access["activate"](guide_ui("button", "Skip guide"))
            done = guide_ui("label", "Keep the shortcuts handy")
            same = launch_again()
            wait(lambda: False, 0.2)
            current = guide_ui("label", "Keep the shortcuts handy")
            same = same and current and done and practice.get_process_id() == current.get_process_id()
            access["activate"](guide_ui("button", "Close"))
        report("a second launch opens Getting Started and preserves an existing step",
               bool(practice and same and wait(lambda: menu(found)[1] == lines, 3) and not notes
                    and app.poll() is None and tip() == usual), f"accepted {delivered}, notifications {notes}")

        settings = f"{work}/config/arpino/config.json"
        with open(settings + ".new", "w") as f:
            f.write("{ this is not a settings file")
        os.rename(settings + ".new", settings)
        broken = wait(lambda: (lambda now: now if now != lines else None)(menu(found)[1]), 5)
        report("a broken settings file is noticed", bool(broken) and app.poll() is None,
               json.dumps([l for l in broken or [] if l not in lines], ensure_ascii=False))
        check_mark(found, "tray warning leaves the hand and seven dots visible", warning=True)
        _, said = diagnostics()
        report("--check reports disabled pointer output and leaves a broken file untouched",
               "Your settings are invalid or unreadable. A new launch keeps Pointer Actions off." in " ".join(said)
               and open(settings).read() == "{ this is not a settings file", " ".join(said[-3:]))
        os.remove(settings)
        good = wait(lambda: menu(found)[1] == lines, 5)
        report("and forgotten once it is gone", bool(good), "the menu is as before" if good else json.dumps(menu(found)[1]))

        # Replacing the whole directory invalidates the old inotify watch.
        # Leave it absent past the normal debounce, then change the new copy.
        folder = Path(settings).parent
        previous = folder.with_name("previous-settings")
        folder.rename(previous)
        wait(lambda: False, 0.5)
        shutil.copytree(previous, folder)
        Path(settings).write_text("{ this is not a settings file")
        noticed = wait(lambda: menu(found)[1] == broken, 4)
        os.remove(settings)
        recovered = wait(lambda: menu(found)[1] == lines, 4)
        report("automatic reload follows a replacement settings directory",
               bool(noticed and recovered and app.poll() is None), f"noticed {bool(noticed)}, restored {bool(recovered)}")

        def action(name):
            return next((i for i, label, enabled in menu(found)[1] if label == name and enabled), None)
        setup = "Set Up Pause Shortcut…"
        pause_file = f"{work}/config/arpino/pause-shortcut.json"
        initial = not portal.calls and action(setup)
        choose(setup)
        missing = wait(lambda: any("could not identify Arpino" in name for _, name, _ in menu(found)[1]), 2)
        report("missing application menu entry leaves pause available in the tray",
               bool(initial and missing and not portal.calls and action("Pause Arpino")), tip())
        portal.installed = True
        choose(setup)
        refused = wait(lambda: portal.preferred and action(setup), 3)
        report("no shortcut prompt at startup, cancellation stays off",
               bool(initial and refused and not os.path.exists(pause_file) and tip() == usual), str(portal.calls))
        previous = portal.session
        portal.reject = False
        choose(setup)
        def pause_off():
            return action(f"Turn Off Pause Shortcut ({portal.label})")
        bound = wait(pause_off, 3)
        report("preferred pause chord, actual desktop assignment shown",
               bool(bound and portal.preferred == "CTRL+ALT+SHIFT+p" and json.load(open(pause_file)) is True),
               f"{portal.preferred} -> {portal.label}")
        if not bound:
            raise RuntimeError(str(portal.calls) + str(menu(found)[1]))
        portal.tap(session=previous)
        portal.tap(action="unrelated")
        portal.tap(connection=stranger)
        wait(lambda: False, 0.1)
        report("other shortcut, process and expired portal session ignored", tip() == usual, tip())
        portal.key(True)
        paused = wait(lambda: action("Resume Arpino"), 3)
        portal.key(True)
        wait(lambda: False, 0.1)
        once = paused and action("Resume Arpino")
        portal.key(False)
        portal.tap()
        report("pause ignores repeats and resumes with the listener stopped",
               bool(once and wait(lambda: action("Pause Arpino") and tip() == usual, 3)), tip())
        portal.change("Ctrl+Shift+F11")
        report("desktop shortcut reassignment is reflected", bool(wait(pause_off, 2)), portal.label)
        cover(True)
        waiting = wait(lambda: tip() != usual, 3)
        report("lock screen rejects a second launch", bool(waiting and not launch_again() and
               any(label == "Getting Started…" and not enabled for _, label, enabled in menu(found)[1])), tip())
        portal.tap()
        wait(lambda: False, 0.1)
        cover(False)
        report("a shortcut at the lock screen has no effect", bool(waiting and wait(lambda: tip() == usual, 3)), tip())
        def open_settings():
            choose("Settings…")
            shown = wait(lambda: any(label == "Settings Open" and not enabled
                                     for _, label, enabled in menu(found)[1]), 3)
            close = wait(lambda: access["find"](desktop, "button", "Close"), 5)
            return close if shown else None
        def settings_window():
            close = open_settings()
            if close:
                access["activate"](close)
            return close and wait(lambda: action("Settings…"), 3)
        report("Settings returns to listening", bool(settings_window()) and bool(wait(lambda: tip() == usual and
               action("Turn On Pointer Actions"), 3)), tip())
        # Use the editor launched by the real listener. Keep it open long enough
        # for the file watcher to process the save while the lease is still held.
        close = open_settings()
        report("an open editor rejects a second launch", bool(close and not launch_again() and
               action("Getting Started…") and not action("Settings…")), tip())
        def edit_control(role, name):
            element = wait(lambda: access["find"](desktop, role, name), 3)
            if not element:
                raise RuntimeError(f"Missing Settings {role} {name}")
            access["activate"](element)
        guidance_path = f"{work}/config/arpino/guidance.json"
        move_label = "Move the pointer to the only control in the chosen cell"
        def guidance_is(enabled, automatic):
            if not os.path.exists(settings):
                return False
            with open(settings) as saved:
                values = json.load(saved).get("controls", {})
            return (values.get("guided", True), values.get("moveToOnlyControl", True)) == (enabled, automatic)
        exclusive = not action("Turn Off Button Guidance") and not action("Stop Moving to Single Controls")
        edit_control("check box", move_label)
        edit_control("radio button", "Off")
        saved = wait(lambda: guidance_is(False, False), 3)
        access["activate"](close)
        changed = wait(lambda: action("Settings…") and action("Turn On Button Guidance"), 3)
        report("General saves immediately and the tray picks up the new choice on close",
               bool(exclusive and saved and changed and not os.path.exists(guidance_path)), tip())
        close = open_settings()
        edit_control("radio button", "Guided")
        restored = wait(lambda: guidance_is(True, False), 3)
        edit_control("check box", move_label)
        report("Guided keeps the automatic move preference in the same file",
               bool(restored and wait(lambda: guidance_is(True, True), 3) and not os.path.exists(guidance_path)), tip())
        edit_control("list item", "Appearance")
        edit_control("check box", "Terminal")
        edit_control("list item", "Movement")
        def nudge_label(keys):
            return wait(lambda: access["find"](desktop, "check box",
                        f"Also use {keys} while holding Space or another action key"), 3)
        before_group = Path(settings).read_bytes()
        english = nudge_label("W A S D")
        use_group(2)
        french = nudge_label("Z Q S D")
        use_group(0)
        reverted = nudge_label("W A S D")
        report("Settings follows the compositor keyboard layout without writing",
               bool(english and french and reverted and Path(settings).read_bytes() == before_group),
               f"US {bool(english)}, French {bool(french)}, US {bool(reverted)}")
        last_good = f"{work}/config/arpino/config.last-known-good.json"
        def accepted_palette():
            if not os.path.exists(last_good) or not os.path.exists(settings):
                return False
            with open(last_good) as saved, open(settings) as draft:
                return all(json.load(f).get("appearance", {}).get("colorway") == "terminal"
                           for f in (saved, draft))
        held = not action("Pause Arpino") and not action("Turn On Pointer Actions")
        access["activate"](close)
        resumed = wait(lambda: action("Settings…") and action("Turn On Pointer Actions") and tip() == usual, 3)
        accepted = wait(accepted_palette, 5)
        report("Saved edits reload with input suspended until Settings closes",
               bool(accepted and held and resumed and not os.path.exists(f"{work}/config/arpino/pointer-actions.json")),
               f"saved {bool(accepted)}, held {held}, resumed {bool(resumed)}, {tip()}")
        # Close before the file debounce expires. The first available menu must
        # already reflect the new opening binding and its Free Mode conflict.
        close = open_settings()
        with open(settings) as saved:
            original = json.load(saved)
        def replace_layout(layout):
            with open(settings + ".new", "w") as data:
                json.dump(layout, data)
            os.replace(settings + ".new", settings)
        share = "Share a Display for the Loupe…"
        edit_control("check box", "Enlarge the chosen square")
        access["activate"](close)
        offered = wait(lambda: action(share), 3)
        report("choosing the loupe does not request display access", bool(offered and not portal.sharing), tip())
        choose(share)
        asked = wait(lambda: portal.sharing == ["CreateSession", "SelectSources", "Start"], 3)
        report("declining the loupe leaves the regular grid available", bool(asked
               and wait(lambda: action(share) and action("Pause Arpino"), 3)), str(portal.sharing))
        portal.reject_sharing = False
        choose(share)
        waiting = wait(lambda: len(portal.sharing) == 6 and action("Cancel Display Sharing"), 3)
        choose("Pause Arpino")
        stopped = wait(lambda: action("Resume Arpino") and not action("Cancel Display Sharing"), 3)
        choose("Resume Arpino")
        resumed = wait(lambda: action(share), 3)
        report("Pause cancels display sharing and Resume never requests it again",
               bool(waiting and stopped and resumed and len(portal.sharing) == 6), str(portal.sharing))
        replace_layout(original)
        disabled = wait(lambda: not action(share), 3)
        report("turning the loupe off removes display sharing", bool(disabled), tip())
        close = open_settings()
        replace_layout(dict(original, shortcuts=dict(original["shortcuts"], grid="control+shift+M")))
        access["activate"](close)
        def first_available_menu():
            items = menu(found)[1]
            if any(label == "Settings…" and enabled for _, label, enabled in items):
                return items
        after_edit = wait(first_available_menu, 3)
        conflict = any(label == "Free Mode Shortcut (Ctrl+Shift+M in use)" and not enabled
                       for _, label, enabled in after_edit or [])
        replace_layout(original)
        restored = wait(lambda: action("Turn On Free Mode Shortcut (Ctrl+Shift+M)"), 3)
        report("Settings closes with current bindings and tracks a later replacement",
               bool(conflict and restored), f"conflict {conflict}, restored {bool(restored)}")
        def has_configured_free(label):
            return any(item == f"Free Mode Shortcut ({label} in Settings)" and not enabled
                       for _, item, enabled in menu(found)[1])
        replace_layout(dict(original, shortcuts=dict(original["shortcuts"], freeMode="F15")))
        function_key = wait(lambda: has_configured_free("F15"), 3)
        replace_layout(dict(original, shortcuts=dict(original["shortcuts"], freeMode="doubleTap rightCommand")))
        double_tap = wait(lambda: has_configured_free("Double-tap Right Super"), 3)
        replace_layout(original)
        restored = wait(lambda: action("Turn On Free Mode Shortcut (Ctrl+Shift+M)"), 3)
        report("Free Mode in Settings replaces the optional tray shortcut",
               bool(function_key and double_tap and restored), tip())
        # A reviewed import closes the editor itself, independently of the
        # directory watch. Prove the very first tray uses the new bindings.
        source = Path(__file__).resolve().parents[2] / "platforms/linux/Tests/Fixtures/config-v1.macos.default.json"
        shortcut = {"key": "M", "modifiers": ["control", "shift"], "trigger": "press"}
        from_mac = dict(json.loads(source.read_bytes()), activation=shortcut)
        selected = Path(work) / "Mac layout.json"
        selected.write_text(json.dumps(from_mac))
        close = open_settings()
        edit_control("list item", "General")
        edit_control("button", "Import Configuration")
        dialog = wait(lambda: access["find"](desktop, "dialog", "Import Configuration"))
        access["choose_file"](dialog, selected, wait)
        review = wait(lambda: access["find"](desktop, "dialog", "Review Configuration Import"))
        pending = bool(review and not action("Pause Arpino") and not action("Turn On Pointer Actions"))
        edit_control("button", "Apply Import")
        imported = wait(first_available_menu, 5)
        conflict = any(label == "Free Mode Shortcut (Ctrl+Shift+M in use)" and not enabled
                       for _, label, enabled in imported or [])
        accepted = json.loads(Path(settings).read_bytes())
        backed_up = any(json.loads(p.read_bytes()) == original for p in Path(settings).parent.joinpath("backups").glob("*.json"))
        replace_layout(original)
        restored = wait(lambda: action("Turn On Free Mode Shortcut (Ctrl+Shift+M)"), 3)
        report("Mac import holds the Settings lease and resumes with the reviewed shortcut",
               bool(pending and conflict and restored and backed_up and accepted["shortcuts"]["grid"] == "control+shift+M" and
                    not os.path.exists(f"{work}/config/arpino/pointer-actions.json")),
               f"held {pending}, conflict {conflict}, backup {backed_up}, restored {bool(restored)}")
        close = open_settings()
        editing = close and not action("Pause Arpino") and not action("Turn On Pointer Actions")
        portal.tap()
        wait(lambda: False, 0.1)
        cover(True)
        locked = wait(lambda: "not listening" in tip().lower(), 3)
        private_while_locked = not action("Resume Arpino") and not action("Turn On Pointer Actions")
        cover(False)
        wait(lambda: False, 0.5)
        still_editing = not action("Pause Arpino") and not action("Turn On Pointer Actions")
        if close:
            access["activate"](close)
        resumed = wait(lambda: action("Turn On Pointer Actions") and tip() == usual, 4)
        stages = [bool(step) for step in (editing, locked, private_while_locked, still_editing, resumed)]
        report("Settings stays private across lock and unlock", all(stages), f"{stages} {tip()}")
        choose("Pause Arpino")
        paused = wait(lambda: action("Resume Arpino"), 3) and tip()
        report("Settings preserves Pause", bool(paused and settings_window()) and tip() == paused, tip())
        layout_before = os.stat(settings).st_mtime_ns
        choose("Check Permissions…")
        details = permission_control("label", "Your saved settings are valid.")
        original_permissions = bool(details and not action("Check Permissions…") and action("Resume Arpino"))
        refresh = permission_control("button", "Check Again")
        if refresh:
            access["activate"](refresh)
        current = permission_control("label", "Pointer Actions are saved off. A new launch starts in preview.")
        closed = close_permissions()
        report("refreshing Check Permissions preserves Pause and the saved layout",
               bool(original_permissions and refresh and current and closed and wait(lambda: action("Check Permissions…"))
                    and tip() == paused and action("Resume Arpino") and os.stat(settings).st_mtime_ns == layout_before),
               tip())
        choose("Resume Arpino")
        wait(lambda: tip() == usual, 3)
        turn_on = "Turn On Pointer Actions"
        turn_off = "Turn Off Pointer Actions"
        choice = f"{work}/config/arpino/pointer-actions.json"
        on_id = action(turn_on)
        report("preview on first launch", bool(on_id) and "Pointer Actions off" in tip()
               and not os.path.exists(choice), tip())
        direct_on = "Turn On Free Mode Shortcut (Ctrl+Shift+M)"
        direct_off = "Turn Off Free Mode Shortcut (Ctrl+Shift+M)"
        direct_file = f"{work}/config/arpino/free-shortcut.json"
        optional = action(direct_on) and not os.path.exists(direct_file)
        choose(direct_on)
        report("direct Free Mode is opt-in", bool(optional and wait(lambda: action(direct_off), 3))
               and json.load(open(direct_file)) is True and not os.path.exists(choice), tip())
        choose("Getting Started…")
        def guide_control(role, name):
            return wait(lambda: access["find"](desktop, role, name), 3)
        target = open_practice()
        preview = guide_control("label", "Preview only")
        report("Getting Started opens in preview and keeps listening", bool(target and preview and
               action(turn_on) and tip() == usual and not os.path.exists(choice)), tip())
        check = guide_control("button", "Check Permissions…")
        if check:
            access["activate"](check)
        details = permission_control("label", "Your saved settings are valid.")
        returned = close_permissions() and guide_control("label", "Open the grid")
        report("Check Permissions returns to the same guide step in preview",
               bool(details and returned and action(turn_on) and tip() == usual and not os.path.exists(choice)), tip())
        auto_off = "Stop Moving to Single Controls"
        auto_on = "Move to Single Controls"
        guided_off = "Turn Off Button Guidance"
        guided_on = "Turn On Button Guidance"
        default_guidance = action(guided_off) and action(auto_off)
        choose(auto_off)
        highlight_only = wait(lambda: action(auto_on), 3)
        choose(guided_off)
        exact = wait(lambda: action(guided_on), 3)
        report("Guided defaults and highlight-only choice", bool(default_guidance and highlight_only and exact)
               and not action(auto_on) and not os.path.exists(choice) and not os.path.exists(guidance_path)
               and guidance_is(False, False), tip())
        choose(turn_on)
        off_id = wait(lambda: action(turn_off), 3)
        prior = os.stat(last_good).st_mtime_ns
        _, said = diagnostics()
        report("--check describes a saved opt-in without rewriting the accepted layout",
               "Saved Pointer Actions on" in " ".join(said) and "Your settings are valid" in " ".join(said)
               and os.stat(last_good).st_mtime_ns == prior, " ".join(said[-4:]))
        report("Pointer Actions enabled and saved", bool(off_id) and off_id != on_id and "Pointer Actions on" in tip()
               and os.path.exists(choice) and json.load(open(choice)) is True, tip())
        check_mark(found, "live tray matches the Mac menu bar mark", solid=True)
        guide_on = guide_control("label", "Pointer Actions on")
        skip = guide_control("button", "Skip guide")
        if skip:
            access["activate"](skip)
        close = guide_control("button", "Close")
        if close:
            access["activate"](close)
        report("Getting Started follows Pointer Actions and can be skipped", bool(guide_on and skip and close
               and wait(lambda: action("Getting Started…"), 3) and action(turn_off)), tip())
        if on_id and off_id:
            def click_id(i):
                ask(found, path, "com.canonical.dbusmenu", "Event",
                    GLib.Variant("(isvu)", (i, "clicked", GLib.Variant("i", 0), 0)))
            click_id(on_id)
            group, = ask(found, path, "com.canonical.dbusmenu", "GetGroupProperties",
                         GLib.Variant("(aias)", ([off_id, on_id], [])))
            label, = ask(found, path, "com.canonical.dbusmenu", "GetProperty",
                         GLib.Variant("(is)", (off_id, "label")))
            report("the menu names actions across updates", action(turn_off) == off_id and label == turn_off
                   and len(group) == 1 and group[0][0] == off_id, f"on {on_id}, off {off_id}")

        # A rejected edit does not disable a working configuration or its clicks.
        accepted_layout = json.loads(Path(settings).read_text())
        replace_layout({"version": -1})
        warning = wait(lambda: "check configuration" in tip().lower(), 4)
        check_mark(found, "configuration warning preserves live dots", solid=True, warning=True)
        replace_layout(accepted_layout)
        repaired = wait(lambda: "ready" in tip() and action(turn_off), 4)
        report("repair clears the configuration warning with clicks still on",
               bool(warning and repaired), tip())
        close = open_settings()
        check_mark(found, "Settings preserves the live mark", solid=True)
        helper = close and close.get_process_id()
        choose("Check Permissions…")
        access_saved = permission_control("label", "Pointer Actions are saved on. A new launch can move and click when ready.")
        choose("Quit")
        code = wait(lambda: (app.poll() is not None) and [app.returncode], 5)
        report("Quit in the tray", code == [0], f"exit code {code}")
        report("Quit closes the Settings window", bool(helper and wait(
               lambda: not access["find"](desktop, "dialog", "Arpino Settings"), 3)), f"helper {helper}")
        report("Check Permissions shows saved opt-in and closes with the tray", bool(access_saved and wait(
               lambda: not access["find"](desktop, "dialog", access_title), 3)), "Both tools owned by the tray")

        def start():
            """Another Arpino, and its icon."""
            before = {owner for owner, _ in items}
            process = subprocess.Popen(command, stdout=log, stderr=log)
            return process, wait(lambda: [owner for owner, _ in items if owner not in before])[0]
        def program():
            return app.pid
        app, found = start()
        report("Pointer Actions restored after listening starts", bool(wait(lambda: action(turn_off), 3)), tip())
        report("Restart with saved Pointer Actions leaves Getting Started closed",
               bool(action("Getting Started…") and not access["find"](desktop, "dialog", "Getting Started with Arpino")),
               tip())
        restored = wait(pause_off, 3)
        portal.tap()
        paused = wait(lambda: action("Resume Arpino"), 3)
        check_mark(found, "pause dims only the seven dots")
        portal.tap()
        live = wait(lambda: action(turn_off) and action("Pause Arpino"), 3)
        check_mark(found, "resume restores the solid dots", solid=True)
        report("pause shortcut restored without a new chooser", bool(restored and paused and live)
               and portal.calls[-2:] == ["CreateSession", "ListShortcuts"], str(portal.calls))
        portal.change("")
        missing = wait(lambda: action("Keep Pause Shortcut Off at Next Launch"), 3)
        check_mark(found, "a shortcut warning leaves live Pointer Actions visible", solid=True, warning=True)
        choose("Keep Pause Shortcut Off at Next Launch")
        report("desktop unbind and disable keep the tray available",
               bool(missing and wait(lambda: action(setup) and action(turn_off), 3))
               and json.load(open(pause_file)) is False, tip())
        direct_restored = wait(lambda: action(direct_off), 3)
        choose(direct_off)
        report("direct Free Mode restored then disabled independently", bool(direct_restored and
               wait(lambda: action(direct_on), 3) and action(turn_off)) and json.load(open(direct_file)) is False, tip())
        restored = action(guided_on)
        choose(guided_on)
        remembered = wait(lambda: action(auto_on), 3)
        report("Guided remembers highlight-only after restart", bool(restored and remembered and action(turn_off)), tip())
        choose(auto_on)
        report("single-control movement can be restored", bool(wait(lambda: action(auto_off), 3))
               and guidance_is(True, True), tip())
        choose(turn_off)
        off = wait(lambda: action(turn_on), 3)
        if off and off_id:
            click_id(off_id)
        report("turning off returns to preview and keeps it", bool(off) and tip() == usual and action(turn_on) == on_id
               and os.path.exists(choice) and json.load(open(choice)) is False, tip())
        choose("Quit")
        wait(lambda: app.poll() is not None, 5)
        turns[0] = []
        app, found = start()
        def says_so():
            return [line[1] for line in menu(found)[1] if "KDE has not accepted" in line[1]]
        said = wait(says_so, 3)
        closed = tip() != usual
        turns[0] = None
        report("KWin never has both of Arpino's devices at once, then does", bool(said) and closed
               and bool(wait(lambda: tip() == usual and not says_so(), 8)), json.dumps(said, ensure_ascii=False))
        os.kill(program(), 15)
        wait(lambda: app.poll() is not None, 5)

        accepts[0] = False
        app, found = start()
        said = wait(says_so, 3)
        closed = tip() != usual
        accepts[0] = True
        report("KWin does not open Arpino's devices, then does", bool(said) and closed
               and bool(wait(lambda: tip() == usual and not says_so(), 4)), json.dumps(said, ensure_ascii=False))
        with open(f"/proc/{program()}/limits") as f:
            limit = [line.split()[4] for line in f if line.startswith("Max core file size")]
        # The kernel gives the files of a process that may not be dumped to root.
        owner = os.stat(f"/proc/{program()}/maps").st_uid
        report("no memory dumps", limit == ["0"] and owner != os.getuid(), f"size limit {limit[0]}, files of uid {owner}")

        before = scripts()
        owner_pid = program()
        close = open_settings()
        helper = close and close.get_process_id()
        os.kill(owner_pid, 9)
        wait(lambda: app.poll() is not None, 5)
        report("Settings exits if the listener dies", bool(helper and wait(
               lambda: not access["find"](desktop, "dialog", "Arpino Settings"), 3)), f"helper {helper}")
        left = scripts()
        app, _ = start()
        time.sleep(0.3)
        now = scripts()
        report("a script left by a killed Arpino is removed", len(before) == len(left) == len(now) == 1 and now != left,
               f"left {left}, then {now}")
        os.kill(program(), 15)
        code = wait(lambda: (app.poll() is not None) and [app.returncode], 5)
        report("asked to end by the system", code == [0], f"exit code {code}")

        # Start with working uinput but no permission to use the session.
        # Opening on unlock would steal focus. The first manual visit counts.
        marker.unlink()
        cover(True)
        look_for_devices()
        existing = set(kwin_devices)
        app, found = start()
        blocked = wait(lambda: "not listening" in tip().lower(), 3)
        new_devices = wait(lambda: set(kwin_devices) - existing, 0.4)
        report("A locked launch creates no virtual keyboard or pointer",
               bool(blocked and not new_devices and not marker.exists() and not launch_again()), tip())
        cover(False)
        resumed = wait(lambda: tip() == usual and action(turn_on) and len(set(kwin_devices) - existing) == 2, 5)
        report("Unlock starts listening without an unsolicited window",
               bool(resumed and not marker.exists() and action("Getting Started…")), tip())
        delivered = launch_again()
        opened = delivered and open_practice() and guide_ui("label", "Open the grid")
        report("A manual first visit after unlock suppresses the automatic offer",
               bool(opened and wait(marker.exists) and action(turn_on)), tip())
        choose("Pause Arpino")
        paused = guide_ui("label", "Arpino is paused")
        unavailable = not access["find"](desktop, "button", "Practice button")
        choose("Resume Arpino")
        # AT-SPI walks the guide synchronously on this same thread. First
        # answer the listener's device queries and check the tray transition.
        listening = wait(lambda: tip() == usual and action(turn_on), 3)
        practice = guide_ui("button", "Practice button")
        report("Getting Started suspends practice on pause and restores it on resume",
               bool(paused and unavailable and listening and practice and action(turn_on)),
               f"paused={bool(paused)}, hidden={unavailable}, listening={bool(listening)}, "
               f"practice={bool(practice)}, {tip()}")
        choose("Quit")
        assert wait(lambda: app.poll() == 0)
    text = open(log.name).read().strip()
    if text:
        print(text)
finally:
    if app and app.poll() is None:
        app.kill()
    os.killpg(kwin.pid, signal.SIGTERM)  # it, its bus and what started them
    kwin.wait()
    # KWin itself ends later than what started it, and writes a file at its end.
    end = time.monotonic() + 10
    while time.monotonic() < end:
        try:
            os.killpg(kwin.pid, 0)
        except ProcessLookupError:
            break
        time.sleep(0.02)
sys.exit(1 if failures else 0)
