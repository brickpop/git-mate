import Dispatch
import GitMateCore
import Network

/// Tells the model when the network comes and goes (§5.2), so it stops automatic fetches while
/// offline and shows the Offline pill. It runs as long as the app does, with the window closed too.
@MainActor
final class NetworkMonitor {
    private let monitor = NWPathMonitor()

    init(model: AppModel) {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in model.networkChanged(online: online) }
        }
        // The main queue: the handler, made in this main-actor init, then runs where Swift 6
        // expects it to, whatever the SDK says about its isolation.
        monitor.start(queue: .main)
    }
}
