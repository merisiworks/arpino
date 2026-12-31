"""Called only from the isolated KWin tests. No access to the live session."""
import atexit
import json
import os
import subprocess
import time

assert os.environ["WAYLAND_DISPLAY"].startswith("arpino-nested-") or os.environ["WAYLAND_DISPLAY"] == "arpino-start"

# This private session has no service auto-activation. Launch both services
# here so the fixture and Arpino use only this compositor's accessibility bus.
def launch(path, *args):
    process = subprocess.Popen([path, *args], stdout=subprocess.DEVNULL)
    def stop():
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=2)
    atexit.register(stop)

def wait_for(bus, name):
    for _ in range(100):
        if subprocess.run(["busctl", bus, "status", name], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL, timeout=2).returncode == 0:
            return
        time.sleep(0.02)
    raise RuntimeError(f"{name} did not start")

os.environ.pop("AT_SPI_BUS_ADDRESS", None)
os.environ["GTK_A11Y"] = "atspi"
os.environ["QT_LINUX_ACCESSIBILITY_ALWAYS_ON"] = "1"
launch("/usr/lib/at-spi-bus-launcher", "--launch-immediately")
wait_for("--user", "org.a11y.Bus")
address = subprocess.check_output(["busctl", "--user", "--json=short", "call", "org.a11y.Bus",
                                  "/org/a11y/bus", "org.a11y.Bus", "GetAddress"], text=True)
bus = json.loads(address)["data"][0]
assert bus.startswith("unix:path=" + os.environ["XDG_RUNTIME_DIR"] + "/")
launch("/usr/lib/at-spi2-registryd")
wait_for("--address=" + bus, "org.a11y.atspi.Registry")

import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi
Atspi.init()

def find(parent, role, name):
    kind = parent.get_role_name()
    if kind == role and parent.get_name() == name:
        return parent
    if kind in ("combo box", "button", "spin button"):
        return None
    for index in range(parent.get_child_count()):
        child = parent.get_child_at_index(index)
        if child and child.get_state_set().contains(Atspi.StateType.SHOWING):
            if result := find(child, role, name):
                return result

def focused_default(node):
    # Plasma can replace a dialog's requested default when it opens.
    # Check what a keyboard user actually gets after focus settles.
    node.clear_cache()
    states = node.get_state_set()
    return states.contains(Atspi.StateType.IS_DEFAULT) and states.contains(Atspi.StateType.FOCUSED)

def activate(node):
    for index in range(node.get_n_actions()):
        if Atspi.Action.get_action_name(node, index).lower() in ("toggle", "press", "click"):
            assert node.do_action(index)
            return
    raise RuntimeError(f"No action for {node.get_name()}")

def filename_field(dialog):
    # Qt's own chooser names the text field. Plasma wraps it in the editable
    # combo box after the Name label, next to a second combo for file types.
    if field := find(dialog, "text", "File name:"):
        return field
    label = find(dialog, "label", "Name:")
    if not label:
        return None
    parent = label.get_parent()
    index = label.get_index_in_parent() + 1
    if not parent or index <= 0 or index >= parent.get_child_count():
        return None
    combo = parent.get_child_at_index(index)
    if not combo or combo.get_role_name() != "combo box":
        return None
    for i in range(combo.get_child_count()):
        child = combo.get_child_at_index(i)
        if child and child.get_role_name() == "text" and child.get_state_set().contains(Atspi.StateType.SHOWING):
            return child

def choose_file(dialog, path, wait, exporting=False):
    assert dialog, "File chooser did not open"
    field = wait(lambda: filename_field(dialog))
    assert field, "File chooser has no visible filename field"
    assert Atspi.EditableText.set_text_contents(field, str(path))
    name = "Save" if exporting else "Open"
    submit = wait(lambda: find(dialog, "button", name))
    assert submit and wait(lambda: submit.get_state_set().contains(Atspi.StateType.ENABLED)), name
    activate(submit)
