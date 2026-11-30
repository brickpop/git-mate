import GitMateCore
import SwiftUI

/// The selected repo, right of the sidebar: its header, then what its state calls for.
/// Every button shows exactly what the core's `availability(_:)` returns.
struct RepoView: View {
    let item: RepoItem
    let commands: Commands

    var body: some View {
        // A focus request for a view with nothing to take it is dropped, so focus stays in the
        // sidebar and the request doesn't fire later. A loading repo keeps it until it is read.
        let dropsFocus = commands.selection.wantsFocus && focusTarget(item) == .sidebar
        VStack(spacing: 0) {
            RepoHeader(item: item, commands: commands)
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
                            .takesRequestedFocus(commands.selection)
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
        .onChange(of: dropsFocus, initial: true) {
            if dropsFocus { commands.selection.wantsFocus = false }
        }
    }
}

/// What takes focus when a repo is selected by a click, ⌘1–⌘9, ↩ or an add (layout › Keyboard).
private enum FocusTarget {
    /// The message field: there are changes and commit is offered.
    case message
    /// The view's primary button: Push (when ⌘↩ pushes), Pull with nothing to commit, or
    /// Locate…. Merge and Allow are never focused for the user, so a stray Space can't press them.
    case primaryButton
    /// Nothing in the view: focus stays in the sidebar.
    case sidebar
}

/// The repo's focus target; nil while it is loading, as it isn't known yet.
@MainActor
private func focusTarget(_ item: RepoItem) -> FocusTarget? {
    switch item.state {
    case .loading: nil
    case .missing: .primaryButton
    // Allow trusts settings that can run commands: it is never focused for the user, so a stray
    // Space can't press it.
    case .needsApproval, .failed: .sidebar
    case .ready(let status):
        if !status.changes.isEmpty && item.availability(.commit) != .hidden {
            .message
        } else if item.commandReturn == .push || pullIsPrimary(item, status) {
            .primaryButton
        } else {
            .sidebar
        }
    }
}

extension View {
    /// Takes focus when the window asks for it (`Selection.wantsFocus`), then clears the request.
    /// A button takes focus only with keyboard navigation on in System Settings; otherwise focus
    /// stays where it is, in the sidebar.
    fileprivate func takesRequestedFocus(_ selection: Selection, if isOn: Bool = true) -> some View {
        modifier(RequestedFocus(selection: selection, isOn: isOn))
    }
}

private struct RequestedFocus: ViewModifier {
    let selection: Selection
    let isOn: Bool

    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onChange(of: isOn && selection.wantsFocus, initial: true) { _, wanted in
                guard wanted else { return }
                isFocused = true
                selection.wantsFocus = false
            }
    }
}

/// Pull is the view's primary button when it is offered and there is nothing to commit (layout
/// §(c)); with changes, Commit is.
@MainActor
private func pullIsPrimary(_ item: RepoItem, _ status: RepoStatus) -> Bool {
    status.changes.isEmpty && item.availability(.pull) == .enabled
}

/// The repo's name and folder on the left; its branch, ahead/behind and Fetch on the right, with
/// when it last fetched below.
private struct RepoHeader: View {
    let item: RepoItem
    let commands: Commands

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
                        BranchChip(item: item, name: RepoPresentation.branchName(status.head), commands: commands)
                        // A gone upstream has no counts to show (its warning line says why).
                        if let upstream = status.upstream, !upstream.gone {
                            Text("↑\(upstream.ahead) ↓\(upstream.behind)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(
                                    "\(Strings.Sidebar.toPush(upstream.ahead)), \(Strings.Sidebar.toPull(upstream.behind))"
                                )
                        }
                        FetchButton(item: item)
                    }
                    // Redrawn each minute, so "2 min ago" moves on by itself.
                    TimelineView(.everyMinute) { context in
                        if let line = RepoPresentation.fetchedLine(
                            lastFetch: item.lastFetch, fetchedByUser: item.fetchedByUser, now: context.date)
                        {
                            Text(line)
                                .font(.system(size: HUDStyle.secondarySize))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(HUDStyle.Header.padding)
    }
}

/// Fetch this repo (⌘R), as an icon button; a small spinner while it fetches.
private struct FetchButton: View {
    let item: RepoItem

    var body: some View {
        if item.activity == .fetch {
            ProgressView()
                .controlSize(.small)
                .frame(width: HUDStyle.Header.iconButton, height: HUDStyle.Header.iconButton)
                .accessibilityLabel(Strings.Activity.running(.fetch))
        } else {
            let fetch = item.availability(.fetch)
            Button {
                item.fetch()
            } label: {
                Image(systemName: Symbols.fetch)
                    .frame(width: HUDStyle.Header.iconButton, height: HUDStyle.Header.iconButton)
            }
            .buttonStyle(.borderless)
            .disabled(fetch != .enabled)
            .help(fetch.reason ?? Strings.Menu.fetch)
            .accessibilityLabel(Strings.Menu.fetch)
        }
    }
}

/// The current branch, in HeadsUp's model chip style; it opens the branch menu (⌘B).
private struct BranchChip: View {
    let item: RepoItem
    let name: String
    let commands: Commands

