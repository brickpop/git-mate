import AppKit
import GitMateCore
import SwiftUI

/// The selected repo, right of the sidebar (repo view v2): the info bar, the Recent commits panel,
/// then the body. The body is empty while the repo loads, a simple block when there is nothing to
/// commit, or a form when there is (`RepoPresentation.body`). Every control shows what the core's
/// `availability(_:)` returns. The repo's name is in the window title only. Nothing here takes
/// focus by itself: selecting a repo leaves it in the sidebar.
struct RepoView: View {
    let item: RepoItem
    let commands: Commands

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let showsCommits = commands.selection.showsCommits
        let content = RepoPresentation.body(
            state: item.state, problem: item.problem, fetchedByUser: item.fetchedByUser,
            availability: { item.availability($0) })
        VStack(alignment: .leading, spacing: HUDStyle.Content.gap) {
            InfoBar(item: item, commands: commands)
            CommitsPanel(item: item, commands: commands)
            // The open panel covers the body: nothing that changes the repo stays on screen.
            if !showsCommits {
                Group {
                    switch content {
                    case .empty:
                        Spacer()
                    case .simple(let block):
                        SimpleBody(item: item, block: block, commands: commands)
                    case .form(let status, let footerLinks):
                        FormBody(item: item, statusLine: status, footerLinks: footerLinks, commands: commands)
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(HUDStyle.Content.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The form and the simple block fade into each other; the panel grows and shrinks.
        .animation(reduceMotion ? nil : HUDStyle.Motion.standard, value: Mode(content))
        .animation(reduceMotion ? nil : HUDStyle.Motion.standard, value: showsCommits)
    }

    /// Which of the body's shapes shows, for the animation.
    private enum Mode {
        case empty, simple, form

        init(_ body: RepoPresentation.Body) {
            switch body {
            case .empty: self = .empty
            case .simple: self = .simple
            case .form: self = .form
            }
        }
    }
}

// MARK: Info bar

/// The folder and the fetch time on the left; on the right, one column with the branch selector
/// and the sync control below it, as wide as each other (160–260 pt).
private struct InfoBar: View {
    let item: RepoItem
    let commands: Commands

    var body: some View {
        HStack(alignment: .top, spacing: HUDStyle.Info.gap) {
            VStack(alignment: .leading, spacing: HUDStyle.Info.lineGap) {
                Text(RepoPresentation.folderPath(item.id.path, home: NSHomeDirectory()))
                    .font(.system(size: HUDStyle.secondarySize, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(height: HUDStyle.Info.controlHeight)
                FetchLine(item: item)
                    .frame(height: HUDStyle.Info.controlHeight)
            }
            Spacer(minLength: HUDStyle.Info.gap)
            if case .ready(let status) = item.state {
                VStack(spacing: HUDStyle.Info.lineGap) {
                    BranchSelector(item: item, name: RepoPresentation.branchName(status.head), commands: commands)
                    SyncControl(item: item, status: status)
                }
                .frame(minWidth: HUDStyle.Info.columnMinWidth, maxWidth: HUDStyle.Info.columnMaxWidth)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

/// Under the path: "Fetched 2 min ago", "Fetching…" while it runs, or "Couldn't fetch · Details"
/// after a failed fetch.
private struct FetchLine: View {
    let item: RepoItem

    var body: some View {
        Group {
            if item.activity == .fetch {
                Text(Strings.Activity.running(.fetch))
            } else if let problem = item.problem, problem.action == .fetch {
                HStack(spacing: HUDStyle.Info.dotGap) {
                    Text(Strings.Fetch.failed).foregroundStyle(HUDStyle.Colors.alertText)
                    Text("·")
                    DetailsLink(details: problem.details)
                }
            } else {
                // Redrawn each minute, so "2 min ago" moves on by itself.
                TimelineView(.everyMinute) { context in
                    if let line = RepoPresentation.fetchedLine(
                        lastFetch: item.lastFetch, fetchedByUser: item.fetchedByUser, now: context.date)
                    {
                        Text(line)
                    }
                }
            }
        }
        .font(.system(size: HUDStyle.secondarySize))
        .foregroundStyle(.secondary)
    }
}

/// The current branch, full width, its name truncated in the middle; it opens the branch menu
/// (⌘B).
private struct BranchSelector: View {
    let item: RepoItem
    let name: String
    let commands: Commands

    var body: some View {
        let switching = item.availability(.switchBranch)
        Button {
            commands.showBranchMenu(item)
        } label: {
            HStack(spacing: HUDStyle.Info.iconGap) {
                Image(systemName: Symbols.branch)
                    .foregroundStyle(.secondary)
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if switching != .hidden {
                    Image(systemName: Symbols.menuArrow)
                        .font(.system(size: HUDStyle.Info.arrowSize, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: HUDStyle.bodySize, weight: .medium))
            .outlineBox()
        }
        .buttonStyle(.plain)
        .disabled(switching != .enabled)
        .help(switching.reason ?? Strings.Menu.switchBranch)
        .accessibilityLabel(name)
        .accessibilityHint(Strings.Menu.switchBranch)
        .background(MenuAnchor { commands.branchSelector = $0 })
        // The list is read ahead, in the background, so it is there when the menu opens.
        .task(id: name) { item.loadBranches(now: false) }
    }
}

/// "Fetch" on the left, ahead and behind on the right: one outline button that fetches (⌘R).
/// "Fetching…" after a spinner while it runs (and greyed out), a red ⓧ before the label after a
/// failed fetch (a click tries again).
private struct SyncControl: View {
    let item: RepoItem
    let status: RepoStatus

    var body: some View {
        let upstream = status.upstream.flatMap { $0.gone ? nil : $0 }
        let fetching = item.activity == .fetch
        let failed = item.problem?.action == .fetch
        let title = fetching ? Strings.Activity.running(.fetch) : Strings.Menu.fetch
        // It works as usual while Recent commits is open: the info bar stays visible.
        Button {
            item.fetch()
        } label: {
            HStack(spacing: HUDStyle.Info.digitGap) {
                // A hidden copy of the longest label keeps its width, so the control (and the branch
                // selector above it) never changes size when a fetch starts or ends.
                ZStack(alignment: .leading) {
                    FetchLabel(title: Strings.Activity.running(.fetch), fetching: true, failed: false).hidden()
                    FetchLabel(title: title, fetching: fetching, failed: failed)
                }
                Spacer(minLength: 0)
                if let upstream {
                    // Diverged: both in warn.
                    let diverged = upstream.ahead > 0 && upstream.behind > 0
                    Group {
                        Text("↑\(upstream.ahead)")
                        Text("↓\(upstream.behind)")
                    }
                    .foregroundStyle(diverged ? AnyShapeStyle(HUDStyle.Colors.warn) : AnyShapeStyle(.secondary))
                }
            }
            // As the branch selector above it: the label in primary, medium.
            .font(.system(size: HUDStyle.bodySize, weight: .medium))
            .monospacedDigit()
            .outlineBox()
        }
        .buttonStyle(.plain)
        .disabled(fetching || item.availability(.fetch) != .enabled)
        // With no digits, the tooltip and VoiceOver say why ("Not pushed yet · Fetch (⌘R)").
        .help(RepoPresentation.syncHelp(status))
        .accessibilityLabel(
            upstream.map {
                [title, Strings.Sidebar.toPush($0.ahead), Strings.Sidebar.toPull($0.behind)].joined(separator: ", ")
            } ?? (fetching ? title : RepoPresentation.syncHelp(status)))
    }
}

/// The sync control's label: a spinner while it fetches, or a red ⓧ after a failed fetch, then
/// its title.
private struct FetchLabel: View {
    let title: String
    let fetching: Bool
    let failed: Bool

    var body: some View {
        HStack(spacing: HUDStyle.Info.iconGap) {
            if fetching {
                ProgressView().controlSize(.mini)
            } else if failed {
                Image(systemName: Symbols.error).foregroundStyle(HUDStyle.Colors.alert)
            }
            Text(title)
        }
    }
}

extension View {
    /// HeadsUp's outline control: 24 pt tall, 10 pt inside padding, a hairline border.
    fileprivate func outlineBox() -> some View {
        modifier(OutlineBox())
    }
}

private struct OutlineBox: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: HUDStyle.Info.cornerRadius)
        content
            .padding(.horizontal, HUDStyle.Info.controlPadding)
            .frame(maxWidth: .infinity, minHeight: HUDStyle.Info.controlHeight, maxHeight: HUDStyle.Info.controlHeight)
            .overlay(
                shape.strokeBorder(
                    HUDStyle.Colors.line, lineWidth: HUDStyle.lineWidth(contrast: contrast, displayScale: displayScale))
            )
            .contentShape(shape)
    }
}

// MARK: Simple mode

/// Nothing to commit: a description, one main button and text links, centered in the body. The
/// config lines to approve are listed under the description.
private struct SimpleBody: View {
    let item: RepoItem
    let block: RepoPresentation.SimpleBlock
    let commands: Commands

    var body: some View {
        VStack(spacing: HUDStyle.Simple.gap) {
            Spacer(minLength: 0)
            VStack(spacing: HUDStyle.Info.lineGap) {
                // A line that blocks nothing, in warn, above the state's own text.
                if let warning = block.warning {
                    Description(text: warning, tone: .warning)
                }
                Description(text: block.description, tone: block.tone)
            }
            .frame(maxWidth: HUDStyle.Simple.descriptionMaxWidth)
            if !block.configKeys.isEmpty {
                ScrollView {
                    Text(block.configKeys.joined(separator: "\n"))
                        .font(.system(size: HUDStyle.Drawer.fontSize, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(HUDStyle.Drawer.padding)
                }
                // A height range, not fixedSize, for the reason in `Description`.
                .frame(
                    maxWidth: HUDStyle.Simple.descriptionMaxWidth, minHeight: HUDStyle.Drawer.minHeight,
                    maxHeight: HUDStyle.Drawer.maxHeight
                )
                .background(
                    HUDStyle.Colors.codeBackground, in: RoundedRectangle(cornerRadius: HUDStyle.Drawer.cornerRadius))
            }
            if let main = block.main {
                MainButton(control: main, isAccent: block.mainIsAccent, minWidth: HUDStyle.Simple.mainMinWidth) {
                    commands.perform(main.action, on: item)
                }
            }
            if !block.links.isEmpty {
                Links(item: item, controls: block.links, commands: commands)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The simple block's description: secondary, or in warn with ⚠, or in red with ⓧ.
private struct Description: View {
    let text: String
    let tone: RepoPresentation.Tone

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HUDStyle.Simple.iconGap) {
            switch tone {
            case .normal: EmptyView()
            case .warning: Image(systemName: Symbols.warning).accessibilityHidden(true)
            case .error: Image(systemName: Symbols.error).accessibilityHidden(true)
            }
            // No fixedSize here: it makes the text's height its full wrapped height at any proposed
            // width, and when the split view measures the column's minimum, at a width near 0,
            // that is one character per line, hundreds of points. The column's minimum height then
            // outgrows the window, which centres the content and clips it top and bottom.
            Text(text)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
        }
        .font(.system(size: HUDStyle.bodySize))
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
        // A warning or an error is announced; the calm line of a clean repo isn't, on every selection.
        .announcing(tone == .normal ? nil : text)
    }

    private var color: AnyShapeStyle {
        switch tone {
        case .normal: AnyShapeStyle(.secondary)
        case .warning: AnyShapeStyle(HUDStyle.Colors.warn)
        case .error: AnyShapeStyle(HUDStyle.Colors.alertText)
        }
    }
}

/// A HUD card button for the body's main action or Commit, with its keycap; greyed out with its
/// reason as a tooltip.
private struct MainButton: View {
    let control: RepoPresentation.Control
    let isAccent: Bool
    var minWidth: CGFloat = 0
    let action: @MainActor () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            HStack(spacing: HUDStyle.CardButton.gap) {
                Text(control.title)
                if let key = control.key { Keycap(key: key) }
            }
            .frame(minWidth: minWidth)
        }
        .buttonStyle(.hud(isAccent ? .primary : .secondary))
        .disabled(control.availability != .enabled)
        .help(control.availability.reason ?? "")
        .accessibilityLabel(control.title)
    }
}

/// Text links separated by "·": Stash, Pop stash, Open in Terminal, Details…
private struct Links: View {
    let item: RepoItem
    let controls: [RepoPresentation.Control]
    let commands: Commands

    var body: some View {
        HStack(spacing: HUDStyle.Info.dotGap) {
            ForEach(Array(controls.enumerated()), id: \.offset) { index, control in
                if index > 0 {
                    Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                LinkButton(item: item, control: control, commands: commands)
            }
        }
        .font(.system(size: HUDStyle.secondarySize))
    }
}

/// One text link. Details opens git's whole output in a popover; the others act at once.
private struct LinkButton: View {
    let item: RepoItem
    let control: RepoPresentation.Control
    let commands: Commands

    var body: some View {
        if control.action == .details {
            DetailsLink(details: detailsText(item))
        } else {
            Button(control.key.map { "\(control.title) \($0)" } ?? control.title) {
                commands.perform(control.action, on: item)
            }
            .buttonStyle(.link)
            .disabled(control.availability != .enabled)
            .help(control.availability.reason ?? "")
            .accessibilityLabel(control.title)
        }
    }
}

/// The output a Details link shows: the last failed action's, or the failed status read's.
@MainActor
private func detailsText(_ item: RepoItem) -> String {
    if let problem = item.problem { return problem.details }
    if case .failed(let failure) = item.state { return failure.details }
    return ""
}

/// "Details": opens git's whole output, mono and selectable, in a popover.
private struct DetailsLink: View {
    let details: String

    private let isShown = State(initialValue: false)

    var body: some View {
        Button(Strings.Actions.details) { isShown.wrappedValue = true }
            .buttonStyle(.link)
            .popover(isPresented: isShown.projectedValue, arrowEdge: .bottom) {
                ScrollView {
                    Text(details)
                        .font(.system(size: HUDStyle.Drawer.fontSize, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(HUDStyle.Drawer.padding)
                }
                .frame(width: HUDStyle.Drawer.popoverWidth)
                .frame(maxHeight: HUDStyle.Drawer.maxHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
    }
}

// MARK: Form mode

/// Changes to commit: the status line when needed, the files, the message field, and the footer
/// with its links on the left and Commit on the right, edge to edge.
private struct FormBody: View {
    let item: RepoItem
    let statusLine: RepoPresentation.StatusLine?
    let footerLinks: [RepoPresentation.Control]
    let commands: Commands

    var body: some View {
        VStack(alignment: .leading, spacing: HUDStyle.Content.gap) {
            if let statusLine {
                StatusLineView(item: item, line: statusLine, commands: commands)
            }
            if case .ready(let status) = item.state {
                ChangesList(item: item, changes: status.changes)
                MessageField(item: item, selection: commands.selection)
                    .frame(height: HUDStyle.Message.height)
                    .background(
                        HUDStyle.Colors.raise, in: RoundedRectangle(cornerRadius: HUDStyle.Message.cornerRadius))
                HStack(spacing: HUDStyle.CardButton.spacing) {
                    Links(item: item, controls: footerLinks, commands: commands)
                    Spacer()
                    let ticks = RepoPresentation.ticks(selected: item.selectedChanges, changes: status.changes)
                    let commit = item.availability(.commit)
                    let control = RepoPresentation.Control(
                        .commit, RepoPresentation.commitTitle(selected: ticks.ticked, of: ticks.of),
                        key: Strings.Keys.commandReturn, availability: commit)
                    MainButton(control: control, isAccent: true) { commands.perform(.commit, on: item) }
                }
            }
        }
    }
}

/// One line above the files: an icon, the text, and its links on the right. Not a box.
private struct StatusLineView: View {
    let item: RepoItem
    let line: RepoPresentation.StatusLine
    let commands: Commands

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HUDStyle.Status.gap) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            // No fixedSize, for the reason in `Description`.
            Text(line.text)
                .foregroundStyle(line.kind == .failed ? AnyShapeStyle(HUDStyle.Colors.alertText) : color)
                .textSelection(.enabled)
            Spacer(minLength: HUDStyle.Status.gap)
            Links(item: item, controls: line.links, commands: commands)
        }
        .font(.system(size: HUDStyle.secondarySize))
        // A warning or a failure is announced; behind and ahead aren't, on every selection.
        .announcing(line.kind == .warning || line.kind == .failed ? line.text : nil)
    }

    private var symbol: String {
        switch line.kind {
        case .behind: Symbols.behind
        case .ahead: Symbols.ahead
        case .warning: Symbols.warning
        case .failed: Symbols.error
        }
    }

    private var color: AnyShapeStyle {
        switch line.kind {
        case .behind, .ahead: AnyShapeStyle(.secondary)
        case .warning: AnyShapeStyle(HUDStyle.Colors.warn)
        case .failed: AnyShapeStyle(HUDStyle.Colors.alertText)
        }
    }
}

/// The changed files, each with its tick, and Select all above them. The list scrolls on its own;
/// the message and the footer stay put. A conflicted file can't be ticked.
private struct ChangesList: View {
    let item: RepoItem
    let changes: [Change]

    var body: some View {
        let ticked = Set(item.selectedChanges.map(\.path))
        let ticks = RepoPresentation.ticks(selected: item.selectedChanges, changes: changes)
        VStack(alignment: .leading, spacing: HUDStyle.Files.gap) {
            HStack {
                Text(Strings.RepoView.changesTitle(changes.count))
                    .font(.system(size: HUDStyle.secondarySize, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                // Two sources make the checkbox mixed while some files are ticked and some aren't.
                Toggle(
                    sources: [
                        Binding(get: { ticks.ticked > 0 }, set: { item.selectAll($0) }),
                        Binding(get: { ticks.ticked == ticks.of }, set: { item.selectAll($0) }),
                    ],
                    isOn: \.self
                ) {
                    Text(Strings.RepoView.selectAll)
                }
                .toggleStyle(.checkbox)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(changes, id: \.path) { change in
                        ChangeRow(
                            change: change,
                            isTicked: Binding(
                                get: { ticked.contains(change.path) }, set: { _ in item.toggle(change.path) })
                        )
                        .disabled(change.kind == .conflicted)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// One changed file: its tick, status letter, folder and name, and the warning glyph when it looks
/// like a secret (it then starts unticked).
private struct ChangeRow: View {
    let change: Change
    let isTicked: Binding<Bool>

    var body: some View {
        let (folder, file) = RepoPresentation.pathParts(change.path)
        Toggle(isOn: isTicked) {
            HStack(spacing: HUDStyle.Files.gap) {
                Text(RepoPresentation.letter(change.kind))
                    .font(.system(size: HUDStyle.Files.chipFontSize, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: HUDStyle.Files.chipSize, height: HUDStyle.Files.chipSize)
                    .background(
                        HUDStyle.Colors.chip, in: RoundedRectangle(cornerRadius: HUDStyle.Files.chipCornerRadius))
                HStack(spacing: 0) {
                    Text(folder).foregroundStyle(.secondary)
                    Text(file)
                }
                .lineLimit(1)
                .truncationMode(.head)
                if change.looksSecret {
                    Image(systemName: Symbols.warning)
                        .foregroundStyle(HUDStyle.Colors.warn)
                        .help(Strings.RepoView.looksSecret)
                }
            }
        }
        .toggleStyle(.checkbox)
        .frame(height: HUDStyle.Files.rowHeight)
        .accessibilityLabel(
            [Strings.RepoView.kindName(change.kind), folder + file]
                .joined(separator: ", ") + (change.looksSecret ? ". " + Strings.RepoView.looksSecret : ""))
    }
}
