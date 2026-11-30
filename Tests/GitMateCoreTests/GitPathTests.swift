import Foundation
import Testing

@testable import GitMateCore

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// File names that aren't UTF-8 are listed readably and go back to git byte for byte.
@Suite struct GitPathTests {
    private func bytes(_ values: [UInt8]) -> Data { Data(values) }

    @Test func utf8NamesAreDecodedAsTheyAre() {
        for name in ["README.md", "ünïcødé 🎉/café.txt", "👩\u{200D}💻", "a b\\c", ""] {
            #expect(GitPath.string(Data(name.utf8)) == name)
            #expect(GitPath.bytes(name) == Data(name.utf8))
        }
    }

    @Test func otherBytesAreKeptOneByOne() {
        let latin1 = bytes([0x63, 0x61, 0x66, 0xE9, 0x2E, 0x74, 0x78, 0x74])  // "café.txt" in Latin-1
        let path = GitPath.string(latin1)
        #expect(GitPath.bytes(path) == latin1)
        #expect(path != "café.txt")  // not the UTF-8 name, which may sit beside it
        #expect(Visible.text(path) == "caf\\x{E9}.txt")
        // Two Latin-1 names stay two paths.
        let other = GitPath.string(bytes([0x63, 0x61, 0x66, 0xE8, 0x2E, 0x74, 0x78, 0x74]))
        #expect(path != other)
    }

    @Test func invalidSequencesAreKept() {
        for raw: [UInt8] in [
            [0xC0, 0xAF],  // an overlong "/"
            [0xED, 0xA0, 0x80],  // a UTF-16 surrogate
            [0xF4, 0x90, 0x80, 0x80],  // past U+10FFFF
            [0xE2, 0x82],  // cut short
            [0x80, 0x41, 0xFF],
        ] {
            let path = GitPath.string(bytes(raw))
            #expect(GitPath.bytes(path) == bytes(raw), "\(raw)")
            #expect(!Visible.text(path).unicodeScalars.contains { $0.value >= 0x10FF00 })
        }
    }

    @Test func aRealCharacterOfTheKeptByteBlockStillRoundTrips() {
        let name = "x\u{10FF41}y"  // the character that also stands for the kept byte 0x41
        let raw = Data(name.utf8)
        let path = GitPath.string(raw)
        #expect(GitPath.bytes(path) == raw)
        #expect(path != "xAy" && GitPath.string(Data("xAy".utf8)) == "xAy")
    }

    @Test func anyBytesRoundTrip() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let length = Int.random(in: 0..<24, using: &generator)
            let raw = Data((0..<length).map { _ in UInt8.random(in: 1...255, using: &generator) })
            #expect(GitPath.bytes(GitPath.string(raw)) == raw)
        }
    }

    @MainActor @Test func aRealFileNamedInLatin1IsListedAndCommitted() async throws {
        let box = GitSandbox()
        let repo = box.repo("share")
        let raw: [UInt8] = Array("share/r".utf8) + [0xE9, 0x73, 0x75, 0x6D, 0xE9] + Array(".txt".utf8)  // "résumé.txt"
        let fd = (box.temp.path + "/").withCString { prefix in
            (Array(UnsafeBufferPointer(start: prefix, count: strlen(prefix))).map { UInt8(bitPattern: $0) } + raw + [0])
                .withUnsafeBufferPointer { buffer in
                    buffer.withMemoryRebound(to: CChar.self) { open($0.baseAddress!, O_CREAT | O_WRONLY, 0o644) }
                }
        }
        // APFS refuses names that aren't UTF-8 (EILSEQ): only a volume that allows them can show this.
        guard fd >= 0 else {
            #expect(errno == EILSEQ)
            return
        }
        close(fd)

        let model = AppModel(ports: box.ports())
        model.start()
        _ = await model.add([URL(fileURLWithPath: repo)])
        let item = try #require(model.repos.first)
        item.select()
        await model.idle()
        guard case .ready(let status) = item.state, let change = status.changes.first else {
            Issue.record("no change listed: \(item.state)")
            return
        }
        #expect(change.kind == .untracked)
        #expect(RepoPresentation.pathParts(change.path) == ("", "r\\x{E9}sum\\x{E9}.txt"))

        // Committed through GitMate, by the file's exact bytes.
        item.editMessage("Add the résumé")
        #expect(await item.commit())
        await model.idle()
        // GitMate's own runner, so the output stays bytes.
        let show = await POSIXProcessRunner().run(
            GitRequest(
                executable: "/usr/bin/git", arguments: ["show", "--name-only", "-z", "--format=", "HEAD"],
                directory: repo, environment: TestGit.environment(home: box.home), timeout: .seconds(15),
                background: false))
        #expect(show.stdout == Data(raw.dropFirst("share/".count)) + Data([0]))
    }
}
