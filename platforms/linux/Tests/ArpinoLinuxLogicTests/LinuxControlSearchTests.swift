import ArpinoCore
import MerisiCore
import Testing
@testable import ArpinoLinuxLogic

struct LinuxControlSearchTests {
    private typealias Rect = ArpinoCore.DesktopRect
    private typealias Query = ArpinoCore.GuidedTargetQuery

    private func query(_ kind: ArpinoCore.GuidedTargetQueryKind) -> Query {
        .init(attempt: 1, kind: kind, anchor: .init(x: 13, y: 17),
              area: .init(x: 10, y: 10, width: 60, height: 40))
    }

    @Test func buttonAimsAtItsCenterClampedToTheCell() throws {
        let button = MerisiCore.DesktopRect(x: 45, y: 4, width: 90, height: 48)
        let search = LinuxCoreSearch.suggestions(query(.wholeCell))
        #expect(try search.point(in: button, role: .button) == .init(x: 69, y: 28))
        #expect(try LinuxCoreSearch.labels.point(in: button, role: .button) == .init(x: 90, y: 28))
    }

    @Test func wideControlsKeepTheChosenPosition() throws {
        let field = MerisiCore.DesktopRect(x: -80, y: 2, width: 400, height: 35)
        let search = LinuxCoreSearch.suggestions(query(.wholeCell))
        #expect(try search.point(in: field, role: .textField) == .init(x: 13, y: 17))
        #expect(try search.point(in: field, role: .selectableItem) == .init(x: 13, y: 17))
    }

    @Test func wholeCellIgnoresSliversButStillAdmitsSmallControlsAndExactRefinements() throws {
        let search = LinuxCoreSearch.suggestions(query(.wholeCell))
        let sliver = MerisiCore.DesktopRect(x: 63, y: 40, width: 64, height: 32)
        #expect(try search.point(in: sliver, role: .button) == nil)
        let tiny = MerisiCore.DesktopRect(x: 64, y: 20, width: 6, height: 6)
        #expect(try search.point(in: tiny, role: .button) == .init(x: 67, y: 23))
        let exact = LinuxCoreSearch.suggestions(query(.automatic))
        #expect(try exact.point(in: sliver, role: .button) == .init(x: 69, y: 49))
    }

    @Test func wholeCellFollowsReadingOrderAndNearbySearchPrefersTheSmallestControlUnderTheMark() {
        let large = Rect(x: 10, y: 10, width: 200, height: 40)
        let small = Rect(x: 11, y: 11, width: 10, height: 12)
        let beside = Rect(x: 14, y: 12, width: 7, height: 7)
        let cell = query(.wholeCell), nearby = query(.manual)
        #expect(LinuxCoreSearch.rank(large, for: cell) < LinuxCoreSearch.rank(small, for: cell))
        #expect(LinuxCoreSearch.rank(small, for: nearby) < LinuxCoreSearch.rank(large, for: nearby))
        #expect(LinuxCoreSearch.rank(large, for: nearby) < LinuxCoreSearch.rank(beside, for: nearby))
    }
}
