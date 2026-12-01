import AppKit
import GitMateCore
import SwiftUI

/// Recent commits (repo view v2), a bordered box under the info bar. Closed, it is one line: the
/// last commit, and ↑N when commits aren't pushed; the whole box takes the raise fill under the
/// pointer, and a click opens it. Open, it covers the body down to the hint bar: two-line rows,
/// a divider where the upstream is, ↑↓ to choose, ⌘C and right-click to copy. A click on its
/// header, Esc, ⌘Y or ⌘↩ closes it; so does selecting another repo.
struct CommitsPanel: View {
    let item: RepoItem
    let commands: Commands

    private let isHovered = State(initialValue: false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let isOpen = commands.selection.showsCommits
        let commits = item.commits
        // The upstream's count is exact; the loaded list holds only the last 10.
        let unpushed = aheadOfUpstream ?? commits?.filter { !$0.isPushed }.count ?? 0
        let shape = RoundedRectangle(cornerRadius: HUDStyle.Panel.cornerRadius)
        // Redrawn each minute, so the ages move on by themselves.
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    commands.toggleCommits()
                } label: {
                    Header(isOpen: isOpen, last: commits?.first, unpushed: unpushed, now: context.date)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(commits == nil)
                .accessibilityLabel(Strings.History.recentCommits)
                .accessibilityValue(
                    ([isOpen ? Strings.History.expanded : Strings.History.collapsed]
                        + (unpushed > 0 ? [Strings.History.notPushedCount(unpushed)] : []))
                        .joined(separator: ", "))
                if isOpen, let commits {
                    Hairline()
                    CommitList(commits: commits, upstream: upstreamName, now: context.date)
                }
            }
        }
        .frame(maxHeight: isOpen ? .infinity : nil, alignment: .top)
        .background(isHovered.wrappedValue && !isOpen ? HUDStyle.Colors.raise : .clear, in: shape)
        .overlay(
            shape.strokeBorder(
                HUDStyle.Colors.line, lineWidth: HUDStyle.lineWidth(contrast: contrast, displayScale: displayScale))
        )
        .clipShape(shape)
        .onHover { isHovered.wrappedValue = $0 }
        .animation(reduceMotion ? nil : HUDStyle.Motion.standard, value: isHovered.wrappedValue)
    }

    /// The commits not on the upstream yet; nil with no upstream or a gone one.
    private var aheadOfUpstream: Int? {
        guard case .ready(let status) = item.state, let upstream = status.upstream, !upstream.gone else { return nil }
        return upstream.ahead
    }

    /// The upstream's name, for the divider; nil with no upstream or a gone one.
    private var upstreamName: String? {
        guard case .ready(let status) = item.state, let upstream = status.upstream, !upstream.gone else { return nil }
        return Visible.text(upstream.name)
    }
}

/// The box's header row, 36 pt. Closed: ›, "Recent commits", the last commit and ↑N. Open: ⌄,
/// "Recent commits", "N not pushed" and an esc keycap, so the way back is visible.
private struct Header: View {
    let isOpen: Bool
    let last: Commit?
    let unpushed: Int
    let now: Date

    var body: some View {
        HStack(spacing: HUDStyle.Panel.gap) {
            Image(systemName: isOpen ? Symbols.disclosureOpen : Symbols.disclosureClosed)
                .font(.system(size: HUDStyle.Panel.chevronSize, weight: .semibold))
                .frame(width: HUDStyle.Panel.chevronSize)
                .foregroundStyle(.secondary)
            Text(Strings.History.recentCommits)
                .font(.system(size: HUDStyle.secondarySize, weight: .semibold))
                .foregroundStyle(.secondary)
            if isOpen {
                Spacer(minLength: HUDStyle.Panel.gap)
                if unpushed > 0 {
                    Text(Strings.History.notPushedCount(unpushed)).foregroundStyle(.secondary)
                }
                Keycap(key: Strings.Keys.escape)
            } else {
                if let last {
                    Text(last.shortHash)
                        .font(.system(size: HUDStyle.secondarySize, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(last.subject).lineLimit(1)
                    Text(RepoPresentation.age(of: last.date, now: now)).foregroundStyle(.secondary)
                }
                Spacer(minLength: HUDStyle.Panel.gap)
                if unpushed > 0 {
                    Text("↑\(unpushed)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: HUDStyle.secondarySize))
        .padding(.horizontal, HUDStyle.Panel.padding)
        .frame(height: HUDStyle.Panel.height)
    }
}

/// The open list: the last commits, newest first, the divider above the first one the upstream
/// has when unpushed ones come before it. It takes focus when it opens, on its first row.
private struct CommitList: View {
    let commits: [Commit]
    let upstream: String?
    let now: Date

    private let selected = State<String?>(initialValue: nil)
    @FocusState private var isFocused: Bool

    var body: some View {
        if commits.isEmpty {
            Text(Strings.RepoView.noCommitsYet)
                .foregroundStyle(.secondary)
                .padding(HUDStyle.Panel.padding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            let divider = upstream == nil ? nil : commits.firstIndex(where: \.isPushed)
            List(selection: selected.projectedValue) {
                ForEach(Array(commits.enumerated()), id: \.element.hash) { index, commit in
                    // Only under unpushed commits: never the first row.
                    if index > 0, index == divider, let upstream {
                        UpstreamDivider(name: upstream)
                            .selectionDisabled()
                    }
                    CommitRow(commit: commit, now: now)
                        .tag(commit.hash)
                        .contextMenu {
                            Button(Strings.History.copyHash) { copy(commit.hash) }
                            Button(Strings.History.copyMessage) { copy(commit.subject) }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .focused($isFocused)
            .onCopyCommand {
                guard let hash = selected.wrappedValue else { return [] }
                return [NSItemProvider(object: hash as NSString)]
            }
            .onAppear {
                selected.wrappedValue = commits.first?.hash
                isFocused = true
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// One commit, on two lines: ↑ when it isn't pushed, the subject and its age; below, the author
/// and the short hash (mono, selectable). Subject and author are already made `Visible` by the
/// core.
private struct CommitRow: View {
    let commit: Commit
    let now: Date

    var body: some View {
        let age = RepoPresentation.age(of: commit.date, now: now)
        HStack(alignment: .firstTextBaseline, spacing: HUDStyle.Panel.gap) {
            Text(commit.isPushed ? "" : "↑")
                .frame(width: HUDStyle.Panel.arrowWidth)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: HUDStyle.Panel.rowLineGap) {
                HStack(alignment: .firstTextBaseline) {
                    Text(commit.subject).lineLimit(1)
                    Spacer(minLength: HUDStyle.Panel.gap)
                    Text(age)
                        .font(.system(size: HUDStyle.secondarySize))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: HUDStyle.Info.dotGap) {
                    Text(commit.author)
                    Text("·")
                    Text(commit.shortHash)
                        .font(.system(size: HUDStyle.secondarySize, design: .monospaced))
                        .textSelection(.enabled)
                }
                .font(.system(size: HUDStyle.secondarySize))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, HUDStyle.Panel.rowPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [commit.subject, commit.author, age, commit.isPushed ? nil : Strings.History.notPushed]
                .compactMap { $0 }.joined(separator: ", "))
    }
}

/// "──── origin/main ────": where the upstream is in the list.
private struct UpstreamDivider: View {
    let name: String

    var body: some View {
        HStack(spacing: HUDStyle.Panel.gap) {
            Hairline()
            Text(name)
                .font(.system(size: HUDStyle.secondarySize))
                .foregroundStyle(.secondary)
                .layoutPriority(1)
            Hairline()
        }
        .accessibilityElement(children: .combine)
    }
}
