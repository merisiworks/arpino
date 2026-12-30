/// The names of the layers that draw the overlay, so that a test can find each one.
///
///     root                          the whole display
///     ├─ loupe
///     │  └─ loupePicture
///     ├─ grid                       the part of the grid that is visible
///     │  ├─ backdrop
///     │  ├─ edgeGlow
///     │  ├─ border
///     │  ├─ continuousBorder        in Continuous Grid
///     │  ├─ gridLines
///     │  ├─ selectedRegion
///     │  ├─ subgrid
///     │  └─ labels
///     │     └─ cellLabel …
///     ├─ window                     the part of the display that the overlay covers
///     │  ├─ guidanceHalo
///     │  ├─ nudgeCrosshair
///     │  ├─ reticle
///     │  ├─ freeModeMark
///     │  ├─ freeModeDragOrigin
///     │  ├─ statusCard
///     │  │  └─ status
///     │  └─ badge
///     └─ statusCard                 instead, where a window leaves room beside it
///
/// Without an open loupe, `OverlayView` takes the grid out of this tree and puts it on its material.
///
/// Quick Mode has a `quickHint` for each control in `window`. Below them are a `quickLine` for each label that lies
/// beside its control, and the `quickControl` around the chosen control. For the choice of an area, `quickAreas` has
/// the lines between the areas.
enum OverlayLayerName {
    static let root = "arpino.overlay.root"
    static let loupe = "arpino.overlay.loupe"
    static let loupePicture = "arpino.overlay.loupePicture"
    static let window = "arpino.overlay.window"
    static let grid = "arpino.overlay.grid"
    static let backdrop = "arpino.overlay.backdrop"
    static let edgeGlow = "arpino.overlay.edgeGlow"
    static let border = "arpino.overlay.border"
    static let continuousBorder = "arpino.overlay.continuousBorder"
    static let gridLines = "arpino.overlay.gridLines"
    static let selectedRegion = "arpino.overlay.selectedRegion"
    static let subgrid = "arpino.overlay.subgrid"
    static let labels = "arpino.overlay.labels"
    static let cellLabel = "arpino.overlay.cellLabel"
    static let guidanceHalo = "arpino.overlay.guidanceHalo"
    static let nudgeCrosshair = "arpino.overlay.nudgeCrosshair"
    static let reticle = "arpino.overlay.reticle"
    static let freeModeMark = "arpino.overlay.freeModeMark"
    static let freeModeDragOrigin = "arpino.overlay.freeModeDragOrigin"
    static let badge = "arpino.overlay.badge"
    static let status = "arpino.overlay.status"
    static let statusCard = "arpino.overlay.statusCard"
    static let quickHint = "arpino.overlay.quickHint"
    static let quickLine = "arpino.overlay.quickLine"
    static let quickControl = "arpino.overlay.quickControl"
    static let quickAreas = "arpino.overlay.quickAreas"
}
