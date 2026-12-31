public enum GridFrameFactory {
    public static let physicalKeyMatrix =
        GridInteractionConfiguration.macOSDefault.physicalKeyMatrix


    public static func makeFullGrid(
        presentationGeneration: UInt64,
        environment: RuntimeEnvironment,
        display: DisplayDescriptor
    ) -> OverlayFrame? {
        makeGridFrame(
            presentationGeneration: presentationGeneration,
            environment: environment,
            display: display,
            interaction: .fullGrid
        )
    }

    /// Only list a click-and-exit key when the active profile offers it.
    public static func freeModeHint(
        _ keys: FreeModeKeyBindings, actions: InOverlayActionBindings? = nil
    ) -> String {
        let exit = actions.flatMap { FreeModeButtonBindings.clickAndExitKey(in: keys, actions: $0) }
            .map { "\(InOverlayActionBindings.displayName(forPhysicalKey: $0)) click & exit · " } ?? ""
        let speeds = FreeModeSpeedModifier.allCases.map {
            InOverlayActionBindings.displayName(forPhysicalKey: keys.speeds.physicalKey(for: $0))
        }.joined(separator: "/")
        return "\(keys.directions.guidanceLabel) move · \(keys.scroll.guidanceLabel) scroll · "
            + "\(speeds) speed · \(keys.buttons.guidanceLabel) press · \(exit)\(KeyLegends.glyph(forKey: "G")) grid"
    }

    public static func makeGridFrame(
        presentationGeneration: UInt64,
        environment: RuntimeEnvironment,
        display: DisplayDescriptor,
        interaction: InteractionSnapshot,
        freeMode: FreeModeSnapshot? = nil,
        freeModePendingDragOrigin: NormalizedGridPoint? = nil,
        freeModeActivationOrigin: NormalizedGridPoint? = nil
    ) -> OverlayFrame? {
        guard case .resolved(let geometry) =
            environment.overlayGeometryAuthority.resolve(
                displayID: display.id,
                in: environment.displaySnapshot
            )
        else {
            return nil
        }
        return makeGridFrame(
            presentationGeneration: presentationGeneration,
            environment: environment,
            geometry: geometry,
            interaction: interaction,
            freeMode: freeMode,
            freeModePendingDragOrigin: freeModePendingDragOrigin,
            freeModeActivationOrigin: freeModeActivationOrigin
        )
    }

    public static func makeGridFrame(
        presentationGeneration: UInt64,
        environment: RuntimeEnvironment,
        display: DisplayDescriptor,
        selection: GridSelectionSnapshot
    ) -> OverlayFrame? {
        makeGridFrame(
            presentationGeneration: presentationGeneration,
            environment: environment,
            display: display,
            interaction: InteractionSnapshot(
                stage: selection.stage,
                selectedRegion: selection.selectedRegion,
                subgridRegion: selection.subgridRegion,
                reticle: selection.reticle,
                gridResolution: selection.gridResolution,
                keyMatrix: selection.keyMatrix
            )
        )
    }

    public static func makeFullGrid(
        presentationGeneration: UInt64,
        environment: RuntimeEnvironment,
        geometry: ResolvedOverlayGeometry
    ) -> OverlayFrame? {
        makeGridFrame(
            presentationGeneration: presentationGeneration,
            environment: environment,
            geometry: geometry,
            interaction: .fullGrid
        )
    }

    public static func makeGridFrame(
        presentationGeneration: UInt64,
        environment: RuntimeEnvironment,
        geometry: ResolvedOverlayGeometry,
        interaction: InteractionSnapshot,
        freeMode: FreeModeSnapshot? = nil,
        freeModePendingDragOrigin: NormalizedGridPoint? = nil,
        freeModeActivationOrigin: NormalizedGridPoint? = nil,
        quickMode: Bool = false
    ) -> OverlayFrame? {
        let displaySnapshot = environment.displaySnapshot
        guard
            environment.overlayGeometryAuthority.accepts(
                geometry,
                in: displaySnapshot
            )
        else {
            return nil
        }
        guard let displayGeometryStamp = geometry.display.displayGeometryStamp else {
            return nil
        }
        return makeFrame(
            presentationGeneration: presentationGeneration,
            environment: environment,
            geometryGeneration: geometry.generation,
            scope: geometry.scope,
            activeWindowIdentity: geometry.activeWindowIdentity,
            displayTarget: geometry.displayTarget,
            display: geometry.display,
            displayViewport: geometry.displayViewport,
            windowViewport: .full,
            displayGeometryStamp: displayGeometryStamp,
            interaction: interaction,
            freeMode: freeMode,
            freeModePendingDragOrigin: freeModePendingDragOrigin,
            freeModeActivationOrigin: freeModeActivationOrigin,
            quickMode: quickMode
        )
    }

    public static func makeCoordinatedGridPresentation(
        presentationGeneration: UInt64,
        environment: RuntimeEnvironment,
        geometry: CoordinatedOverlayGeometry,
        interaction: InteractionSnapshot
    ) -> CoordinatedOverlayPresentation? {
        let snapshot = environment.displaySnapshot
        let logicalDisplays = snapshot.logicalDisplays
        guard
            geometry.scope == .activeWindow,
            geometry.regions.count > 1,
            environment.overlayGeometryAuthority.accepts(
                geometry,
                in: snapshot
            )
        else {
            return nil
        }
        let canonicalIndex = Dictionary(
            uniqueKeysWithValues: logicalDisplays.enumerated().map {
                ($0.element.id, $0.offset)
            }
        )
        let regions = geometry.regions.sorted { lhs, rhs in
            guard
                let lhsIndex = canonicalIndex[lhs.displayTarget.displayID],
                let rhsIndex = canonicalIndex[rhs.displayTarget.displayID]
            else {
                return false
            }
            return lhsIndex < rhsIndex
        }
        guard
            regions.allSatisfy({
                canonicalIndex[$0.displayTarget.displayID] != nil
            })
        else {
            return nil
        }
        let displayOrdinals = regions.compactMap {
            canonicalIndex[$0.displayTarget.displayID].map { $0 + 1 }
        }
        guard displayOrdinals.count == regions.count else { return nil }
        let sharedDisplayPosition =
            "Displays \(displayOrdinals.map { String($0) }.joined(separator: ", "))"
                + " of \(logicalDisplays.count)"
        let units: [CoordinatedOverlayPresentationUnit] = regions.compactMap {
            region -> CoordinatedOverlayPresentationUnit? in
            guard let frame = makeFrame(
                presentationGeneration: presentationGeneration,
                environment: environment,
                geometryGeneration: geometry.generation,
                scope: geometry.scope,
                activeWindowIdentity: geometry.activeWindowIdentity,
                displayTarget: region.displayTarget,
                display: region.display,
                displayViewport: region.displayViewport,
                windowViewport: region.windowViewport,
                displayGeometryStamp: region.displayGeometryStamp,
                displayPositionOverride: sharedDisplayPosition,
                interaction: interaction
            ) else {
                return nil
            }
            return CoordinatedOverlayPresentationUnit(
                region: region,
                frame: frame
            )
        }
        guard units.count == regions.count else { return nil }
        return CoordinatedOverlayPresentation(units: units)
    }

    private static func makeFrame(
        presentationGeneration: UInt64,
        environment: RuntimeEnvironment,
        geometryGeneration: UInt64,
        scope: OverlayScope,
        activeWindowIdentity: ActiveWindowGeometryIdentity?,
        displayTarget: DisplayTarget,
        display: DisplayDescriptor,
        displayViewport: DisplayViewport,
        windowViewport: DisplayViewport,
        displayGeometryStamp: DisplayGeometryStamp,
        displayPositionOverride: String? = nil,
        interaction: InteractionSnapshot,
        freeMode: FreeModeSnapshot? = nil,
        freeModePendingDragOrigin: NormalizedGridPoint? = nil,
        freeModeActivationOrigin: NormalizedGridPoint? = nil,
        quickMode: Bool = false
    ) -> OverlayFrame? {
        let logicalDisplays = environment.displaySnapshot.logicalDisplays
        guard
            display.id == displayTarget.displayID,
            displayTarget.displayGeneration
                == environment.displaySnapshot.generation,
            displayTarget.desktopContextGeneration
                == environment.displaySnapshot.desktopContextGeneration,
            display.displayGeometryStamp == displayGeometryStamp,
            let displayIndex = logicalDisplays.firstIndex(where: {
                $0.id == displayTarget.displayID
            })
        else {
            return nil
        }
        // Preserve projection dimensions for Free and Quick annotations
        // without allocating invisible grid cells.
        let layout = (scope == .pointerSelectedDisplay && freeMode?.isActive == true)
            || (scope == .activeWindow && quickMode)
            ? GridFrameLayout.withoutCells(interaction.gridResolution)
            : GridFrameLayout.make(interaction: interaction)
        let nudge = scope == .pointerSelectedDisplay
            ? interaction.nudge
            : nil
        let presentationState = GridOverlayPresentationState(
            interaction: interaction
        )
        let frame = OverlayFrame(
            presentationGeneration: presentationGeneration,
            configurationGeneration: environment.configurationGeneration,
            displayGeneration: environment.displaySnapshot.generation,
            desktopContextGeneration: environment.displaySnapshot.desktopContextGeneration,
            geometryGeneration: geometryGeneration,
            capabilityGeneration: environment.capability.generation,
            scope: scope,
            activeWindowIdentity: activeWindowIdentity,
            displayID: display.id,
            displayViewport: displayViewport,
            windowViewport: windowViewport,
            displayGeometryStamp: displayGeometryStamp,
            displayPosition: displayPositionOverride
                ?? "Display \(displayIndex + 1) of \(logicalDisplays.count)",
            hasFullFieldBoundary: true,
            cells: layout.cells,
            presentationState: presentationState,
            pointerEffectsAvailable: environment.capability.pointerEffects
                && (scope == .pointerSelectedDisplay || environment.activeWindowGridActionsAvailable),
            activeWindowGridActionsAvailable: environment.activeWindowGridActionsAvailable,
            selectedRegion: interaction.selectedRegion,
            subgridRegion: interaction.subgridRegion,
            reticle: interaction.reticle,
            nudge: nudge,
            continuousPreview: interaction.continuousPreview,
            freeMode: freeMode?.withMovementKeys(environment.freeModeConfiguration?.keyBindings.map {
                Self.freeModeHint($0, actions: environment.capability.pointerEffects
                    && environment.freeModeConfiguration?.configuration?.pointerLocation != nil
                    ? environment.inOverlayActions : nil)
            }),
            freeModePendingDragOrigin: freeModePendingDragOrigin,
            freeModeActivationOrigin: freeModeActivationOrigin,
            pointerSelection: interaction.pointerSelection,
            fieldColumns: layout.fieldColumns,
            fieldRows: layout.fieldRows,
            labelColumns: layout.labelColumns,
            labelRows: layout.labelRows,
            labelRegion: layout.labelRegion,
            theme: environment.theme
        )
        return frame.annotatingActionKey(environment.inOverlayActions.confirmKeyName)
            .annotatingClickLayout(legacy: environment.inOverlayActions.isLegacyClickLayout)
            .annotatingScopeToggle(scopeToggleHint(environment: environment, scope: frame.scope))
    }

    /// Only where a tap of the Display key really swaps the scope.
    static func scopeToggleHint(environment: RuntimeEnvironment, scope: OverlayScope) -> String? {
        guard !environment.windowGridHasOwnShortcut,
              let tap = environment.activationGestures.display else { return nil }
        return tap.instruction + (scope == .pointerSelectedDisplay
            ? " again for the front window" : " again for the whole display")
    }

}

