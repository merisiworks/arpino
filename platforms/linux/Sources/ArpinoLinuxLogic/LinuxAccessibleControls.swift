import Foundation
import MerisiCore

/// Only the metadata needed for targeting. A password or terminal excludes
/// name search for the whole window, including buttons visited before it.
public struct LinuxAccessibleFacts: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case window
        case container
        case control(TargetControlRole)
        case protectedInput
        case decoration
        case ignore
    }

    public let kind: Kind
    public let nativeRole: UInt32
    public let active: Bool
    public let visible: Bool
    public let sensitive: Bool

    public init(kind: Kind, nativeRole: UInt32, active: Bool, visible: Bool, sensitive: Bool) {
        self.kind = kind
        self.nativeRole = nativeRole
        self.active = active
        self.visible = visible
        self.sensitive = sensitive
    }
}

/// Optional and separate from ordinary targeting. Never used by Guided.
/// An implementation must check the expected native button role again
/// immediately before reading the accessibility name.
public protocol LinuxButtonNaming: LinuxAccessibleApplication {
    func buttonName(_ path: String, nativeRole: UInt32) throws -> String?
}

/// One connection, bound by the bus to the owner PID of one KWin window.
/// All methods are synchronous, called serially away from the keyboard.
public protocol LinuxAccessibleApplication: AnyObject, Sendable {
    var isGecko: Bool { get }
    func setDeadline(_ deadline: UInt64)
    func children(of path: String?, limit: Int) throws -> [String]
    func facts(_ path: String) throws -> LinuxAccessibleFacts
    func bounds(_ path: String) throws -> DesktopRect
    func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) throws -> Bool
}

public extension LinuxAccessibleApplication {
    var isGecko: Bool { false }

    /// Gecko uses this exact sentinel for nodes without a rendered box.
    func isUnrendered(_ bounds: DesktopRect) -> Bool {
        isGecko && bounds == DesktopRect(x: -1, y: -1, width: -1, height: -1)
    }
}

public enum LinuxControlReadError: Error {
    case unavailable, incomplete, overflow, timedOut, cancelled
}

struct LinuxAccessibleControl: Sendable, Equatable {
    let path: String
    let nativeRole: UInt32
    let bounds: DesktopRect
    let candidate: TargetCandidate
    let point: DesktopPoint
    let local: DesktopPoint
    /// Direct, inert label/image paths on an otherwise plain list or table item.
    let itemChildren: [String]?
}

struct LinuxControlCatalog: Sendable, Equatable {
    let root: String
    let controls: [LinuxAccessibleControl]
    let canSearch: Bool

    /// A window can allow name lookup and still give us only some names.
    /// A single partial match then does not prove that the target is unique.
    func hasAllNames(_ names: [TargetCandidateToken: String]) -> Bool {
        canSearch && controls.allSatisfy {
            !QuickModeSearch.namedRoles.contains($0.candidate.role) || names[$0.candidate.token] != nil
        }
    }
}

/// Traversal, bounds checks and hit testing share one time budget. A partial
/// walk never becomes a complete catalog, even if it found some buttons.
final class LinuxControlReader: @unchecked Sendable {
    private let app: any LinuxAccessibleApplication
    private let window: LinuxObservedWindow
    private let now: @Sendable () -> UInt64
    private let lock = NSLock()

    static func deadline(from start: UInt64, budget: UInt64) -> UInt64 {
        let (end, overflow) = start.addingReportingOverflow(budget)
        return overflow ? .max : end
    }

    init(app: any LinuxAccessibleApplication, window: LinuxObservedWindow, now: @escaping @Sendable () -> UInt64) {
        self.app = app
        self.window = window
        self.now = now
    }

    private func activeRoot() throws -> String {
        var active: String?
        for path in try app.children(of: nil, limit: 64) {
            let facts = try app.facts(path)
            guard facts.kind == .window, facts.active, facts.visible else { continue }
            guard active == nil, facts.sensitive else { throw LinuxControlReadError.unavailable }
            active = path
        }
        guard let active else { throw LinuxControlReadError.unavailable }
        guard try window.matchesRoot(app.bounds(active), gecko: app.isGecko) else {
            throw LinuxControlReadError.unavailable
        }
        return active
    }

