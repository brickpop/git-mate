import GitMateCore
import SwiftUI

/// The window's content. A whole-window message while git is missing, the list can't be read or
/// there are no repos; otherwise the sidebar and the selected repo's view, with the hint bar.
struct MainView: View {
    let commands: Commands

    var body: some View {
        let model = commands.model
        VStack(spacing: 0) {
            if let gitProblem = model.gitProblem {
                WindowMessage(symbol: Symbols.tools, title: gitProblem.message) {
                    if gitProblem.offersInstall {
                        Button(Strings.GitProblem.install, action: model.installCommandLineTools)
                            .buttonStyle(.hud(.primary))
                    }
                }
            } else if let loadError = model.loadError {
                WindowMessage(
                    symbol: Symbols.listProblem, title: Strings.ReposFile.title,
                    text: Strings.ReposFile.text(loadError)
                ) {
                    Button(Strings.ReposFile.tryAgain, action: model.reload)
                        .buttonStyle(.hud(.primary))
                }
            } else if model.repos.isEmpty {
                WelcomeView(commands: commands)
            } else {
                RepoSplitView(commands: commands)
            }
        }
        .frame(minWidth: HUDStyle.Window.minWidth, minHeight: HUDStyle.Window.minHeight)
        .font(.system(size: HUDStyle.bodySize))
    }
}

/// The sidebar and the selected repo, with the hint bar under the repo.
private struct RepoSplitView: View {
    let commands: Commands

    var body: some View {
        let model = commands.model
        let selected = commands.selected
        NavigationSplitView {
            Sidebar(commands: commands)
                .navigationSplitViewColumnWidth(
                    min: HUDStyle.Sidebar.minWidth, ideal: HUDStyle.Sidebar.idealWidth, max: HUDStyle.Sidebar.maxWidth)
        } detail: {
            VStack(spacing: 0) {
                if let selected {
                    RepoView(item: selected, commands: commands)
                        .id(selected.id)
                } else {
                    Spacer()
                }
                HintBar(
                    hints: selected.map { item in
                        RepoPresentation.hints(
                            focus: commands.selection.hintFocus, availability: { item.availability($0) },
                            commandReturn: item.commandReturn)
                    } ?? Strings.Hints.repo,
                    notice: model.notice, reason: commands.selection.reason, model: model)
            }
        }
        .navigationTitle(selected?.name ?? Strings.appName)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.fetchAll()
                } label: {
                    Label(Strings.Menu.fetchAll, systemImage: Symbols.fetch)
                }
                .help(Strings.Menu.fetchAll)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: commands.addWithPicker) {
                    Label(Strings.Actions.addRepo, systemImage: Symbols.add)
                }
                .help(Strings.Actions.addRepo)
            }
        }
        .onAppear(perform: commands.keepSelection)
        .onChange(of: model.repos.map(\.id)) { commands.keepSelection() }
    }
}

/// No repos yet (HeadsUp's Welcome style): the whole window takes dropped folders.
private struct WelcomeView: View {
    let commands: Commands

    private let isTargeted = State(initialValue: false)

    var body: some View {
        VStack(spacing: 0) {
            WindowMessage(symbol: Symbols.repo, title: Strings.Window.welcomeTitle, text: Strings.Window.welcomeText) {
                Button(action: commands.addWithPicker) {
                    Label(Strings.Actions.addRepo, systemImage: Symbols.add)
                }
                .buttonStyle(.hud(.primary))
            }
            .overlay {
                if isTargeted.wrappedValue {
                    RoundedRectangle(cornerRadius: HUDStyle.Sidebar.dropRingRadius)
                        .strokeBorder(Color.accentColor, lineWidth: HUDStyle.Sidebar.dropRing)
                        .padding(HUDStyle.Sidebar.dropRing)
                }
            }
            .onDrop(of: DroppedFolders.types, isTargeted: isTargeted.projectedValue) { providers in
                commands.add(providers)
                return true
            }
            HintBar(hints: Strings.Hints.welcome, notice: commands.model.notice, model: commands.model)
        }
    }
}

/// A message that fills the window: an icon, a title, a line of text and one button.
struct WindowMessage<Action: View>: View {
    let symbol: String
    let title: String
    var text: String?
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: HUDStyle.Welcome.spacing) {
            Image(systemName: symbol)
                .font(.system(size: HUDStyle.Welcome.iconSize, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: HUDStyle.Welcome.titleSize, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let text {
                    Text(text)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: HUDStyle.Welcome.textMaxWidth)
            action
        }
        .padding(HUDStyle.Welcome.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
