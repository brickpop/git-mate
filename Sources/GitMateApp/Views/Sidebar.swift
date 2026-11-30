import AppKit
import GitMateCore
import SwiftUI

/// The repo list: a native source list in the user's order. Drag a row to reorder it; drop
/// folders between rows to add them there, or anywhere else on the list to add them at the end.
/// A click or ↩ puts focus in the message field; ↑↓ only change the selection.
struct Sidebar: View {
    let commands: Commands

    private let isTargeted = State(initialValue: false)

    var body: some View {
        let model = commands.model
        List(selection: Binding(get: { commands.selection.id }, set: { select($0) })) {
            Section(Strings.Sidebar.title) {
                ForEach(model.repos, id: \.id) { item in
                    SidebarRow(item: item)
                        .contextMenu { RepoMenu(item: item, commands: commands) }
                }
                .onMove { model.move(from: $0, to: $1) }
                .onInsert(of: DroppedFolders.types) { index, providers in
                    commands.add(providers, at: index)
                }
            }
        }
        .listStyle(.sidebar)
        .onKeyPress(.return) {
            guard let id = commands.selection.id else { return .ignored }
            commands.select(id, focus: true)
            return .handled
        }
        .onDrop(of: DroppedFolders.types, isTargeted: isTargeted.projectedValue) { providers in
            commands.add(providers)
            return true
        }
        .overlay {
            if isTargeted.wrappedValue {
                RoundedRectangle(cornerRadius: HUDStyle.Sidebar.dropRingRadius)
                    .strokeBorder(Color.accentColor, lineWidth: HUDStyle.Sidebar.dropRing)
                    .padding(HUDStyle.Sidebar.dropRing)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension Sidebar {
    /// The list's selection changed: by a click, which moves focus on to the message field, or
    /// by the keyboard, which keeps it in the list.
    private func select(_ id: RepoID?) {
        let type = NSApp.currentEvent?.type
        commands.select(id, focus: type == .leftMouseDown || type == .leftMouseUp)
    }
}

/// One repo: its icon chip, name and second line, and on the right at most one status glyph,
/// the native change-count badge and ahead/behind.
private struct SidebarRow: View {
    let item: RepoItem

    var body: some View {
        let row = RepoPresentation.row(
            name: item.name, state: item.state, activity: item.activity, problem: item.problem)
        HStack(spacing: HUDStyle.Sidebar.rowGap) {
            Image(systemName: Symbols.repo)
                .font(.system(size: HUDStyle.Sidebar.chipIconSize))
                .foregroundStyle(.secondary)
                .frame(width: HUDStyle.Sidebar.chipSize, height: HUDStyle.Sidebar.chipSize)
                .background(
                    HUDStyle.Colors.chip, in: RoundedRectangle(cornerRadius: HUDStyle.Sidebar.chipCornerRadius))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .lineLimit(1)
                if !row.subtitle.isEmpty {
                    Text(row.subtitle)
                        .font(.system(size: HUDStyle.secondarySize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                if let glyph = row.glyph {
                    StatusGlyph(glyph: glyph)
                }
                if let aheadBehind = row.aheadBehind {
                    Text(aheadBehind)
                        .font(.system(size: HUDStyle.Sidebar.meta))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .badge(row.changeCount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }
}

/// The row's one status glyph.
private struct StatusGlyph: View {
    let glyph: RepoPresentation.Glyph

    var body: some View {
        switch glyph {
        case .busy:
            ProgressView().controlSize(.mini)
        case .warning:
            Image(systemName: Symbols.warning).foregroundStyle(HUDStyle.Colors.warn)
        case .error:
            Image(systemName: Symbols.error).foregroundStyle(HUDStyle.Colors.alert)
        }
    }
}

/// The right-click menu of a sidebar row.
private struct RepoMenu: View {
    let item: RepoItem
    let commands: Commands

    var body: some View {
        Button(Strings.Menu.showInFinder) { commands.showInFinder(item) }
            .disabled(!commands.hasFolder(item))
        Button(Strings.Menu.openInTerminal) { commands.openInTerminal(item) }
            .disabled(!commands.hasFolder(item))
        Button(Strings.Menu.fetch) { item.fetch() }
            .disabled(item.availability(.fetch) != .enabled)
        Divider()
        Button(Strings.Menu.removeRepo) { commands.remove(item) }
    }
}
