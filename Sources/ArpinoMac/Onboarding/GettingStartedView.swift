import AppKit
import SwiftUI

/// Draws a `GettingStartedState`. Nothing here moves, so there is no motion to reduce.
struct GettingStartedView: View {
    let state: GettingStartedState
    let perform: (AppMenus.Command) -> Void
    let pressYellowButton: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let problem = state.problemWithCopy {
                besideSymbol("exclamationmark.circle.fill", .orange) { line(problem) }
                Divider()
            }
            row(.permission) {
                line(state.line(of: .permission))
                sentence(state.aboutThePage).foregroundStyle(.secondary)
                nextStep("Open System Settings", .checkPermissions)
            }
            row(.grid) { line(state.line(of: .grid)) }
            row(.click) {
                pointerActionsSwitch
                sentence(GettingStartedState.aboutPointerActions).foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    YellowButton(press: pressYellowButton)
                    line(state.line(of: .click))
                }
                .padding(.top, 4)
            }
            if state.firstOpenRow == nil {
                Divider()
                ending
            }
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
    }

    /// A row that is done needs only its title. With the wrong copy of the app, the person should not begin at all.
    private func row(_ row: GettingStartedState.Row, @ViewBuilder details: () -> some View) -> some View {
        let isDone = state.isDone(row)
        let isNext = state.firstOpenRow == row && state.problemWithCopy == nil
        return besideSymbol(
            isDone ? "checkmark.circle.fill" : "\(row.rawValue).circle\(isNext ? ".fill" : "")",
            isDone ? .green : isNext ? .accentColor : .secondary
        ) {
            Text(state.title(of: row))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(isDone ? "Done" : "Not done yet")
            if !isDone, state.problemWithCopy == nil { details() }
        }
        .foregroundStyle(isNext ? .primary : .secondary)
    }

    private func besideSymbol(_ name: String, _ color: Color, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: name).font(.title2).foregroundStyle(color).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8, content: content)
        }
    }

    private func line(_ line: GettingStartedState.Line) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sentence(line.text)
            if let button = line.button { nextStep(button.title, button.command) }
        }
    }

    /// With all the lines that it needs. A stack may give it less room and cut it off.
    private func sentence(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }

    /// The button that brings the person further. Return presses it.
    private func nextStep(_ title: String, _ command: AppMenus.Command) -> some View {
        Button(title) { perform(command) }
            .keyboardShortcut(.defaultAction)
            .tabStop { perform(command) }
    }

    /// The switch is at the far end, so that nobody who aims at the yellow button turns it off.
    private var pointerActionsSwitch: some View {
        let areOn = state.facts.pointerActionsAreOn
        let turn = { perform(areOn ? .turnOffPointerActions : .turnOnPointerActions) }
        return HStack {
            Text("Pointer Actions").accessibilityHidden(true)
            Spacer()
            Toggle("Pointer Actions", isOn: Binding(get: { areOn }, set: { _ in turn() }))
                .toggleStyle(.switch)
                .labelsHidden()
                .tabStop(turn)
                .disabled(!areOn && !state.facts.canTurnOnPointerActions)
        }
    }

    private var ending: some View {
        VStack(alignment: .leading, spacing: 14) {
            line(state.ending).font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 6) {
                ForEach(state.shortcuts, id: \.result) { shortcut in
                    GridRow {
                        Text(shortcut.result).fixedSize().foregroundStyle(.secondary)
                        sentence(shortcut.keys)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            sentence(GettingStartedState.wayBack).foregroundStyle(.secondary)
            Link("User Guide", destination: UserGuide.address).tabStop { NSWorkspace.shared.open(UserGuide.address) }
        }
        .padding(.leading, 36)
    }
}

private struct YellowButton: View {
    let press: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        Button(action: press) {
            Text("Click me")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.black)
                .frame(width: 200, height: 60)
                // The yellow of the system is brown with Increase Contrast.
                .background(Color(red: 1, green: 0.85, blue: 0.3), in: shape)
                .overlay(shape.strokeBorder(.primary, lineWidth: contrast == .increased ? 1.5 : 0))
                .contentShape([.interaction, .focusEffect], shape)
        }
        .buttonStyle(.plain)
        .tabStop(press)
    }
}

private extension View {
    /// Tab reaches the control, and Space presses it, also while Keyboard navigation is off in System Settings, as it
    /// is on a new Mac.
    @ViewBuilder
    func tabStop(_ press: @escaping () -> Void) -> some View {
        if NSApplication.shared.isFullKeyboardAccessEnabled {
            self
        } else {
            focusable(interactions: .edit).onKeyPress(.space) {
                press()
                return .handled
            }
        }
    }
}
