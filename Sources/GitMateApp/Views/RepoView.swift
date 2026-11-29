import GitMateCore
import SwiftUI

/// The selected repo, right of the sidebar: its header, then what its state calls for.
/// Every button shows exactly what the core's `availability(_:)` returns.
struct RepoView: View {
    let item: RepoItem
    let commands: Commands

    var body: some View {
        VStack(spacing: 0) {
            RepoHeader(item: item)
            Hairline()
            VStack(alignment: .leading, spacing: HUDStyle.Content.gap) {
                switch item.state {
                case .loading:
                    Spacer()
                case .missing:
                    NoticeBar(tone: .error, text: Strings.RepoView.missing) {
                        Button(Strings.Menu.removeRepo) { commands.remove(item) }
                            .buttonStyle(.hud(.secondary))
                        Button(Strings.Actions.locate) { commands.locate(item) }
                            .buttonStyle(.hud(.primary))
                    }
                    Spacer()
                case .needsApproval(let keys):
                    ApprovalView(item: item, keys: keys, commands: commands)
                case .failed(let problem):
                    ProblemNotice(text: problem.summary, details: problem.details)
                    Spacer()
                case .ready(let status):
                    ReadyView(item: item, status: status, commands: commands)
                }
            }
            .padding(HUDStyle.Content.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The repo's name and folder on the left; its branch and ahead/behind on the right.
private struct RepoHeader: View {
    let item: RepoItem

    var body: some View {
        HStack(alignment: .top, spacing: HUDStyle.Header.gap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: HUDStyle.Header.titleSize, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(RepoPresentation.folderPath(item.id.path, home: NSHomeDirectory()))
                    .font(.system(size: HUDStyle.secondarySize, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: HUDStyle.Header.gap)
            VStack(alignment: .trailing, spacing: 2) {
                if case .ready(let status) = item.state {
                    HStack(spacing: HUDStyle.Header.gap) {
                        BranchChip(name: RepoPresentation.branchName(status.head))
                        // A gone upstream has no counts to show (its warning line says why).
                        if let upstream = status.upstream, !upstream.gone {
                            Text("↑\(upstream.ahead) ↓\(upstream.behind)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(
                                    "\(Strings.Sidebar.toPush(upstream.ahead)), \(Strings.Sidebar.toPull(upstream.behind))"
                                )
                        }
                    }
                }
            }
        }
        .padding(HUDStyle.Header.padding)
    }
}

/// The current branch, in HeadsUp's model chip style. Switching branches comes with step 4.
private struct BranchChip: View {
    let name: String

    var body: some View {
        Label(name, systemImage: Symbols.branch)
            .font(.system(size: HUDStyle.bodySize, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, HUDStyle.BranchChip.padding)
            .frame(height: HUDStyle.BranchChip.height)
            .background(HUDStyle.Colors.raise, in: RoundedRectangle(cornerRadius: HUDStyle.BranchChip.cornerRadius))
    }
}

/// A repo whose status was read: notices, the warning line, and the changed files or a line
/// saying there are none. Its actions come with the steps that build them (ADR-001 §11).
private struct ReadyView: View {
    let item: RepoItem
    let status: RepoStatus
    let commands: Commands

    var body: some View {
        if let problem = item.problem {
            ProblemNotice(text: RepoPresentation.problemLine(problem), details: problem.details)
        }
        if let notice = RepoPresentation.syncNotice(status) {
            if notice.isDiverged {
                // With tracked changes, merge's reason says what to do first.
                NoticeBar(tone: .warning, text: notice.text, detail: item.availability(.merge).reason) {
                    OpenInTerminalButton(item: item, commands: commands)
                }
            } else {
                NoticeBar(tone: .info, text: notice.text, detail: notice.detail) {}
            }
        }
        if let warning = item.warning {
            Label(warning, systemImage: Symbols.warning)
                .foregroundStyle(HUDStyle.Colors.warn)
        }
        if status.changes.isEmpty {
            Spacer()
            Text(RepoPresentation.noChangesLine(status))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            Spacer()
        } else {
            ChangesList(changes: status.changes)
        }
    }
}

/// Open in Terminal, as a card button in a notice.
private struct OpenInTerminalButton: View {
    let item: RepoItem
    let commands: Commands

    var body: some View {
        Button {
            commands.openInTerminal(item)
        } label: {
            Label(Strings.Menu.openInTerminal, systemImage: Symbols.terminal)
        }
        .buttonStyle(.hud(.secondary))
    }
}

/// The changed files: status letter, folder and name. It scrolls on its own; the rest stays put.
private struct ChangesList: View {
    let changes: [Change]

    var body: some View {
        VStack(alignment: .leading, spacing: HUDStyle.Files.gap) {
            Text(Strings.RepoView.changesTitle(changes.count))
                .font(.system(size: HUDStyle.secondarySize, weight: .semibold))
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(changes, id: \.path) { change in
                        ChangeRow(change: change)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ChangeRow: View {
    let change: Change

    var body: some View {
        let (folder, file) = RepoPresentation.pathParts(change.path)
        HStack(spacing: HUDStyle.Files.gap) {
            Text(RepoPresentation.letter(change.kind))
                .font(.system(size: HUDStyle.Files.chipFontSize, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: HUDStyle.Files.chipSize, height: HUDStyle.Files.chipSize)
                .background(HUDStyle.Colors.chip, in: RoundedRectangle(cornerRadius: HUDStyle.Files.chipCornerRadius))
            HStack(spacing: 0) {
                Text(folder).foregroundStyle(.secondary)
                Text(file)
            }
            .lineLimit(1)
            .truncationMode(.head)
        }
        .frame(height: HUDStyle.Files.rowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Strings.RepoView.kindName(change.kind)), \(folder)\(file)")
    }
}

/// The repo's own settings that could run commands: listed as they are, with Allow.
private struct ApprovalView: View {
    let item: RepoItem
    let keys: [String]
    let commands: Commands

    var body: some View {
        NoticeBar(tone: .warning, text: Strings.RepoView.needsApproval) {
            OpenInTerminalButton(item: item, commands: commands)
            Button(Strings.Actions.allow, action: item.allow)
                .buttonStyle(.hud(.primary))
        }
        ScrollView {
            Text(keys.joined(separator: "\n"))
                .font(.system(size: HUDStyle.Drawer.fontSize, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(HUDStyle.Drawer.padding)
        }
        .frame(maxHeight: HUDStyle.Drawer.maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(HUDStyle.Colors.codeBackground, in: RoundedRectangle(cornerRadius: HUDStyle.Drawer.cornerRadius))
        Spacer()
    }
}