    var body: some View {
        let switching = item.availability(.switchBranch)
        Button {
            commands.showBranchMenu(item)
        } label: {
            HStack(spacing: HUDStyle.BranchChip.gap) {
                Label(name, systemImage: Symbols.branch)
                    .lineLimit(1)
                if switching != .hidden {
                    Image(systemName: Symbols.menuArrow)
                        .font(.system(size: HUDStyle.BranchChip.arrowSize, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: HUDStyle.bodySize, weight: .medium))
            .padding(.horizontal, HUDStyle.BranchChip.padding)
            .frame(height: HUDStyle.BranchChip.height)
            .background(HUDStyle.Colors.raise, in: RoundedRectangle(cornerRadius: HUDStyle.BranchChip.cornerRadius))
            .contentShape(RoundedRectangle(cornerRadius: HUDStyle.BranchChip.cornerRadius))
        }
        .buttonStyle(.plain)
        .disabled(switching != .enabled)
        .help(switching.reason ?? Strings.Menu.switchBranch)
        .accessibilityLabel(name)
        .accessibilityHint(Strings.Menu.switchBranch)
        .background(MenuAnchor { commands.branchChip = $0 })
        // The list is read ahead, in the background, so it is there when the menu opens.
        .task(id: name) { item.loadBranches(now: false) }
    }
}

/// A repo whose status was read: notices, the warning line, then the changed files with the
/// message and the action row, or a line saying there are none.
private struct ReadyView: View {
    let item: RepoItem
    let status: RepoStatus
    let commands: Commands

    var body: some View {
        if let problem = item.problem {
            ProblemNotice(text: RepoPresentation.problemLine(problem), details: problem.details) {
                if problem.offersTerminal { OpenInTerminalButton(item: item, commands: commands) }
                if problem.action == .fetch {
                    Button(Strings.Fetch.tryAgain) { item.fetch() }
                        .buttonStyle(.hud(.secondary))
                        .disabled(item.availability(.fetch) != .enabled)
                }
            }
        }
        if let notice = RepoPresentation.syncNotice(status) {
            if notice.isDiverged {
                // With tracked changes, merge's reason says what to do first, and Merge isn't shown.
                let merge = item.availability(.merge)
                NoticeBar(tone: .warning, text: notice.text, detail: merge.reason) {
                    OpenInTerminalButton(item: item, commands: commands)
                    if merge == .enabled {
                        // Primary only with nothing to commit (untracked files allow a merge), so
                        // the view has one primary. Never focused for the user: a stray Space
                        // would make a merge commit.
                        ActionButton(title: Strings.Menu.merge, availability: merge, isPrimary: status.changes.isEmpty)
                        {
                            item.merge()
                        }
                    }
                }
            } else {
                let pull = item.availability(.pull)
                let isPrimary = pullIsPrimary(item, status)
                NoticeBar(tone: .info, text: notice.text, detail: notice.detail) {
                    if pull != .hidden {
                        ActionButton(
                            title: Strings.Menu.pull, availability: pull, isPrimary: isPrimary,
                            key: Strings.Hints.pull.keys.first
                        ) { item.pull() }
                        .takesRequestedFocus(commands.selection, if: isPrimary)
                    }
                }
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
            ActionRow(item: item, status: status, commands: commands)
            Spacer()
            RecentCommits(item: item, selection: commands.selection)
        } else {
            ChangesList(item: item, changes: status.changes)
            // A merge in progress or a conflict hides commit, and with it the message.
            if focusTarget(item) == .message {
                MessageField(
                    item: item, wantsFocus: commands.selection.wantsFocus,
                    tookFocus: { commands.selection.wantsFocus = false }
                )
                .frame(height: HUDStyle.Message.height)
                .background(HUDStyle.Colors.raise, in: RoundedRectangle(cornerRadius: HUDStyle.Message.cornerRadius))
            }
            ActionRow(item: item, status: status, commands: commands)
            RecentCommits(item: item, selection: commands.selection)
        }
    }
}

/// Stash and Pop stash on the left, Push and Commit on the right, as `availability(_:)` says:
/// hidden, greyed out with the reason as a tooltip, or enabled. ⌘↩'s action is the primary one:
/// Commit while there are changes, else Push when ⌘↩ pushes.
private struct ActionRow: View {
    let item: RepoItem
    let status: RepoStatus
    let commands: Commands

    var body: some View {
        let push = item.availability(.push)
        let commit = item.availability(.commit)
        let stash = item.availability(.stash)
        let pop = item.availability(.pop)
        if [push, commit, stash, pop].contains(where: { $0 != .hidden }) {
            HStack(spacing: HUDStyle.CardButton.spacing) {
                if stash != .hidden {
                    ActionButton(title: Strings.Actions.stash, availability: stash, isPrimary: false) { item.stash() }
                }
                if pop != .hidden {
                    ActionButton(
                        title: RepoPresentation.popTitle(stashCount: status.stashCount), availability: pop,
                        isPrimary: false
                    ) { item.pop() }
                }
                Spacer()
                if push != .hidden {
                    // Primary only when ⌘↩ pushes: a greyed "Pull first" is not.
                    let isPrimary = item.commandReturn == .push
                    ActionButton(
                        title: RepoPresentation.pushTitle(status, push), availability: push,
                        isPrimary: isPrimary, key: isPrimary ? Strings.Hints.commandReturnKey : nil,
                        action: { item.push() }
                    )
                    .takesRequestedFocus(commands.selection, if: isPrimary)
                }
                if commit != .hidden {
                    let ticks = RepoPresentation.ticks(selected: item.selectedChanges, changes: status.changes)
                    ActionButton(
                        title: RepoPresentation.commitTitle(selected: ticks.ticked, of: ticks.of), availability: commit,
                        isPrimary: true, key: Strings.Hints.commandReturnKey, action: { commands.commit(item) })
                }
            }
        }
    }
}

/// Recent commits (§5.9), at the bottom of the view: closed, one line with the last commit; open,
/// the last 10, ↑ marking those not pushed. Open or closed is kept for the window. "No commits
/// yet" on a branch with none; nothing until the list is first read.
private struct RecentCommits: View {
    let item: RepoItem
    let selection: Selection

    var body: some View {
        if let commits = item.commits {
            // Redrawn each minute, so the ages move on by themselves.
            TimelineView(.everyMinute) { context in
                VStack(alignment: .leading, spacing: HUDStyle.Commits.gap) {
                    Button {
                        selection.showsCommits.toggle()
                    } label: {
                        HStack(spacing: HUDStyle.Commits.gap) {
                            Image(
                                systemName: selection.showsCommits ? Symbols.disclosureOpen : Symbols.disclosureClosed
                            )
                            .font(.system(size: HUDStyle.Commits.chevronSize, weight: .semibold))
                            .frame(width: HUDStyle.Commits.chevronSize)
                            Text(Strings.History.recentCommits)
                                .font(.system(size: HUDStyle.secondarySize, weight: .semibold))
                            if !selection.showsCommits {
                                if let last = commits.first {
                                    CommitRow(commit: last, now: context.date)
                                } else {
                                    Text(Strings.RepoView.noCommitsYet)
                                }
                            }
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(selection.showsCommits ? Strings.History.shown : Strings.History.hidden)
                    if selection.showsCommits {
                        if commits.isEmpty {
                            Text(Strings.RepoView.noCommitsYet)
                                .foregroundStyle(.secondary)
                                .padding(.leading, HUDStyle.Commits.indent)
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(commits, id: \.self) { commit in
                                    CommitRow(commit: commit, now: context.date)
                                        .frame(height: HUDStyle.Files.rowHeight)
                                }
                            }
                            .padding(.leading, HUDStyle.Commits.indent)
                        }
                    }
                }
            }
        }
    }
}

/// One commit: ↑ when it isn't pushed, its short hash (selectable), subject (already made
/// `Visible` by the core) and age.
private struct CommitRow: View {
    let commit: Commit
    let now: Date

    var body: some View {
        let age = RepoPresentation.age(of: commit.date, now: now)
        HStack(spacing: HUDStyle.Commits.gap) {
            Text(commit.isPushed ? "" : "↑")
                .frame(width: HUDStyle.Commits.arrowWidth)
                .foregroundStyle(.secondary)
            Text(commit.shortHash)
                .font(.system(size: HUDStyle.secondarySize, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(commit.subject)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: HUDStyle.Commits.gap)
            Text(age)
                .font(.system(size: HUDStyle.secondarySize))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [commit.shortHash, commit.subject, age, commit.isPushed ? nil : Strings.History.notPushed]
                .compactMap { $0 }.joined(separator: ", "))
    }
}

/// A card button for one of the repo's actions, greyed out with its reason as a tooltip. `key`
/// shows a keycap: ⌘↩ on the button ⌘↩ presses, ⇧⌘P on Pull.
private struct ActionButton: View {
    let title: String
    let availability: Availability
    let isPrimary: Bool
    var key: String?
    let action: @MainActor () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            HStack(spacing: HUDStyle.CardButton.gap) {
                Text(title)
                if let key { Keycap(key: key) }
            }
        }
        .buttonStyle(.hud(isPrimary ? .primary : .secondary))
        .disabled(availability != .enabled)
        .help(availability.reason ?? "")
        .accessibilityLabel(title)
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

/// The changed files, each with its tick, and Select all above them. The list scrolls on its own;
/// the message and the buttons stay put. The ticks are greyed out while commit isn't offered (a
/// merge in progress, a conflict); a conflicted file can't be ticked.
private struct ChangesList: View {
    let item: RepoItem
    let changes: [Change]

    var body: some View {
        let ticked = Set(item.selectedChanges.map(\.path))
        let ticks = RepoPresentation.ticks(selected: item.selectedChanges, changes: changes)
        let canTick = item.availability(.commit) != .hidden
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
                .disabled(!canTick)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(changes, id: \.path) { change in
                        ChangeRow(
                            change: change,
                            isTicked: Binding(
                                get: { ticked.contains(change.path) }, set: { _ in item.toggle(change.path) })
                        )
                        .disabled(!canTick || change.kind == .conflicted)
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
