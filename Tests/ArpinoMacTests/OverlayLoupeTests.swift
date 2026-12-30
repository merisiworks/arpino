import AppKit
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// The loupe: when it opens, what it shows, and when its pictures go.
@Suite("The loupe")
@MainActor
struct OverlayLoupeTests {
    private let betweenPictures = OverlayLoupe.pauseBetweenPictures
    private let longestAge = OverlayLoupe.longestAge

    // MARK: Open and close

    @Test("After the choice of a cell, the loupe shows exactly the area that it asked for, below the grid")
    func opens() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.draw("A")
        #expect(loupe.capture.requests.isEmpty)
        loupe.draw("AS")
        await loupe.expectRequests(1)
        let request = try #require(loupe.capture.requests.first)
        #expect(request.displayID == loupe.drawing.frame.geometry.display.id)
        #expect(request.size == .oneDisplay && request.scale == 2)
        // Until the picture is there, the overlay looks as usual.
        #expect(loupe.drawing.openLoupe == nil && loupe.shownPicture == nil)

        await loupe.showPicture()
        let plan = try #require(loupe.drawing.openLoupe).plan
        #expect(request.area == plan.source && loupe.capture.permissions == [true])
        let layers = try #require(loupe.drawing.root.sublayers)
        #expect(layers.first?.name == OverlayLayerName.loupe && layers.first?.frame == plan.destination)
        #expect(layers.dropFirst().first === loupe.drawing.grid)
    }

    @Test("Only the step with the small cells has a loupe", arguments: ["", "A", "ASD"])
    func onlyAfterTheChoiceOfACell(letters: String) async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.draw(letters)
        await loupe.giveItTime()
        #expect(loupe.capture.requests.isEmpty && loupe.isClosed)
    }

    @Test("The grid of a window has no loupe, also if the window fills the display")
    func windowGrid() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.view.show(try loupe.frame("AS").inWindow())
        #expect(loupe.drawing.field == loupe.drawing.root.bounds && loupe.drawing.labels.sublayers?.count == 16)
        await loupe.giveItTime()
        #expect(loupe.capture.requests.isEmpty && loupe.isClosed)
    }

    @Test("With the loupe off, or without the permission of macOS, there is no picture")
    func off() async throws {
        let loupe = try LoupeFixture(magnification: nil)
        defer { loupe.finish() }
        loupe.draw()
        await loupe.giveItTime()
        #expect(loupe.capture.requests.isEmpty && loupe.isClosed)
    }

    @Test("If macOS gives no picture, the overlay looks as usual and nobody asks for another one")
    func refusedPicture() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.draw()
        await loupe.expectRequests(1)
        loupe.capture.answer(nil)
        await loupe.expectClosed()
        loupe.pauses.endAll()
        await loupe.giveItTime()
        #expect(loupe.capture.requests.count == 1)
    }

    @Test("The choice of a small cell closes the loupe, and the grid that fades out has no picture either")
    func smallCell() async throws {
        let loupe = try await LoupeFixture.open()
        defer { loupe.finish() }
        loupe.draw("ASD")
        #expect(loupe.isClosed)
        // The small cells fade out in the place that they had before the loupe opened.
        let fading = loupe.view.grids
        let cell = try #require(loupe.frame("AS").subgridRegion).frame(in: loupe.drawing.field)
        #expect(fading.count == 1)
        expectRect(try #require(fading.first).frame, equals: cell)

        loupe.pauses.endAll()
        await loupe.giveItTime()
        #expect(loupe.capture.requests.count == 1)
    }

    @Test("Nothing of a picture stays after the overlay has hidden, and one that comes later is thrown away")
    func hide() async throws {
        let loupe = try await LoupeFixture.open()
        defer { loupe.finish() }
        loupe.pauses.end(betweenPictures)
        await loupe.expectRequests(2)
        loupe.view.clear()
        #expect(loupe.view.drawing == nil && loupe.view.canvas.sublayers == nil && loupe.view.grids.isEmpty)
        loupe.capture.answer(.solid())
        await loupe.giveItTime()
        #expect(loupe.view.drawing == nil && loupe.view.canvas.sublayers == nil && loupe.view.grids.isEmpty)
    }

    // MARK: Only what is on the screen

    /// What can take the place of a frame while it is drawn.
    enum NextRequest: CaseIterable { case hide, anotherCell, theSameCell }

    @Test("A frame that is dropped before anybody sees it gets no picture", arguments: NextRequest.allCases)
    func droppedFrame(next: NextRequest) async throws {
        let loupe = try LoupeFixture(), screen = try LoupeOnScreen(loupe)
        defer { loupe.finish() }
        screen.present("A", generation: 1)
        await mainQueueTurn()
        screen.afterDrawing.once { [unowned screen] in
            MainActor.assumeIsolated {
                #expect(loupe.drawing.loupe != nil)
                switch next {
                case .hide: screen.presenter.hide(generation: 3)
                case .anotherCell: screen.present("AD", generation: 3)
                case .theSameCell: screen.present("AS", generation: 3)
                }
            }
        }
        screen.present("AS", generation: 2)
        await mainQueueTurn()
        await loupe.giveItTime()
        let shown = loupe.view.drawing?.frame.presentationGeneration
        #expect(shown == (next == .hide ? nil : 3))
        let areas: [CGRect] = switch next {
        case .hide: []
        case .anotherCell: [loupe.area("AD")]
        case .theSameCell: [loupe.area("AS")]
        }
        #expect(loupe.capture.requests.map(\.area) == areas)
    }

    @Test("The request to hide the overlay stops the pictures at once, before the main thread hides it",
          arguments: [4, 5])
    func requestToHide(generation: UInt64) async throws {
        let loupe = try LoupeFixture(), screen = try LoupeOnScreen(loupe)
        defer { loupe.finish() }
        screen.present("AS", generation: 4)
        await loupe.expectRequests(1)
        loupe.capture.beforeThePicture.once { [unowned screen] in
            MainActor.assumeIsolated {
                screen.presenter.hide(generation: generation)
                #expect(loupe.drawing.loupe != nil)
            }
        }
        loupe.capture.answer(.solid())
        #expect(await eventually { loupe.capture.permissions == [false] })
        await mainQueueTurn()
        #expect(loupe.view.drawing == nil && loupe.capture.requests.count == 1)
    }

    /// The main thread is busy, and meanwhile the person closes the grid and opens it again.
    @Test("A new grid shows no picture of the one before, also if it comes before that one has gone from the screen",
          arguments: [true, false])
    func gridAfterARequestToHide(hasPicture: Bool) async throws {
        let loupe = try LoupeFixture(), screen = try LoupeOnScreen(loupe)
        defer { loupe.finish() }
        screen.present("AS", generation: 1)
        await loupe.expectRequests(1)
        if hasPicture { await loupe.showPicture() }
        screen.presenter.hide(generation: 2)
        for (generation, letters) in ["", "A", "AS"].enumerated() {
            screen.present(letters, generation: UInt64(3 + generation))
        }
        await mainQueueTurn()
        #expect(loupe.drawing.frame.presentationGeneration == 5 && loupe.drawing.loupe != nil)
        #expect(loupe.shownPicture == nil)
        await loupe.expectRequests(2)
        if !hasPicture {
            #expect(loupe.capture.answer(.solid(.systemBlue)), "this one was for the grid before")
            #expect(await eventually { loupe.capture.permissions == [false] })
            #expect(loupe.shownPicture == nil)
        }
        await loupe.showPicture()
        #expect(loupe.capture.permissions == [hasPicture, true])
    }

    // MARK: New pictures and new drawings

    @Test("A newer picture replaces the older one. If macOS refuses one, the loupe closes")
    func newerPicture() async throws {
        let loupe = try await LoupeFixture.open()
        defer { loupe.finish() }
        loupe.pauses.end(betweenPictures)
        await loupe.expectRequests(2)
        #expect(loupe.capture.requests[1] == loupe.capture.requests[0])
        await loupe.showPicture(.solid(.systemBlue))

        loupe.pauses.end(betweenPictures)
        await loupe.expectRequests(3)
        loupe.capture.answer(nil)
        await loupe.expectClosed()
    }

    @Test("A new drawing of the same cell keeps the picture, without a new request")
    func newDrawing() async throws {
        let picture = CGImage.solid(), loupe = try await LoupeFixture.open(picture)
        defer { loupe.finish() }
        loupe.draw()
        #expect(loupe.shownPicture === picture)
        await loupe.giveItTime()
        #expect(loupe.capture.requests.count == 1)
    }

    // MARK: One loupe for each choice

    @Test("A closed loupe stays closed for its cell until the overlay hides")
    func closedLoupe() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.draw()
        await loupe.expectRequests(1)
        loupe.capture.answer(nil)
        await loupe.expectClosed()
        for scale in [2, 1] as [CGFloat] {
            loupe.draw(scale: scale)
            await loupe.giveItTime()
            #expect(loupe.capture.requests.count == 1 && loupe.isClosed)
        }
        loupe.view.clear()
        loupe.draw()
        await loupe.expectRequests(2)
    }

    @Test("For a cell that is no longer chosen, no picture is taken")
    func nextCell() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.draw("AS")
        await loupe.expectRequests(1)
        loupe.draw("AD")
        await loupe.expectRequests(2)
        loupe.capture.answer(.solid())
        #expect(await eventually { loupe.capture.permissions == [false] })
        loupe.capture.answer(.solid())
        #expect(await eventually { loupe.capture.permissions == [false, true] })
        #expect(await eventually { loupe.drawing.openLoupe != nil })
    }

    @Test("If the loupe becomes possible while a cell is chosen, the next cell is the first one with it")
    func possibleOnlyLater() async throws {
        let loupe = try LoupeFixture(magnification: nil)
        defer { loupe.finish() }
        loupe.draw("AS")
        loupe.conditions.magnification = 2
        loupe.draw("AS")
        await loupe.giveItTime()
        #expect(loupe.capture.requests.isEmpty && loupe.isClosed)
        loupe.draw("AD")
        await loupe.expectRequests(1)
    }

    @Test("If macOS takes the permission away and gives it back, the loupe of the same cell stays closed")
    func lostPermission() async throws {
        let loupe = try await LoupeFixture.open(at: "AS")
        defer { loupe.finish() }
        loupe.conditions.magnification = nil
        loupe.draw("AS")
        #expect(loupe.isClosed)
        loupe.conditions.magnification = 2
        loupe.draw("AS")
        await loupe.giveItTime()
        #expect(loupe.isClosed && loupe.capture.requests.count == 1)
        loupe.draw("AD")
        await loupe.expectRequests(2)
    }

    // MARK: Password fields

    /// When a password field gets the keyboard, or the screen is locked.
    enum Protection: CaseIterable { case beforeTheChoice, beforeThePicture, beforeTheNextRequest, beforeANewDrawing }

    @Test("Next to a password field, no picture is taken, drawn or kept, and the loupe does not come back after it",
          arguments: Protection.allCases)
    func passwordField(when: Protection) async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.conditions.isProtected = when == .beforeTheChoice
        loupe.draw()
        if when != .beforeTheChoice { await loupe.expectRequests(1) }
        if [.beforeTheNextRequest, .beforeANewDrawing].contains(when) { await loupe.showPicture() }
        loupe.conditions.isProtected = true
        switch when {
        case .beforeTheChoice: await loupe.giveItTime()
        case .beforeThePicture:
            loupe.capture.answer(.solid())
            #expect(await eventually { loupe.capture.permissions == [false] })
        case .beforeTheNextRequest: loupe.pauses.end(betweenPictures)
        case .beforeANewDrawing:
            loupe.draw()
            #expect(loupe.isClosed)
        }
        await loupe.expectClosed()
        let requests = loupe.capture.requests.count
        #expect(requests == (when == .beforeTheChoice ? 0 : 1))

        loupe.conditions.isProtected = false
        loupe.draw()
        await loupe.giveItTime()
        #expect(loupe.isClosed && loupe.capture.requests.count == requests)
    }

    // MARK: Time

    /// What can happen next to an open loupe. Each of these closes it if its time is over.
    enum NextStep: CaseIterable { case timer, request, drawing }

    private func expectClosed(_ loupe: LoupeFixture, at step: NextStep, timer: Duration) async {
        switch step {
        case .timer:
            #expect(await eventually { loupe.pauses.count(timer) > 0 })
            loupe.pauses.end(timer)
        case .request: loupe.pauses.end(betweenPictures)
        case .drawing: loupe.draw()
        }
        await loupe.expectClosed()
    }

    @Test("A picture goes when it is 0.9 seconds old, whatever happens next", arguments: NextStep.allCases)
    func oldPicture(next: NextStep) async throws {
        let loupe = try await LoupeFixture.open()
        defer { loupe.finish() }
        loupe.conditions.now += longestAge
        await expectClosed(loupe, at: next, timer: longestAge)
        #expect(loupe.capture.requests.count == 1)
    }

    @Test("An old picture goes also while the next one is on its way, and that one is thrown away")
    func oldPictureDuringARequest() async throws {
        let loupe = try await LoupeFixture.open()
        defer { loupe.finish() }
        loupe.pauses.end(betweenPictures)
        await loupe.expectRequests(2)
        await expectClosed(loupe, at: .timer, timer: longestAge)
        loupe.capture.answer(.solid(.systemBlue))
        await loupe.giveItTime()
        #expect(loupe.isClosed)
    }

    @Test("The age of a picture counts from its request, not from its arrival")
    func ageCountsFromTheRequest() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.draw("AS")
        await loupe.expectRequests(1)
        loupe.conditions.now += .milliseconds(400)
        await loupe.showPicture()
        #expect(await eventually { loupe.pauses.count(.milliseconds(500)) == 1 })

        // A picture that took too long is not shown.
        loupe.draw("AD")
        await loupe.expectRequests(2)
        loupe.conditions.now += longestAge
        loupe.capture.answer(.solid())
        await loupe.expectClosed()
    }

    @Test("The loupe closes after 30 seconds, whatever happens next, and new pictures do not extend that time",
          arguments: NextStep.allCases)
    func longestTime(next: NextStep) async throws {
        let loupe = try await LoupeFixture.open()
        defer { loupe.finish() }
        for count in 1...37 {
            loupe.conditions.now += .milliseconds(800)
            loupe.pauses.end(betweenPictures)
            await loupe.expectRequests(count + 1)
            await loupe.showPicture()
        }
        // 29.6 seconds are over, so the last picture may stay for 0.4 seconds.
        loupe.conditions.now += .milliseconds(400)
        await expectClosed(loupe, at: next, timer: .milliseconds(400))
        await loupe.giveItTime()
        #expect(loupe.capture.requests.count == 38)
    }

    // MARK: What it looks like

    @Test("Nothing shines through the picture, and the grid over it keeps its opacity")
    func opaquePicture() async throws {
        let loupe = try await LoupeFixture.open(theme: ["appearance.opacity": 0.5], reduceMotion: true)
        defer { loupe.finish() }
        var layer = loupe.view.layer?.layer(named: OverlayLayerName.loupePicture)
        while let current = layer {
            #expect(current.opacity == 1, "\(current.name ?? "A layer without a name")")
            layer = current.superlayer
        }
        let names = loupe.drawing.root.sublayers?.map(\.name)
        #expect(names == [OverlayLayerName.loupe, OverlayLayerName.grid, OverlayLayerName.window])
        #expect(loupe.drawing.grid.opacity == 0.5 && loupe.drawing.window.opacity == 1)
        #expect(loupe.view.material.isHidden && loupe.drawing.grid.layer(named: OverlayLayerName.backdrop) == nil)

        // Without the loupe, the grid lies on its material again, and both have the opacity together.
        loupe.draw("A")
        #expect(loupe.view.gridPane.opacity == 0.5 && loupe.view.grids == [loupe.drawing.grid])
        #expect(loupe.drawing.grid.opacity == 1 && !loupe.view.material.isHidden)
    }

    @Test("A cell in the corner of the display keeps its 16 labels on the display, each over its own small cell")
    func cornerCell() async throws {
        let loupe = try await LoupeFixture.open(at: "AA", magnification: 2.5, reduceMotion: true)
        defer { loupe.finish() }
        let cell = try #require(loupe.drawing.selectedRegion).frame
        expectRect(cell, equals: CGRect(x: 0, y: 0, width: 90 * 2.5, height: 56.25 * 2.5))
        let labels = try #require(loupe.drawing.labels.sublayers)
        #expect(labels.count == 16)
        for (index, label) in labels.enumerated() {
            // A label lies on whole pixels, so it can be half a pixel away.
            #expect(abs(label.frame.midX - (CGFloat(index % 4) + 0.5) * cell.width / 4) <= 0.25)
            #expect(abs(label.frame.midY - (CGFloat(index / 4) + 0.5) * cell.height / 4) <= 0.25)
            #expect(loupe.drawing.root.bounds.contains(label.frame))
        }
        // The mark moves with its point, which is 45 points to the right and 28 down.
        let mark = try #require(loupe.drawing.root.layer(named: OverlayLayerName.reticle))
        #expect(mark.position == CGPoint(x: 45 * 2.5, y: 28 * 2.5))
    }

    @Test("The mark of an item stays at the item, while the loupe already shows the cell of the destination")
    func markOutsideTheLoupe() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        loupe.view.show(loupe.frame("AS").with(\.reticle, NormalizedGridPoint(x: 0.75, y: 0.5)))
        await loupe.expectRequests(1)
        await loupe.showPicture()
        let mark = try #require(loupe.drawing.root.layer(named: OverlayLayerName.reticle))
        #expect(mark.position == CGPoint(x: 1_080, y: 450))
        #expect(loupe.growths.filter { $0.layer === mark }.allSatisfy {
            $0.animation.fromValue as? CGPoint == mark.position
        })
    }

    // MARK: How it grows

    /// Where a layer appears, in points of the display.
    private func place(of layer: CALayer, in drawing: OverlayDrawing) -> CGRect {
        drawing.root.convert((layer as? CAShapeLayer)?.path?.boundingBoxOfPath ?? layer.bounds, from: layer)
    }

    @Test("At first everything has its real size, and the loupe grows slowly at both ends")
    func growth() async throws {
        let loupe = try await LoupeFixture.open()
        defer { loupe.finish() }
        let drawing = loupe.drawing, open = try #require(drawing.openLoupe)
        let usual = OverlayDrawing(of: drawing.frame, size: .oneDisplay, scale: 2)
        #expect(!loupe.growths.isEmpty)
        for (layer, growth) in loupe.growths {
            #expect(growth.beginTime == open.openedAt && growth.duration == 0.42 && growth.toValue == nil)
            var first: [Float] = [0, 0], second = first
            growth.timingFunction?.getControlPoint(at: 1, values: &first)
            growth.timingFunction?.getControlPoint(at: 2, values: &second)
            #expect(first[1] == 0 && second[1] == 1)
            // From here on, the drawing stands at the start of the motion.
            layer.setValue(growth.fromValue, forKeyPath: try #require(growth.keyPath))
        }
        for name in [
            OverlayLayerName.grid, OverlayLayerName.gridLines, OverlayLayerName.selectedRegion,
            OverlayLayerName.subgrid,
        ] {
            let layer = try #require(drawing.root.layer(named: name))
            let same = try #require(usual.root.layer(named: name))
            let place = place(of: layer, in: drawing), usualPlace = self.place(of: same, in: usual)
            #expect(abs(place.minX - usualPlace.minX) < 0.001 && abs(place.maxX - usualPlace.maxX) < 0.001, "\(name)")
            #expect(abs(place.minY - usualPlace.minY) < 0.001 && abs(place.maxY - usualPlace.maxY) < 0.001, "\(name)")
        }
        for (label, same) in zip(drawing.labels.sublayers ?? [], usual.labels.sublayers ?? []) {
            #expect(abs(label.position.x - same.position.x) < 0.5 && abs(label.position.y - same.position.y) < 0.5)
        }
        // The picture lies exactly over what it shows. So it needs no fade.
        let picture = place(of: try #require(drawing.root.layer(named: OverlayLayerName.loupe)), in: drawing)
        #expect(abs(picture.minX - open.plan.source.minX) < 0.001 && abs(picture.maxX - open.plan.source.maxX) < 0.001)
        #expect(abs(picture.minY - open.plan.source.minY) < 0.001 && abs(picture.maxY - open.plan.source.maxY) < 0.001)
    }

    @Test("With UI animations off, or with Reduce Motion, the loupe has its full size at once",
          arguments: [(false, false), (true, true)])
    func withoutMotion(uiAnimations: Bool, reduceMotion: Bool) async throws {
        let loupe = try await LoupeFixture.open(
            theme: ["appearance.animations": .boolean(uiAnimations)], reduceMotion: reduceMotion)
        defer { loupe.finish() }
        #expect(loupe.growths.isEmpty && loupe.drawing.openLoupe != nil)
    }

    @Test("A new drawing while the loupe grows goes on with the motion, and one after it moves nothing")
    func newDrawingDuringTheGrowth() async throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        var again: [LoupeFixture.Growth] = []
        // At once after the first picture, however busy the Mac is.
        loupe.afterRedraw = { [unowned loupe] in
            loupe.draw()
            again = loupe.growthsOnScreen
        }
        loupe.draw()
        await loupe.expectRequests(1)
        await loupe.showPicture()
        let openedAt = try #require(loupe.drawing.openLoupe).openedAt
        #expect(again.count == loupe.growths.count && again.allSatisfy { $0.animation.beginTime == openedAt })

        try await Task.sleep(for: .milliseconds(430))
        loupe.draw()
        #expect(loupe.growthsOnScreen.isEmpty && loupe.drawing.openLoupe != nil)
    }
}

