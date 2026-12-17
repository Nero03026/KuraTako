import Foundation

struct SemanticVersion: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let raw: String

    init(_ raw: String) {
        self.raw = raw
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let numericToken = cleaned
            .split(whereSeparator: { !$0.isNumber && $0 != "." })
            .first
            .map(String.init) ?? cleaned
        let parts = numericToken.split(separator: ".").compactMap { Int($0) }
        self.major = parts.indices.contains(0) ? parts[0] : 0
        self.minor = parts.indices.contains(1) ? parts[1] : 0
        self.patch = parts.indices.contains(2) ? parts[2] : 0
    }

    var majorMinorString: String {
        "\(major).\(minor)"
    }

    var description: String {
        raw.isEmpty ? "\(major).\(minor).\(patch)" : raw
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}