/// Shared, pure grid grammar. It contains no display, runtime, or pointer authority.
public struct GridFrameLayout: Equatable, Sendable {
    public let cells: [GridCell]
    public let fieldColumns: Int
    public let fieldRows: Int
    public let labelColumns: Int
    public let labelRows: Int
    public let labelRegion: NormalizedGridRect

    fileprivate static func withoutCells(_ resolution: GridResolution) -> Self {
        Self(cells: [], fieldColumns: resolution.columns, fieldRows: resolution.rows,
             labelColumns: resolution.columns, labelRows: resolution.rows, labelRegion: .full)
    }

    /// Every stage labels its choices from the matrix that accepted the
    /// snapshot's keys.
    public static func make(interaction: InteractionSnapshot) -> Self {
        let resolution = interaction.gridResolution
        let labels = interaction.keyMatrix.labels
        return switch interaction.stage {
        case .fullGrid:
            Self(
                cells: fullGridCells(for: resolution, labels: labels),
                fieldColumns: resolution.columns,
                fieldRows: resolution.rows,
                labelColumns: resolution.columns,
                labelRows: resolution.rows,
                labelRegion: .full
            )
        case .rowSelected:
            Self(
                cells: remainingColumnCells(for: resolution, labels: labels),
                fieldColumns: resolution.columns,
                fieldRows: resolution.rows,
                labelColumns: resolution.columns,
                labelRows: 1,
                labelRegion: interaction.selectedRegion ?? .full
            )
        case .cellSelected, .resolved:
            Self(
                cells: subgridCells(labels: labels),
                fieldColumns: resolution.columns,
                fieldRows: resolution.rows,
                labelColumns: 4,
                labelRows: 4,
                labelRegion: interaction.subgridRegion ?? .full
            )
        }
    }

    private static func fullGridCells(for resolution: GridResolution, labels: [String]) -> [GridCell] {
        let rowKeys = Array(labels.prefix(resolution.rows))
        let columnKeys = Array(labels.prefix(resolution.columns))
        return rowKeys.flatMap { rowKey in
            columnKeys.map { columnKey in rowKey + columnKey }
        }.enumerated().map { index, label in
            GridCell(
                label: label,
                column: index % resolution.columns,
                row: index / resolution.columns
            )
        }
    }
    private static func subgridCells(labels: [String]) -> [GridCell] {
        labels.enumerated().map { index, key in
            GridCell(label: key, column: index % 4, row: index / 4)
        }
    }
    private static func remainingColumnCells(for resolution: GridResolution, labels: [String]) -> [GridCell] {
        labels.prefix(resolution.columns).enumerated().map { index, key in
            GridCell(label: key, column: index, row: 0)
        }
    }
}
