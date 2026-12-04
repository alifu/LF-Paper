//
//  PreviewFindBar.swift
//  LF-Paper
//

import SwiftUI

/// The bar above the Markdown preview: a search field, a case toggle, the match count and
/// previous/next. Return finds the next match, Shift-Return the previous, Escape closes.
struct PreviewFindBar: View {
    @Bindable var session: PreviewFindSession
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            field
            Toggle(isOn: $session.isCaseSensitive) {
                Text("Aa")
            }
            .toggleStyle(.button)
            .help("Match Case")
            Text(session.query.isEmpty ? "" : session.result.label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 72, alignment: .trailing)
            navigationButtons
            Button("Done") { session.hide() }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .onAppear { isFieldFocused = true }
        .onChange(of: session.focusRequest) { isFieldFocused = true }
    }

    private var field: some View {
        TextField("Find in Preview", text: $session.query)
            .textFieldStyle(.roundedBorder)
            .focused($isFieldFocused)
            .onSubmit { Task { await session.next() } }
            .onKeyPress(.return, phases: .down) { press in
                guard press.modifiers.contains(.shift) else { return .ignored }
                Task { await session.previous() }
                return .handled
            }
            .onExitCommand { session.hide() }
            .accessibilityIdentifier("previewFindField")
    }

    private var navigationButtons: some View {
        ControlGroup {
            Button {
                Task { await session.previous() }
            } label: {
                Image(systemName: "chevron.left")
            }
            .help("Previous Match")
            Button {
                Task { await session.next() }
            } label: {
                Image(systemName: "chevron.right")
            }
            .help("Next Match")
        }
        .fixedSize()
        .disabled(session.result.count == 0)
    }
}
