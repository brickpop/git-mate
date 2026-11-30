/// Text from other people (file, branch and folder names, git's output, config values) as it can
/// safely be shown (§9, S5). Every character that is invisible or moves other text is replaced
/// by a visible escape such as `\u{202E}`, so a name can't hide its real end or reorder what
/// follows it: control characters, format characters (the bidi controls, zero-width spaces, the
/// byte order mark) and the line and paragraph separators. A byte of a file name that isn't
/// UTF-8, kept by `GitPath`, shows as `\x{E9}`. A backslash becomes `\\`, so two different
/// texts never look the same.
public enum Visible {
    /// The format characters left as they are: the zero-width joiners that emoji sequences and
    /// some scripts need, and which can't reorder or hide text.
    private static let joiners: Set<UInt32> = [0x200C, 0x200D]

    /// `text` with what is invisible made visible. With `keepingLineBreaks`, line breaks and tabs
    /// stay as they are (git's whole output, in Show Details).
    public static func text(_ text: String, keepingLineBreaks: Bool = false) -> String {
        var result = ""
        result.unicodeScalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if keepingLineBreaks && (scalar == "\n" || scalar == "\t") {
                result.unicodeScalars.append(scalar)
            } else if scalar == "\\" {
                result += "\\\\"
            } else if isHidden(scalar) {
                result += escape(scalar)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        if GitPath.keptByte(scalar) != nil { return true }
        return switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        case .format: !joiners.contains(scalar.value)
        default: false
        }
    }

    private static func escape(_ scalar: Unicode.Scalar) -> String {
        if let byte = GitPath.keptByte(scalar) { return "\\x{" + String(byte, radix: 16, uppercase: true) + "}" }
        return switch scalar {
        case "\n": "\\n"
        case "\t": "\\t"
        case "\r": "\\r"
        default: "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
        }
    }
}
