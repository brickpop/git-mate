import Foundation

/// File paths as git gives them: bytes, which are UTF-8 almost always, but not on every volume
/// (an SMB share or an exFAT drive can hold Latin-1 names). A path is kept as a `String` that
/// holds every byte, so it can go back to git exactly as it was (step 2's pathspecs), and two
/// different names never become the same path.
///
/// Valid UTF-8 is decoded as it is. Each byte that isn't is kept as one character of its own,
/// U+10FF00 plus the byte, from the last private use block. A name that really holds a
/// character of that block has its bytes kept the same way, so `bytes(_:)` always gives the
/// original back. `Visible` shows such a byte as `\x{E9}`.
public enum GitPath {
    /// Where the kept bytes go: U+10FF00 … U+10FFFF.
    static let byteBase: UInt32 = 0x10FF00

    /// The path for `bytes`, keeping every byte.
    public static func string(_ bytes: some Collection<UInt8>) -> String {
        let bytes = Array(bytes)
        var result = String.UnicodeScalarView()
        var index = 0
        while index < bytes.count {
            if let (scalar, length) = decodeScalar(bytes, at: index), scalar.value < byteBase {
                result.append(scalar)
                index += length
            } else {
                // Not UTF-8, or a character of the kept-byte block itself: one byte, kept.
                let length = decodeScalar(bytes, at: index)?.length ?? 1
                for byte in bytes[index..<index + length] { result.append(keptByte(byte)) }
                index += length
            }
        }
        return String(result)
    }

    /// The bytes `path` came from: what git must be given back.
    public static func bytes(_ path: String) -> Data {
        var data = Data()
        for scalar in path.unicodeScalars {
            if let byte = keptByte(scalar) {
                data.append(byte)
            } else {
                data.append(contentsOf: Array(String(scalar).utf8))
            }
        }
        return data
    }

    /// The byte a kept-byte character stands for, or nil for any other character.
    public static func keptByte(_ scalar: Unicode.Scalar) -> UInt8? {
        scalar.value >= byteBase ? UInt8(scalar.value - byteBase) : nil
    }

    private static func keptByte(_ byte: UInt8) -> Unicode.Scalar {
        Unicode.Scalar(byteBase + UInt32(byte))!
    }

    /// The UTF-8 character at `index` and its length in bytes, or nil if the bytes there aren't
    /// valid UTF-8 (overlong forms, surrogates and values past U+10FFFF included).
    private static func decodeScalar(_ bytes: [UInt8], at index: Int) -> (Unicode.Scalar, length: Int)? {
        var iterator = bytes[index...].makeIterator()
        var decoder = UTF8()
        guard case .scalarValue(let scalar) = decoder.decode(&iterator) else { return nil }
        return (scalar, String(scalar).utf8.count)
    }
}
