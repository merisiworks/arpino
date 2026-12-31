#!/usr/bin/python3 -I
"""cursor-check.py <arpino-selftest>: asks for the pointer 500 times while a
stand-in KWin on a bus of its own restarts, forgets a question, loses the script,
and at first and later on loads scripts that never say a word or loads none. Every
question has to get an answer within a second. Needs python-gobject."""
import fcntl, json, os, re, shutil, subprocess, sys, tempfile, time
from pathlib import Path

if len(sys.argv) == 2:
    work = tempfile.mkdtemp(prefix="arpino-cursor-")
    try:
        os.chmod(work, 0o700)
        env = {k: v for k, v in os.environ.items() if k not in ("DISPLAY", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS")}
        env.update(XDG_RUNTIME_DIR=work, TMPDIR=work)
        sys.exit(subprocess.run(["timeout", "30", "dbus-run-session", "--", sys.executable, "-I", os.path.realpath(__file__),
                                 os.path.realpath(sys.argv[1]), work], env=env).returncode)
    finally:
        shutil.rmtree(work)

import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

program, work = sys.argv[1:]
root = Path(work)
assert root == Path(os.environ["XDG_RUNTIME_DIR"]) and root.name.startswith("arpino-cursor-")
# Only a stale, unlocked script file should be removed. Keep a live script,
# a symlink, an unrelated hard link and a replacement at the old pathname.
old, locked, symlink, hardlink = (root / f"arpino-cursor-{word}.js"
                                  for word in ("Closed", "Locked", "SymLnk", "Linked"))
old.write_text("stale")
active = locked.open("x")
fcntl.flock(active, fcntl.LOCK_EX)
target = root / "other"
target.write_text("unrelated")
symlink.symlink_to(target)
hardlink.hardlink_to(target)
replacement = root / "replacement"
replacement.write_text("new owner")
xml = Gio.DBusNodeInfo.new_for_xml(
    '<node><interface name="org.kde.kwin.Scripting"><method name="loadScript"><arg type="s" direction="in"/>'
    '<arg type="s" direction="in"/><arg type="i" direction="out"/></method><method name="unloadScript">'
    '<arg type="s" direction="in"/><arg type="b" direction="out"/></method></interface>'
    '<interface name="org.kde.kwin.Script"><method name="run"/></interface></node>')
log, answered = [], 0

class KWin:
    """One life of the compositor, with a connection of its own."""
    def __init__(self):
        flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        self.bus = Gio.DBusConnection.new_for_address_sync(os.environ["DBUS_SESSION_BUS_ADDRESS"], flags, None, None)
        self.scripts, self.numbers, self.forgets = {}, 0, 0
        self.silent, self.refuses = 0, 0
        self.bus.register_object("/Scripting", xml.interfaces[0], self.called)
        reply = self.bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                                   GLib.Variant("(su)", ("org.kde.KWin", 4)), None, 0, 1000, None).unpack()
        assert reply == (1,), reply

    def called(self, connection, sender, path, interface, method, arguments, invocation):
        if method == "unloadScript":
            name, = arguments.unpack()
            invocation.return_value(GLib.Variant("(b)", (self.scripts.pop(name, None) is not None,)))
            return
        file, name = arguments.unpack()
        self.script = Path(file)
        assert self.script.parent == root and self.script.name.startswith("arpino-cursor-")
        with open(file) as f:
            peer = re.search(r"callDBus\('([^']+)'", f.read())[1]
        if self.refuses:
            self.refuses -= 1
            log.append("refused")
            invocation.return_dbus_error("org.kde.KWin.Busy", "not now")
            return
        self.numbers += 1
        life = object()
        self.scripts[name] = life
        log.append("loaded")
        def run(*a):
            a[-1].return_value(None)
            if self.silent:
                self.silent -= 1
                log.append("silent")
                return
            self.report(name, life, peer, 0)
        self.bus.register_object(f"/Scripting/Script{self.numbers}", xml.interfaces[1], run)
        invocation.return_value(GLib.Variant("(i)", (self.numbers,)))

    def report(self, name, life, peer, number):
        if self.scripts.get(name) is not life:
            return
        def replied(bus, result):
            global answered
            try:
                following, = bus.call_finish(result).unpack()
            except GLib.Error:
                return
            if self.forgets:
                self.forgets -= 1
                return
            answered += 1
            if answered == 450:
                replacement.replace(self.script)
            self.report(name, life, peer, following)
        self.bus.call(peer, "/works/merisi/arpino/Cursor", "works.merisi.arpino.Cursor", "Report",
                      GLib.Variant("(iii)", (number, 100 + answered, 200)), None, 0, 2 ** 31 - 1, None, replied)

def spin(until, seconds=10):
    end = time.monotonic() + seconds
    while not until() and time.monotonic() < end:
        while GLib.MainContext.default().iteration(False):
            pass
        time.sleep(0.0005)
    return until()

kwin = KWin()
kwin.silent = 2
app = subprocess.Popen([program, "--ask-pointer"], stdout=subprocess.PIPE, text=True)
ended = lambda: app.poll() is not None
try:
    spin(lambda: ended() or answered >= 100)
    kwin.bus.close_sync(None)
    log.append("restarted")
    spin(lambda: False, 0.05)
    kwin = KWin()
    spin(lambda: ended() or answered >= 200)
    log.append("forgets a question")
    kwin.forgets = 1
    spin(lambda: ended() or answered >= 300)
    log.append("refuses, then is silent")
    kwin.refuses, kwin.silent = 1, 1
    kwin.scripts.clear()
    spin(lambda: ended() or answered >= 400)
    log.append("lost the script")
    kwin.scripts.clear()
    spin(ended)
finally:
    if not ended():
        app.kill()
said = app.communicate()[0].strip()
# Its last words may still wait to be read here.
spin(lambda: not kwin.scripts, 1)
active.close()
left = set(root.glob("arpino-cursor-*"))
kept = {locked, symlink, hardlink, kwin.script}
cleanup = (left == kept and not old.exists() and symlink.is_symlink() and hardlink.samefile(target)
           and target.read_text() == "unrelated" and kwin.script.read_text() == "new owner")
print(json.dumps({"check": "cursor script cleanup preserves active, linked and replacement files",
                  "result": "passed" if cleanup else "FAILED",
                  "detail": "stale file removed" if cleanup else "cleanup changed unrelated paths"}))
# Once at first, once after each mishap and once for each silent one, no more;
# whatever is loaded is taken out.
ok = app.returncode == 0 and log.count("loaded") == 5 + 3 and not kwin.scripts and cleanup
print(json.dumps({"check": "KWin restarts, forgets, stays silent and loses the script", "result": "passed" if ok else "FAILED",
                  "detail": f"{', '.join(log)}; left behind: {len(kwin.scripts)} scripts, {len(left - kept)} unexpected files; {said}"}, ensure_ascii=False))
sys.exit(0 if ok else 1)