@Suite("Where the loupe lies")
struct OverlayLoupePlanTests {
    private let display = CGRect(origin: .zero, size: .oneDisplay)

    @Test("The loupe lies around the enlarged cell and shows 1.7 times as much")
    func middle() {
        let cell = CGRect(x: 630, y: 393.75, width: 90, height: 56.25)
        let plan = OverlayLoupePlan(cell: cell, area: display, magnification: 2)
        expectRect(plan.enlarge(cell), equals: CGRect(x: 585, y: 365.625, width: 180, height: 112.5))
        expectRect(plan.destination, equals: CGRect(x: 522, y: 326.25, width: 306, height: 191.25))
        #expect(plan.anchor == CGPoint(x: 675, y: 421.875))
    }

    @Test("In a corner, the loupe and the enlarged cell move onto the display")
    func corner() {
        let cell = CGRect(x: 0, y: 0, width: 90, height: 56.25)
        let plan = OverlayLoupePlan(cell: cell, area: display, magnification: 2)
        expectRect(plan.enlarge(cell), equals: CGRect(x: 0, y: 0, width: 180, height: 112.5))
        expectRect(plan.destination, equals: CGRect(x: 0, y: 0, width: 306, height: 191.25))
    }

    @Test("The loupe of a cell at the upper edge lies below the camera housing, and shows the cell from its first line")
    @MainActor
    func cameraHousing() throws {
        let loupe = try LoupeFixture()
        defer { loupe.finish() }
        let display = DisplayDescriptor(
            id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_440, height: 900),
            cameraHousing: DesktopRect(x: 628, y: 0, width: 184, height: 32))
        loupe.view.show(loupe.frame("AK").with(\.geometry, OverlayGeometry(display: display)))
        let plan = try #require(loupe.drawing.loupe).plan
        #expect(plan.destination.minY == 32 && abs(plan.source.minY) < 0.001 && plan.source.minY >= 0)
    }

    @Test("Every enlarged cell is completely visible, and the picture shows it where the grid has it",
          arguments: [1.1, 1.5, 2, 2.5], [0, 32] as [CGFloat])
    func everyCell(magnification: Double, housing: CGFloat) {
        let area = display.divided(atDistance: housing, from: .minYEdge).remainder
        func roomy(_ rect: CGRect) -> CGRect { rect.insetBy(dx: -0.001, dy: -0.001) }
        for row in 0..<16 {
            for column in 0..<16 {
                let cell = CGRect(x: CGFloat(column) * 90, y: CGFloat(row) * 56.25, width: 90, height: 56.25)
                let plan = OverlayLoupePlan(cell: cell, area: area, magnification: magnification)
                #expect(roomy(area).contains(plan.destination))
                #expect(roomy(plan.destination).contains(plan.enlarge(cell)))
                let shown = plan.enlarge(plan.source)
                let place = plan.destination
                #expect(abs(shown.minX - place.minX) < 0.001 && abs(shown.maxX - place.maxX) < 0.001)
                #expect(abs(shown.minY - place.minY) < 0.001 && abs(shown.maxY - place.maxY) < 0.001)
                // Without any room for an error, because there is nothing to take a picture of beside the display.
                #expect(display.contains(plan.source))
            }
        }
    }

    @Test("At the start of the motion, each point of a layer lies where the loupe took it from")
    func shrinking() {
        let plan = OverlayLoupePlan(
            cell: CGRect(x: 90, y: 112.5, width: 90, height: 56.25), area: display, magnification: 2)
        // The transform of a layer counts from its position.
        let position = CGPoint(x: 720, y: 450)
        let transform = CATransform3DGetAffineTransform(plan.shrinking(position))
        for point in [plan.anchor, position, .zero, CGPoint(x: 145, y: 150)] {
            let moved = CGPoint(x: point.x - position.x, y: point.y - position.y).applying(transform)
            let wanted = plan.shrink(point)
            #expect(abs(position.x + moved.x - wanted.x) < 0.001 && abs(position.y + moved.y - wanted.y) < 0.001)
        }
        #expect(plan.shrink(plan.anchor) == plan.anchor)
    }
}
