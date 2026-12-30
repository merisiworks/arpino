import Testing
@testable import ArpinoCore

@Test("A frame counts only once it is current, and only until the next one")
func newerFrameReplacesOlderOne() {
    let frames = OverlayFrameCounter()
    let first = frames.next()
    #expect(!frames.isCurrent(first))
    frames.makeCurrent(first)
    #expect(frames.isCurrent(first))

    let second = frames.next()
    #expect(second > first)
    #expect(frames.isCurrent(first), "the first one counts until the second is made")
    frames.makeCurrent(second)
    #expect(!frames.isCurrent(first))
    #expect(frames.isCurrent(second))
}

@Test("Hiding the overlay gets a number above every frame, and no frame counts after it")
func hidingEndsEveryFrame() throws {
    let frames = OverlayFrameCounter()
    #expect(frames.end() == nil, "nothing to hide")
    let frame = frames.next()
    frames.makeCurrent(frame)
    let hide = try #require(frames.end())
    #expect(hide > frame)
    #expect(!frames.isCurrent(frame))
    #expect(!frames.isCurrent(hide))
    #expect(frames.end() == nil, "hidden already")
    #expect(frames.next() > hide)
}
