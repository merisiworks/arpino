"""Private shortcut and screen sharing portals. No key binding or display access."""
from gi.repository import Gio, GLib

DESKTOP = "/org/freedesktop/portal/desktop"
INTERFACE = "org.freedesktop.portal.GlobalShortcuts"
REGISTRY = Gio.DBusNodeInfo.new_for_xml("""
<node><interface name="org.freedesktop.host.portal.Registry">
  <method name="Register"><arg type="s"/><arg type="a{sv}"/></method>
</interface></node>""").interfaces[0]
METHODS = Gio.DBusNodeInfo.new_for_xml(f"""
<node><interface name="{INTERFACE}">
  <method name="CreateSession"><arg type="a{{sv}}"/><arg direction="out" type="o"/></method>
  <method name="BindShortcuts"><arg type="o"/><arg type="a(sa{{sv}})"/><arg type="s"/>
    <arg type="a{{sv}}"/><arg direction="out" type="o"/></method>
  <method name="ListShortcuts"><arg type="o"/><arg type="a{{sv}}"/><arg direction="out" type="o"/></method>
</interface></node>""").interfaces[0]


SCREEN_CAST = Gio.DBusNodeInfo.new_for_xml("""
<node><interface name="org.freedesktop.portal.ScreenCast">
  <method name="CreateSession"><arg type="a{sv}"/><arg direction="out" type="o"/></method>
  <method name="SelectSources"><arg type="o"/><arg type="a{sv}"/><arg direction="out" type="o"/></method>
  <method name="Start"><arg type="o"/><arg type="s"/><arg type="a{sv}"/><arg direction="out" type="o"/></method>
</interface></node>""").interfaces[0]


class Portal:
    def __init__(self, bus):
        self.bus = bus
        self.owner = Gio.bus_own_name_on_connection(bus, "org.freedesktop.portal.Desktop", 0)
        self.calls = []
        self.sharing = []
        self.cast_sessions = {}
        self.reject_sharing = True
        bus.register_object(DESKTOP, SCREEN_CAST, self.share)
        self.preferred = None
        self.session = self.destination = None
        self.label = "Meta+Ctrl+F10"
        self.reject = True
        self.installed = False
        self.registered = set()
        bus.register_object(DESKTOP, REGISTRY, self.register)
        bus.register_object(DESKTOP, METHODS, self.request)

    def register(self, bus, sender, path, interface, method, params, reply):
        assert params.unpack() == ("works.merisi.arpino", {}) and sender not in self.registered
        if not self.installed:
            reply.return_dbus_error("org.freedesktop.portal.Error.Failed", "No desktop entry")
            return
        self.registered.add(sender)
        reply.return_value(None)

    def share(self, bus, sender, path, interface, method, params, reply):
        assert sender in self.registered
        self.sharing.append(method)
        values = params.unpack()
        options = values[-1]
        token = sender[1:].replace(".", "_")
        request = f"{DESKTOP}/request/{token}/" + options.pop("handle_token")
        result = {}
        if method == "CreateSession":
            session = f"{DESKTOP}/session/{token}/" + options.pop("session_handle_token")
            self.cast_sessions[sender] = session
            result["session_handle"] = GLib.Variant("s", session)
            assert not options
        else:
            assert self.cast_sessions[sender] == values[0]
            if method == "SelectSources":
                assert options == {"types": 1, "cursor_mode": 1, "multiple": False}
            else:
                assert method == "Start" and not options
        if method != "Start" or self.reject_sharing:
            # Respond before the method returns. Start is always declined.
            bus.emit_signal(sender, request, "org.freedesktop.portal.Request", "Response",
                            GLib.Variant("(ua{sv})", (int(method == "Start"), result)))
        reply.return_value(GLib.Variant("(o)", (request,)))

    def shortcuts(self):
        return [("unrelated", {}), ("arpino-pause", {"trigger_description": GLib.Variant("s", self.label)})]

    def request(self, bus, sender, path, interface, method, params, reply):
        assert sender in self.registered
        self.calls.append(method)
        values = params.unpack()
        options = values[-1]
        token = sender[1:].replace(".", "_")
        request = f"{DESKTOP}/request/{token}/" + options["handle_token"]
        status = 0
        if method == "CreateSession":
            self.destination = sender
            self.session = f"{DESKTOP}/session/{token}/" + options["session_handle_token"]
            result = {"session_handle": GLib.Variant("s", self.session)}
        else:
            assert values[0] == self.session and sender == self.destination
            if method == "BindShortcuts":
                [(action, preference)] = values[1]
                assert action == "arpino-pause" and preference["description"] and not values[2]
                self.preferred = preference["preferred_trigger"]
                if self.reject:
                    status = 1
            result = {"shortcuts": GLib.Variant("a(sa{sv})", self.shortcuts())} if not status else {}
        def respond():
            bus.emit_signal(sender, request, "org.freedesktop.portal.Request", "Response",
                            GLib.Variant("(ua{sv})", (status, result)))
        # Cover both permissible orders of the reply and the signal.
        if method == "CreateSession":
            respond()
        reply.return_value(GLib.Variant("(o)", (request,)))
        if method != "CreateSession":
            respond()

    def key(self, down, session=None, action="arpino-pause", connection=None):
        (connection or self.bus).emit_signal(
            self.destination, DESKTOP, INTERFACE, "Activated" if down else "Deactivated",
            GLib.Variant("(osta{sv})", (session or self.session, action, 1234, {})))

    def tap(self, **options):
        self.key(True, **options)
        self.key(False, **options)

    def change(self, label):
        self.label = label
        self.bus.emit_signal(self.destination, DESKTOP, INTERFACE, "ShortcutsChanged",
                             GLib.Variant("(oa(sa{sv}))", (self.session, self.shortcuts())))