    /// Discovery and the protection checks must agree on what belongs to
    /// the front window. Return false if any password or terminal is present.
    private func walk(root: String, deadline: UInt64, current: () -> Bool,
                      visit: (String, LinuxAccessibleFacts, TargetControlRole, [String]?) throws -> Void) throws -> Bool {
        // Web pages include many off-screen paragraphs and containers.
        // Keep the same time and control limits, including for Gecko.
        let limit = app.isGecko ? 4_096 : 1_024
        var pending = [(root, 0)], seen = Set<String>(), allowsNames = true
        while let (path, depth) = pending.popLast() {
            guard current(), window.current() else { throw LinuxControlReadError.cancelled }
            guard now() < deadline else { throw LinuxControlReadError.timedOut }
            guard seen.insert(path).inserted, seen.count <= limit, depth <= 40
            else { throw LinuxControlReadError.incomplete }
            let facts = try app.facts(path)
            if path == root && (facts.kind != .window || !facts.active || !facts.visible || !facts.sensitive) {
                throw LinuxControlReadError.unavailable
            }
            if facts.kind == .protectedInput { allowsNames = false }
            guard facts.visible else { continue }
            switch facts.kind {
            case .ignore, .decoration, .protectedInput: continue
            case .window, .container:
                guard path == root || facts.kind == .container else { continue }
                let remaining = limit - seen.count - pending.count
                var children = try app.children(of: path, limit: remaining)
                if path == root && app.isGecko && children.isEmpty {
                    children = try waitForFrame(root, limit: remaining, deadline: deadline, current: current)
                }
                pending.append(contentsOf: children.reversed().map { ($0, depth + 1) })
            case .control(.selectableItem):
                // A row with interactive descendants is a container. Label
                // the individual controls, never the enclosing row as well.
                let children = try app.children(of: path, limit: limit - seen.count - pending.count)
                if facts.sensitive, try simpleItem(children) {
                    for child in children {
                        guard seen.insert(child).inserted, seen.count <= limit, depth < 40
                        else { throw LinuxControlReadError.incomplete }
                    }
                    try visit(path, facts, .selectableItem, children)
                } else {
                    pending.append(contentsOf: children.reversed().map { ($0, depth + 1) })
                }
            case .control(let role):
                if facts.sensitive { try visit(path, facts, role, nil) }
            }
        }
        return allowsNames
    }

    /// Enabling accessibility while Firefox is running can register an
    /// empty frame before it publishes its controls. Retry only that frame
    /// on the discovery worker, within the original scan's time limit.
    private func waitForFrame(_ root: String, limit: Int, deadline: UInt64,
                              current: () -> Bool) throws -> [String] {
        // A fullscreen window may need a second. Reserve the rest of
        // Quick Mode's budget for the controls. Guided has a shorter deadline.
        for _ in 0..<48 {
            guard current(), window.current() else { throw LinuxControlReadError.cancelled }
            guard Self.deadline(from: now(), budget: 25_000_000) < deadline else {
                throw LinuxControlReadError.timedOut
            }
            Thread.sleep(forTimeInterval: 0.025)
            guard current(), window.current() else { throw LinuxControlReadError.cancelled }
            let children = try app.children(of: root, limit: limit)
            if !children.isEmpty {
                guard try activeRoot() == root else { throw LinuxControlReadError.unavailable }
                return children
            }
        }
        throw LinuxControlReadError.incomplete
    }

    private func simpleItem(_ children: [String]) throws -> Bool {
        guard children.count <= 16 else { return false }
        for path in children {
            guard try app.facts(path).kind == .decoration else { return false }
        }
        return true
    }

    func discover(generation: UInt64, area: DesktopRect?, guidance: GuidedTargetQuery? = nil,
                  search: LinuxCoreSearch? = nil,
                  deadline: UInt64, current: () -> Bool) throws -> LinuxControlCatalog {
        try lock.withLock {
            func check() throws {
                guard current(), window.current() else { throw LinuxControlReadError.cancelled }
                guard now() < deadline else { throw LinuxControlReadError.timedOut }
            }
            try check()
            app.setDeadline(deadline)
            let root = try activeRoot()
            var controls = [LinuxAccessibleControl]()
            let allowsNames = try walk(root: root, deadline: deadline, current: current) { path, facts, role, children in
                let bounds = try app.bounds(path)
                if app.isUnrendered(bounds) { return }
                guard bounds.isFiniteAndPositive else { throw LinuxControlReadError.incomplete }
                guard var frame = window.project(bounds, gecko: app.isGecko) else { return }
                let point: DesktopPoint
                if let search {
                    guard let chosen = try search.point(in: frame, role: role) else { return }
                    point = chosen
                } else {
                    // The original MerisiCore providers use a clipped frame.
                    if let cell = guidance?.selectedCell {
                        guard let clipped = frame.intersection(cell) else { return }
                        frame = clipped
                    }
                    let policy: TargetActionPointPolicy = guidance.map {
                        role == .selectableItem ? .selectableItemNearAnchor($0.anchor) : .textFieldNearAnchor($0.anchor)
                    } ?? .controlCenter
                    guard let chosen = TargetActionPoint.resolve(role: role, visibleFrame: frame, policy: policy) else {
                        if guidance != nil { throw LinuxControlReadError.incomplete }
                        return
                    }
                    point = chosen
                }
                guard let local = window.hitPoint(point, in: bounds, gecko: app.isGecko) else {
                    if guidance != nil || search?.isGuided == true { throw LinuxControlReadError.incomplete }
                    return
                }
                guard area?.contains(point) != false else { return }
                guard try app.hit(window: root, control: path, at: local, role: role) else {
                    // Never infer uniqueness from a partial cell.
                    if guidance?.kind == .singleTargetCell || search?.isGuided == true { throw LinuxControlReadError.incomplete }
                    return
                }
                guard controls.count < QuickModeCatalog.maximumCandidateCount else { throw LinuxControlReadError.overflow }
                let token = TargetCandidateToken(requestGeneration: generation, ordinal: UInt32(controls.count))
                let candidate = TargetCandidate(token: token, role: role, frame: frame)
                controls.append(LinuxAccessibleControl(
                    path: path, nativeRole: facts.nativeRole, bounds: bounds, candidate: candidate,
                    point: point, local: local, itemChildren: children))
            }
            try check()
            guard try activeRoot() == root else { throw LinuxControlReadError.unavailable }
            try check()
            let canSearch = allowsNames && guidance == nil && search?.isGuided != true && app is any LinuxButtonNaming &&
                controls.contains { QuickModeSearch.namedRoles.contains($0.candidate.role) }
            return LinuxControlCatalog(root: root, controls: controls, canSearch: canSearch)
        }
    }

