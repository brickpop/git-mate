import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// Why `repos.json` can't be used. GitMate then never writes it, so the user's file is kept.
public enum ListFileProblem: Error, Equatable, Sendable {
    /// It couldn't be read or decoded. The reason is short and plain, or nil when there is
    /// nothing useful to say.
    case unreadable(reason: String?)
    /// A newer GitMate wrote it.
    case newerVersion
}

/// One repo in `repos.json`.
struct RepoEntry: Codable, Equatable, Sendable {
    var path: String
    /// The extra config lines the user allowed (§4.4), sorted. Left out when there are none.
    var allowedConfig: [String]?
    /// The user fetched, pulled or pushed it once: automatic fetches may contact its remote
    /// (§5.2). Left out until then; missing means false.
    var fetchedByUser: Bool?
}

/// `repos.json`: `{ "version": 1, "repos": [...] }`, in the sidebar's order (§7), read and written
/// through SecureFile (folder 0700, file 0600, atomic).
///
/// A missing file is an empty list, and nothing is created until the first write.
struct ReposFile: Sendable {
    static let currentVersion = 1
    static let fileName = "repos.json"

    /// The file, or nil for a list kept in memory only (previews).
    let url: URL?

    init(folder: URL?) {
        url = folder?.appendingPathComponent(Self.fileName)
    }

    private struct Contents: Codable {
        var version: Int
        var repos: [RepoEntry]
    }

    func load() -> Result<[RepoEntry], ListFileProblem> {
        guard let url else { return .success([]) }
        do throws(SecureFile.FileError) {
            try SecureFile.checkFolder(url.deletingLastPathComponent())
            guard let data = try SecureFile.read(url) else { return .success([]) }
            guard let contents = try? JSONDecoder().decode(Contents.self, from: data) else {
                let isJSON = (try? JSONSerialization.jsonObject(with: data)) != nil
                return .failure(.unreadable(reason: isJSON ? nil : Strings.ReposFile.notJSON))
            }
            guard contents.version <= Self.currentVersion else { return .failure(.newerVersion) }
            return .success(contents.repos)
        } catch {
            let notAllowed = error.code == EACCES || error.code == EPERM
            return .failure(.unreadable(reason: notAllowed ? Strings.ReposFile.notAllowedToRead : nil))
        }
    }

    /// Writes `repos`. Returns why it couldn't, in words for the notice, or nil.
    func write(_ repos: [RepoEntry]) -> String? {
        guard let url else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do throws(SecureFile.FileError) {
            guard let data = try? encoder.encode(Contents(version: Self.currentVersion, repos: repos)) else {
                return Strings.ReposFile.saveFailed(Strings.Files.plainWords(errno: EINVAL))
            }
            try SecureFile.write(data, to: url)
            return nil
        } catch {
            return Strings.ReposFile.saveFailed(error.plainWords)
        }
    }
}
