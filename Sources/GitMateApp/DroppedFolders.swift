import AppKit
import UniformTypeIdentifiers

/// Reads the file URLs out of items dropped on the window. Which of them are Git repos is the
/// core's call (`AppModel.add`).
@MainActor
enum DroppedFolders {
    /// The types a drop on the window accepts.
    static let types: [UTType] = [.fileURL]

    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            if let url = await url(from: provider) { urls.append(url) }
        }
        return urls
    }

    private static func url(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            // @Sendable: the provider calls back on its own queue, never on the main actor.
            _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in
                continuation.resume(returning: url)
            }
        }
    }
}