    /// A secure widget may have appeared since the labels were collected.
    /// Visit only metadata. A broken or incomplete tree also refuses names.
    private func permitsNames(root: String, deadline: UInt64, current: () -> Bool) throws -> Bool {
        try walk(root: root, deadline: deadline, current: current) { _, _, _, _ in }
    }

    private func name(_ control: LinuxAccessibleControl, root: String, deadline: UInt64,
                      current: () -> Bool) throws -> String? {
        guard let source = app as? any LinuxButtonNaming,
              QuickModeSearch.namedRoles.contains(control.candidate.role),
              current(), window.current(), now() < deadline else { throw LinuxControlReadError.cancelled }
        if app.isGecko {
            // SHOWING is unreliable here. Prove visibility again before
            // requesting even a button name. Do not read link or field text.
            guard try app.bounds(control.path) == control.bounds,
                  try app.hit(window: root, control: control.path, at: control.local,
                              role: control.candidate.role) else { throw LinuxControlReadError.unavailable }
        }
        let name = try source.buttonName(control.path, nativeRole: control.nativeRole)
        guard current(), window.current(), now() < deadline else { throw LinuxControlReadError.cancelled }
        let after = try app.facts(control.path)
        guard after.kind == .control(control.candidate.role), after.nativeRole == control.nativeRole,
              after.visible, after.sensitive else { throw LinuxControlReadError.unavailable }
        guard let name, !name.isEmpty, name.utf8.count <= 4 * QuickModeSearch.maximumNameLength,
              name.count <= QuickModeSearch.maximumNameLength,
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return name
    }

    /// Names are optional. A slow app still gets its complete set of labels.
    /// Never keep a partial set when the tree or the window changes.
    func buttonNames(_ catalog: LinuxControlCatalog, deadline: UInt64,
                     current: () -> Bool) -> [TargetCandidateToken: String] {
        lock.withLock {
            guard catalog.canSearch, current(), window.current(), now() < deadline else { return [:] }
            app.setDeadline(deadline)
            do {
                guard try activeRoot() == catalog.root,
                      try permitsNames(root: catalog.root, deadline: deadline, current: current) else { return [:] }
                var result = [TargetCandidateToken: String]()
                for control in catalog.controls where QuickModeSearch.namedRoles.contains(control.candidate.role) {
                    result[control.candidate.token] = try name(control, root: catalog.root, deadline: deadline, current: current)
                }
                guard try permitsNames(root: catalog.root, deadline: deadline, current: current),
                      try activeRoot() == catalog.root, current(), window.current(), now() < deadline else { return [:] }
                return result
            } catch { return [:] }
        }
    }

    /// Ask again on the same bus connection and object paths. Even an
    /// identical looking window or control at the same point cannot replace it.
    func verify(_ control: LinuxAccessibleControl, root: String, deadline: UInt64,
                expectedName: String? = nil, current: () -> Bool = { true }) -> Bool {
        lock.withLock {
            guard now() < deadline, window.current() else { return false }
            app.setDeadline(deadline)
            guard (try? activeRoot()) == root else { return false }
            if let expectedName {
                guard (try? permitsNames(root: root, deadline: deadline, current: current)) == true,
                      let actual = try? name(control, root: root, deadline: deadline, current: current),
                      actual.utf8.elementsEqual(expectedName.utf8) else { return false }
            }
            if let children = control.itemChildren {
                guard (try? app.children(of: control.path, limit: children.count)) == children,
                      (try? simpleItem(children)) == true else { return false }
            }
            guard let facts = try? app.facts(control.path),
                  facts.visible, facts.sensitive, facts.nativeRole == control.nativeRole,
                  facts.kind == .control(control.candidate.role),
                  (try? app.bounds(control.path)) == control.bounds,
                  (try? app.hit(window: root, control: control.path, at: control.local, role: control.candidate.role)) == true
            else { return false }
            return current() && window.current() && now() < deadline
        }
    }
}
