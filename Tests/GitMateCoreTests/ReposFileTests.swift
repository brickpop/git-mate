import Foundation
import Testing

@testable import GitMateCore

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// `repos.json` (§7).
@Suite struct ReposFileTests {
    private let temp = TempFolder()
    private var folder: URL { URL(fileURLWithPath: temp.at("GitMate")) }
    private var file: ReposFile { ReposFile(folder: folder) }

    @Test func aMissingFileIsAnEmptyListAndNothingIsCreated() throws {
        #expect(try file.load().get() == [])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aWriteRoundTripsInOrderAndIsPrivate() throws {
        let entries = [
            RepoEntry(path: "/b/second", allowedConfig: nil),
            RepoEntry(
                path: "/a/first", allowedConfig: ["core.sshcommand=ssh -i ~/.ssh/work"], fetchedByUser: true),
        ]
        #expect(file.write(entries) == nil)
        #expect(try file.load().get() == entries)
        var info = stat()
        #expect(stat(folder.path, &info) == 0 && info.st_mode & 0o777 == 0o700)
        #expect(stat(folder.path + "/repos.json", &info) == 0 && info.st_mode & 0o777 == 0o600)
        let text = try String(contentsOfFile: folder.path + "/repos.json", encoding: .utf8)
        #expect(text.contains("\"version\" : 1") && !text.contains("\\/"))
        // allowedConfig and fetchedByUser are left out when there is none, or it is false.
        #expect(text.components(separatedBy: "allowedConfig").count == 2)
        #expect(text.components(separatedBy: "fetchedByUser").count == 2)
    }

    @Test func aFileWrittenBeforeFetchedByUserStillLoads() throws {
        try FileManager.default.createDirectory(atPath: folder.path, withIntermediateDirectories: true)
        chmod(folder.path, 0o700)
        let old =
            #"{ "version": 1, "repos": [ { "path": "/a", "allowedConfig": ["user.name=Me"] }, { "path": "/b" } ] }"#
        try Data(old.utf8).write(to: folder.appendingPathComponent("repos.json"))
        chmod(folder.path + "/repos.json", 0o600)
        #expect(
            try file.load().get() == [
                RepoEntry(path: "/a", allowedConfig: ["user.name=Me"]), RepoEntry(path: "/b"),
            ])
    }

    @Test func aBrokenFileIsAProblemAndIsLeftAsItIs() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("repos.json")
        try Data("{ not json".utf8).write(to: url)
        #expect(file.load() == .failure(.unreadable(reason: "it isn't valid JSON")))
        try Data(#"{ "version": 1, "repos": [ { "nopath": 1 } ] }"#.utf8).write(to: url)
        #expect(file.load() == .failure(.unreadable(reason: nil)))
        try Data(#"{ "version": 2, "repos": [] }"#.utf8).write(to: url)
        #expect(file.load() == .failure(.newerVersion))
    }

    @Test func aLinkInsteadOfTheFileIsRefused() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temp.write("elsewhere.json", #"{ "version": 1, "repos": [] }"#)
        try FileManager.default.createSymbolicLink(
            atPath: folder.path + "/repos.json", withDestinationPath: temp.at("elsewhere.json"))
        guard case .failure(.unreadable) = file.load() else {
            Issue.record("a link was followed")
            return
        }
    }

    @Test func aWriteThatFailsSaysWhyAndLeavesTheOldFile() throws {
        #expect(file.write([RepoEntry(path: "/a", allowedConfig: nil)]) == nil)
        chmod(folder.path, 0o500)
        defer { chmod(folder.path, 0o700) }
        guard getuid() != 0 else { return }  // root writes anyway
        let failure = file.write([RepoEntry(path: "/b", allowedConfig: nil)])
        #expect(failure?.hasPrefix("Couldn't save your repo list: ") == true)
        chmod(folder.path, 0o700)
        #expect(try file.load().get() == [RepoEntry(path: "/a", allowedConfig: nil)])
    }

    @Test func inMemoryNeverTouchesTheDisk() throws {
        let memory = ReposFile(folder: nil)
        #expect(memory.write([RepoEntry(path: "/a", allowedConfig: nil)]) == nil)
        #expect(try memory.load().get() == [])
    }
}
