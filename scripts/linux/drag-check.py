#!/usr/bin/python3 -I
"""Replay the native Toggle drag trace onto real GTK widgets in nested-kwin.sh."""
import os
from pathlib import Path
import select
import subprocess
import sys

assert os.environ["WAYLAND_DISPLAY"].startswith("arpino-nested-")
assert os.environ["GDK_BACKEND"] == "wayland" and os.environ["ARPINO_TEST_KWIN_PID"]
import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, GLib, Gtk


def spin(milliseconds):
    loop = GLib.MainLoop()
    GLib.timeout_add(milliseconds, lambda: loop.quit() or False)
    loop.run()


def acknowledge(process, expected):
    assert select.select([process.stdout], [], [], 2)[0], "no response from test pointer"
    message = process.stdout.readline().strip()
    assert message == expected, (message, expected)


def panel(text, x, y):
    frame = Gtk.Frame()
    frame.set_size_request(440, 220)
    label = Gtk.Label(label=text)
    label.add_css_class("title-1")
    frame.set_child(label)
    canvas.put(frame, x, y)
    return frame


def drop(_target, value, x, y):
    events.append(("drop", value))
    positions.append((x, y))
    return value == payload


pointer, trace, screenshot, output = map(Path, sys.argv[1:])
events, positions = [], []
payload = "Arpino practice"
window = Gtk.Window(title="Arpino drag test")
canvas = Gtk.Fixed()
window.set_child(canvas)
origin = panel("Drag from here", 1700, 35)
destination = panel("Drop here", 50, 920)
source = Gtk.DragSource.new()
source.set_actions(Gdk.DragAction.MOVE)
source.connect("prepare", lambda *_: Gdk.ContentProvider.new_for_value(payload))
source.connect("drag-begin", lambda *_: events.append("begin"))
source.connect("drag-cancel", lambda *_: events.append("cancel") or False)
source.connect("drag-end", lambda _source, _drag, deleted: events.append(("end", deleted)))
origin.add_controller(source)
target = Gtk.DropTarget.new(str, Gdk.DragAction.MOVE)
target.connect("drop", drop)
destination.add_controller(target)
window.fullscreen()
window.present()
spin(500)
width, height = window.get_width(), window.get_height()
assert 2647 <= width <= 2650 and 1488 <= height <= 1491, (width, height)
frames = trace.read_text().splitlines()
assert len(frames) == 10, frames
with subprocess.Popen([pointer, "--drag"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as sender:
    try:
        acknowledge(sender, "ready")
        for index, frame in enumerate(frames):
            if frame.startswith("move "):
                # ABS_X/Y are normalized to the full desktop, not the GTK widget.
                _, x, y = frame.split()
                frame = f"move {int(x) * width / 65536} {int(y) * height / 65536}"
            print(frame, file=sender.stdin, flush=True)
            acknowledge(sender, "frame")
            spin(90)
            if index == 8:
                assert events == ["begin"], events
                assert target.get_current_drop() is not None, "GTK did not receive the drag"
                subprocess.run([screenshot, output / "gtk-drag.png"], check=True, timeout=3)
        assert sender.wait(timeout=2) == 0
    finally:
        if sender.poll() is None:
            sender.terminate()
spin(250)
assert events == ["begin", ("drop", payload), ("end", True)], events
x, y = positions[0]
assert 210 < x < 230 and 105 < y < 125, positions
window.destroy()
spin(300)
print("PASS   Native Toggle drag trace through the visible grid to one GTK drop at 145%")
