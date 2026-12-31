#!/usr/bin/python3 -I
"""Test control discovery from Settings or Getting Started in an isolated Firefox session."""
import json
import os
from pathlib import Path
import runpy
import socket
import subprocess
import sys
import time

here = Path(__file__).resolve()
if sys.argv[1:2] != ["--inside"]:
    if len(sys.argv) < 2 or set(sys.argv[2:]) - {"--kiosk", "--guide"}:
        sys.exit("Usage: firefox-check.py <build directory> [--guide] [--kiosk]")
    folder = Path(sys.argv[1]).resolve(strict=True)
    binding = []
    for name in ("arpino", "arpino-settings", "arpino-selftest", "config-v1.linux.default.json"):
        binding.extend(["--ro-bind", str((folder / name).resolve(strict=True)), "/build/" + name])
    # No real home, devices, bus, browser profile or network. The session can
    # change its private accessibility setting without touching the host.
    os.execve("/usr/bin/bwrap", [
        "bwrap", "--unshare-all", "--die-with-parent", "--new-session",
        "--ro-bind", "/usr", "/usr", "--ro-bind", "/etc", "/etc", "--ro-bind", "/sys", "/sys",
        "--symlink", "usr/bin", "/bin", "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib", "/lib64",
        "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/dev/shm", "--tmpfs", "/tmp",
        "--tmpfs", "/home", "--dir", "/home/test", "--dir", "/run/user",
        "--ro-bind", str(here.parent), "/scripts", *binding, "--chdir", "/tmp",
        "/scripts/nested-kwin.sh", "/scripts/firefox-check.py", "--inside", *sys.argv[2:]],
        dict(PATH="/usr/bin:/bin", LANG="C.UTF-8", HOME="/home/test", USER="test", LOGNAME="test",
             XDG_SESSION_TYPE="wayland", XDG_CURRENT_DESKTOP="KDE", LIBGL_ALWAYS_SOFTWARE="1"))

assert here == Path("/scripts/firefox-check.py") and Path.home().parent == Path("/tmp")
assert os.environ["WAYLAND_DISPLAY"].startswith("arpino-nested-")
assert not Path("/dev/input").exists() and not Path("/dev/uinput").exists()
assert len(Path("/proc/net/route").read_text().splitlines()) == 1
access = runpy.run_path(str(here.with_name("accessible-session.py")))
access["launch"]("/usr/lib/dconf-service")
access["wait_for"]("--user", "ca.desrt.dconf")
Atspi = access["Atspi"]
from gi.repository import GLib

desktop = Atspi.get_desktop(0)
folder = Path("/build")

def wait(test):
    end = time.monotonic() + 8
    while time.monotonic() < end:
        while GLib.MainContext.default().iteration(False):
            pass
        if result := test():
            return result
        time.sleep(0.025)
    raise RuntimeError("Timed out waiting for the test desktop")

def application(pid):
    for index in range(desktop.get_child_count()):
        app = desktop.get_child_at_index(index)
        if app and app.get_process_id() == pid:
            return app

def preference(schema, key):
    value = subprocess.check_output(["gsettings", "get", schema, key], text=True).strip()
    assert value in ("true", "false")
    return value == "true"

def screen_reader():
    return preference("org.gnome.desktop.a11y.applications", "screen-reader-enabled")

def check_status(expected):
    result = subprocess.run([folder / "arpino", "--check", "--json"], capture_output=True, timeout=5)
    data = json.loads(result.stdout)
    assert data["desktopAccessibility"] is expected and len(data["checks"]) == 7
    assert preference("org.gnome.desktop.interface", "toolkit-accessibility") is expected

def enable_from_settings():
    with subprocess.Popen([folder / "arpino-settings"]) as settings:
        try:
            app = wait(lambda: application(settings.pid))
            def control(role, name):
                return wait(lambda: access["find"](app, role, name))
            box = control("check box", "Enable desktop accessibility")
            wait(lambda: box.get_state_set().contains(Atspi.StateType.SENSITIVE))
            assert not box.get_state_set().contains(Atspi.StateType.CHECKED)
            access["activate"](box)
            access["activate"](control("button", "Enable Accessibility"))
            wait(lambda: box.get_state_set().contains(Atspi.StateType.CHECKED))
            wait(lambda: preference("org.gnome.desktop.interface", "toolkit-accessibility"))
            access["activate"](control("button", "Close"))
            assert settings.wait(timeout=5) == 0
        finally:
            if settings.poll() is None:
                settings.kill()

