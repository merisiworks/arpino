import ApplicationServices
import ArpinoCore

/// What an app says about one of its elements: a window, a button, a text or another part. One message asks for all of
/// it, so the values belong to the same moment.
struct ElementFacts {
    /// In the words of the app, for example `AXButton`.
    let role: String
    var subrole: String?
    /// Nil if the app does not say it. Many apps do not for a row or a text field.
    var isEnabled: Bool?
    /// Nil if the element has no size, or if nobody knows where it is.
    var frame: DesktopRect?
    /// The element around this one.
    var parent: AXUIElement?
    /// Chromium is the browser engine in Chrome, Edge and many apps, such as VS Code and Spotify. Its hit tests need
    /// care, see `ControlHitTest`.
    var isFromChromium = false
    /// Whether the app has told the position and the size. An element with a size of zero covers nothing, but one
    /// without a known place can be anywhere.
    var isPlaceKnown = true
}

/// What an app says about a point on the screen.
enum Hit {
    case element(AXUIElement)
    /// The app answers that it has nothing there.
    case nothing
}

/// Every question that Arpino asks about other apps, to find the front window and its controls.
///
/// Most of them are messages: the app answers on its main thread, and Arpino waits for it. `AppQuestions` sends them
/// one after the other, with time limits. Nil means that there is no answer: the app was too slow, it gave an error, or
/// the answer makes no sense.
///
/// What a person writes or reads in another app never gets here. The only text is the name of a control, for the search
/// in Quick Mode. The only value is the number of a slider, to find its knob. An app can turn an element into a text
/// field at any moment. So both answers come with the role of the element, in the same message, and count only if it
/// fits. While secure input is active, nobody asks for them.
protocol AccessibilityReading: Sendable {
    // MARK: Without a message

    func application(_ process: pid_t) -> AXUIElement
    func process(of element: AXUIElement) -> pid_t?
    /// Sets how many seconds the next messages to the element can take.
    func setTimeout(_ seconds: Float, for element: AXUIElement)
    /// True while a password field or another secure input is active. No name is read then.
    func secureInputIsActive() -> Bool
    func pageDescription(of process: pid_t, asksChromiumApps: Bool) -> PageDescription

    // MARK: The screen

    func windowOnMenuLevel() -> WindowOnTop?
    /// All windows, from the front to the back.
    func windowsOnScreen() -> [WindowOnTop]
    /// The app that gets the keys.
    func focusedApplication(waiting seconds: Float) -> AXUIElement?
    /// The topmost element at the point, in whatever app. Clicks go through the overlay of Arpino, so it does not
    /// count.
    ///
    /// - Parameter isOwn: Whether the point lies in another window of Arpino.
    func hit(at point: DesktopPoint, isOwn: Bool, waiting seconds: Float) -> Hit?

    // MARK: The window

    /// The window and the element that the app names as focused.
    func focus(in application: AXUIElement) -> (window: AXUIElement?, element: AXUIElement?)?
    /// Nil if the window is minimized or has no frame.
    func window(_ element: AXUIElement) -> FrontWindow?
    /// Calls `changed` when the window moves or closes, and when another one gets the keys. Not every app reports all
    /// of this, so a missing report proves nothing.
    func observe(_ window: FrontWindow, _ changed: @escaping @Sendable () -> Void) -> MacCancellation
    /// The close, minimize and zoom buttons, as the window names them.
    func titleBarButtons(of window: AXUIElement) -> [AXUIElement]?

    // MARK: The elements in it

    func facts(of element: AXUIElement) -> ElementFacts?
    /// Empty if the element has no children.
    func children(of element: AXUIElement) -> [AXUIElement]?
    /// Whether this group is a view of WebKit around a web page.
    func isWebView(_ group: AXUIElement) -> Bool?
    /// The rows of a table that are in view, and its header.
    func visibleRows(of table: AXUIElement) -> [AXUIElement]?
    /// Everything in a web page that is in view.
    func visibleElements(of page: AXUIElement) -> [AXUIElement]?
    /// The names of the styles that a web page has for the element.
    func styles(of element: AXUIElement) -> [String]?
    /// The magnifier in a search field.
    func searchButton(of field: AXUIElement) -> AXUIElement?
    /// What others can do with the element, for example `AXPress`.
    func actions(of element: AXUIElement) -> [String]?
    /// Whether others can change this value. The row of a list says so about `AXSelected`, and the list says so about
    /// `AXSelectedChildren`.
    func canSet(_ attribute: String, of element: AXUIElement) -> Bool?
    /// Whether a pop-up button shows its choices now.
    func isExpanded(_ button: AXUIElement) -> Bool?
    /// How far the knob of a slider has gone, from 0 to 1. Asked only for a slider that does not name its knob.
    func position(of slider: AXUIElement) -> Double?
    /// How many letters a text has. This does not read them. Nil if it has none, or if the element is no text any more.
    func letterCount(of text: AXUIElement) -> Int?
    /// The place of one letter of a text.
    func letter(_ number: Int, of text: AXUIElement) -> DesktopRect?
    /// - Parameter role: What the element was when the search found it. That is never a text field.
    func name(of element: AXUIElement, role: String) -> ControlName?

    /// Asks an app to describe its web pages, see `PageDescription.onRequest`. This is the only message that changes
    /// something in the app.
    func requestPages(of application: AXUIElement, _ attribute: String)
}
