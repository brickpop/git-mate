import Foundation
import Testing

@testable import GitMateCore

/// Text from other people is shown with its control and bidi characters visible (§9, S5).
@Suite struct VisibleTests {
    @Test func controlAndBidiCharactersBecomeEscapes() {
        #expect(Visible.text("invoice\u{202E}fdp.exe") == "invoice\\u{202E}fdp.exe")
        #expect(Visible.text("a\u{2066}b\u{2069}c\u{200F}") == "a\\u{2066}b\\u{2069}c\\u{200F}")
        #expect(
            Visible.text("bell\u{07}esc\u{1B}[31mdel\u{7F}c1\u{85}") == "bell\\u{7}esc\\u{1B}[31mdel\\u{7F}c1\\u{85}")
        #expect(Visible.text("two\nlines\tand\rreturn") == "two\\nlines\\tand\\rreturn")
        #expect(Visible.text("line\u{2028}separator") == "line\\u{2028}separator")
    }

    @Test func ordinaryTextIsUnchanged() {
        // The joiners in emoji and some scripts stay.
        for text in ["README.md", "ünïcødé 🎉 file.txt", "עברית.txt", "café", "👩\u{200D}💻", "می\u{200C}خواهم", ""] {
            #expect(Visible.text(text) == text)
        }
    }

    @Test func invisibleFormatCharactersAndBackslashesAreShown() {
        #expect(
            Visible.text("zero\u{200B}width\u{2060}joiner\u{FEFF}bom\u{AD}")
                == "zero\\u{200B}width\\u{2060}joiner\\u{FEFF}bom\\u{AD}")
        // A backslash is doubled, so a real newline and a backslash then "n" never look the same.
        #expect(Visible.text("a\\nb") == "a\\\\nb")
        #expect(Visible.text("a\nb") == "a\\nb")
        #expect(Visible.text("C:\\Users") == "C:\\\\Users")
    }

    @Test func gitsWholeOutputKeepsItsLines() {
        #expect(Visible.text("one\n\ttwo\u{202E}\r", keepingLineBreaks: true) == "one\n\ttwo\\u{202E}\\r")
    }

    @Test func problemsShowGitsWordsRedactedAndVisible() {
        let result = GitResult(
            exit: .code(1),
            stderr: Data("fatal: 'https://me:s3cret@host/x\u{202E}.git' \u{1B}[31mdenied\nhint: second\n".utf8))
        let problem = Problem(action: .fetch, result: result)
        #expect(problem.summary == "fatal: 'https://***@host/x\\u{202E}.git' \\u{1B}[31mdenied")
        #expect(problem.details == "fatal: 'https://***@host/x\\u{202E}.git' \\u{1B}[31mdenied\nhint: second")
        // A git that says nothing at all still gets a line.
        let silent = Problem(action: .fetch, result: GitResult(exit: .signal(9)))
        #expect(silent.summary == "Git stopped without saying why." && silent.details == "")
        // A failed push: the remote's line is skipped in the summary, kept in the details.
        let push = Problem(
            action: .push,
            result: GitResult(
                exit: .code(1),
                stderr: Data(
                    "To https://t0ken@host/x.git\n ! [rejected] main -> main (fetch first)\nerror: failed\n".utf8)))
        #expect(push.summary == "! [rejected] main -> main (fetch first)")
        #expect(push.details.hasPrefix("To https://***@host/x.git\n"))
        #expect(Problem.summaryLine(of: "To https://host/x.git") == "To https://host/x.git")  // nothing else to show
        #expect(Problem.summaryLine(of: "To be or not to be: a hook said so") == "To be or not to be: a hook said so")
        #expect(Problem.summaryLine(of: "\n  \n") == nil)
        // stdout stands in when git wrote nothing to stderr.
        #expect(Problem(action: nil, result: GitResult(exit: .code(1), stdout: Data("why\n".utf8))).summary == "why")
    }

    @Test func presentationNamesAreVisible() {
        #expect(RepoPresentation.branchName(.branch("fix\u{202E}txt")) == "fix\\u{202E}txt")
        #expect(RepoPresentation.pathParts("dir\u{202E}/fi\nle.txt") == ("dir\\u{202E}/", "fi\\nle.txt"))
        #expect(RepoPresentation.pathParts("top.txt") == ("", "top.txt"))
        #expect(RepoPresentation.folderPath("/Users/ana/code/x\u{202E}", home: "/Users/ana") == "~/code/x\\u{202E}")
        #expect(RepoPresentation.folderPath("/Users/anna/code", home: "/Users/ana") == "/Users/anna/code")
        #expect(RepoPresentation.folderPath("/Users/ana", home: "/Users/ana") == "~")
        let gone = RepoStatus(
            head: .branch("main"), upstream: Upstream(name: "origin/\u{202E}x", ahead: 0, behind: 0, gone: true),
            changes: [], stashCount: 0, operation: nil)
        #expect(RepoRules.warning(state: .ready(gone)) == "origin/\\u{202E}x was deleted on the remote.")
        let behind = RepoStatus(
            head: .branch("ma\u{202E}in"),
            upstream: Upstream(name: "origin/\u{202E}x", ahead: 0, behind: 1, gone: false),
            changes: [], stashCount: 0, operation: nil)
        let body = RepoPresentation.body(
            state: .ready(behind), problem: nil, fetchedByUser: true,
            availability: {
                RepoRules.availability($0, state: .ready(behind), activity: nil, selected: [], message: "")
            })
        guard case .simple(let block) = body else {
            Issue.record("expected a simple block")
            return
        }
        #expect(block.description.contains("origin/\\u{202E}x") && !block.description.contains("\u{202E}"))
    }
}