def enable_from_guide():
    # Send the tray's status over the ordinary one-way guide channel. The
    # real listener is tested separately in start-check.py with virtual devices.
    send, receive = socket.socketpair(type=socket.SOCK_SEQPACKET)
    args = [folder / "arpino-settings", "--owner-pid", str(os.getpid()), "--guide"]
    with send, receive, subprocess.Popen(args, stdin=receive) as guide:
        try:
            send.sendall(json.dumps({"event": "status", "availability": "ready", "actions": False,
                                     "quick": "Tap Right Alt", "status": "Arpino is ready."}).encode())
            app = wait(lambda: application(guide.pid))
            def control(role, name):
                return wait(lambda: access["find"](app, role, name))
            def press(name):
                access["activate"](control("button", name))
            control("label", "Find buttons and links")
            control("button", "Not now")
            press("Enable Desktop Accessibility…")
            control("button", "Enable Accessibility")
            check_status(False)
            press("Enable Accessibility")
            control("label", "Desktop accessibility is on for your account.")
            control("label", "Switch to Firefox or another supported app. Tap Right Alt to see Quick Mode labels.")
            wait(lambda: preference("org.gnome.desktop.interface", "toolkit-accessibility"))
            press("Next")
            control("label", "Open the grid")
            press("Skip guide")
            press("Close")
            assert guide.wait(timeout=5) == 0
        finally:
            if guide.poll() is None:
                guide.kill()

check_status(False)
original_reader = screen_reader()
output = json.loads(subprocess.check_output(["kscreen-doctor", "-j"]))["outputs"][0]
scale = "1.0" if "--kiosk" in sys.argv else "1.45"
subprocess.run(["kscreen-doctor", f'output.{output["name"]}.scale.{scale}'], check=True)
wait(lambda: json.loads(subprocess.check_output(["kscreen-doctor", "-j"]))["outputs"][0]["scale"] == float(scale))
profile = Path.home() / "profile"
profile.mkdir()
# Skip Firefox onboarding. Do not force accessibility in Firefox or GTK.
(profile / "user.js").write_text('''user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("browser.startup.homepage_override.mstone", "ignore");
user_pref("browser.startup.page", 0);
user_pref("browser.newtabpage.enabled", false);
user_pref("datareporting.policy.dataSubmissionPolicyBypassNotification", true);
''')
page = Path.home() / "fixture.html"
page.write_text('''<!doctype html><meta charset="utf-8"><title>Local test</title><style>
body {font:22px system-ui; padding:50px}
button,a {font:22px system-ui; display:inline-block; box-sizing:border-box;
          width:178px; height:60px; margin:12px; padding:10px}
</style><main><h1>Local page</h1>
<button><span>Test button</span></button><a href="#jump"><span>Test link</span></a>
<p><input type="checkbox">Check</p><button disabled>Disabled</button><a href="#later">Direct</a>
<a href="#empty" style="width:0;height:0;padding:0"></a>
<form><input type="text" placeholder="Test"></form><p id="jump">Destination</p>
<iframe style="width:0;height:0;border:0" srcdoc="<a href=#hidden>Invisible</a>"></iframe>
<a href="#hidden" style="opacity:0">Transparent</a>
<div style="position:absolute;top:630px;left:80px"><a href="#covered">Covered</a></div>
''' + '<div role="group">' * 14 + '''
<div style="position:absolute;top:630px;left:80px"><button style="width:150px">Above</button></div>
''' + '</div>' * 14 + '''
<div style="height:2400px"></div><button>Offscreen</button>
''' + '<section><h2>More</h2><p>Information</p><a href="#jump">Return</a></section>' * 80 + '</main>')
env = dict(os.environ, MOZ_ENABLE_WAYLAND="1", MOZ_CRASHREPORTER_DISABLE="1")
env.pop("GTK_A11Y", None)
env.pop("QT_LINUX_ACCESSIBILITY_ALWAYS_ON", None)
args = ["firefox", "--no-remote", "--new-instance", "--offline", "--profile", profile]
if "--kiosk" in sys.argv[2:]:
    args.append("--kiosk")
with subprocess.Popen([*args, page.as_uri()], env=env, stderr=subprocess.DEVNULL) as browser:
    try:
        time.sleep(3)
        assert browser.poll() is None and application(browser.pid) is None
        if "--guide" in sys.argv[2:]:
            enable_from_guide()
            source = "Getting Started"
        else:
            enable_from_settings()
            source = "Settings"
        check_status(True)
        assert screen_reader() == original_reader
        wait(lambda: application(browser.pid))
        print(f"PASS   {source} enabled accessibility in the test account for an already-running Firefox", flush=True)
        subprocess.run([folder / "arpino-selftest", "--public-controls", "firefox"], timeout=12, check=True)
    finally:
        if browser.poll() is None:
            browser.terminate()
            try:
                browser.wait(timeout=3)
            except subprocess.TimeoutExpired:
                browser.kill()
