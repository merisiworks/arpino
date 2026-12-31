/// KWin keeps the active window object and tells Arpino only its frame and
/// whether a point still belongs to it. The window is never raised or focused.
/// The bus link supplies report(), windowAnswer(), changed() and ownPID.
let linuxKWinScript = """
    let watched = null, token = 0;
    const signals = ['activeChanged', 'frameGeometryChanged', 'clientGeometryChanged', 'bufferGeometryChanged', 'closed',
                     'minimizedChanged', 'hiddenChanged', 'moveResizedChanged'];
    function stop() {
        const w = watched;
        watched = null;
        token = 0;
        if (!w) return;
        for (const signal of signals) {
            try { w[signal].disconnect(lost); } catch (_) {}
        }
    }
    function lost() {
        if (!token) return;
        const id = token;
        stop();
        changed(id);
    }
    function eligible(w) {
        return w && w === workspace.activeWindow && w.active && w.managed &&
            (w.normalWindow || w.dialog) && !w.deleted && !w.minimized && !w.hidden &&
            !w.move && !w.resize && !w.popupWindow && w.opacity > 0;
    }
    function observe(id) {
        stop();
        const w = workspace.activeWindow;
        if (!eligible(w)) return false;
        watched = w;
        token = id;
        for (const signal of signals) w[signal].connect(lost);
        return true;
    }
    function topmost(x, y) {
        const hits = workspace.windowAt({x:x, y:y}, -1);
        for (const w of hits) {
            // KWin can include our own input-transparent layer in this list.
            if (w.pid === ownPID && w.utility) continue;
            return w === watched;
        }
        return false;
    }
    function check(id, parts) {
        if (id !== token || !eligible(watched) || !topmost(Number(parts[3]), Number(parts[4]))) return false;
        if (parts.length === 5) return true;
        const p = workspace.cursorPos;
        return parts.length === 7 && p.x === Number(parts[5]) && p.y === Number(parts[6])
            && topmost(p.x, p.y);
    }
    function windowQuestion(command) {
        const parts = command.split(' '), serial = Number(parts[0]), id = Number(parts[2]);
        let frame = [];
        try {
            if (parts[1] === 'end') {
                if (id === token) stop();
            } else if (parts[1] === 'watch' ? observe(id) : parts[1] === 'check' && check(id, parts)) {
                const c = watched.clientGeometry, b = watched.bufferGeometry;
                frame = [watched.x, watched.y, watched.width, watched.height,
                         watched.pid, c.x, c.y, c.width, c.height, b.x, b.y];
            }
        } catch (_) { stop(); }
        windowAnswer(serial, JSON.stringify(frame));
    }
    function next(request) {
        if (typeof request === 'number') report(request);
        if (typeof request === 'string') windowQuestion(request);
    }
    workspace.currentDesktopChanged.connect(lost);
    workspace.currentActivityChanged.connect(lost);
    workspace.screensChanged.connect(lost);
    report(0);
    """
