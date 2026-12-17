import SwiftUI

enum DevRuntimeType: String, Codable, CaseIterable, Identifiable, Sendable {
    case php
    case node

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .php: "PHP"
        case .node: "Node.js"
        }
    }

    var category: String {
        switch self {
        case .php: "後端直譯環境"
        case .node: "JavaScript 執行環境"
        }
    }

    var sfSymbol: String {
        switch self {
        case .php: "chevron.left.forwardslash.chevron.right"
        case .node: "shippingbox.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .php: .indigo
        case .node: .green
        }
    }

    var executableName: String {
        switch self {
        case .php: "php"
        case .node: "node"
        }
    }

    var homebrewFormulaPrefix: String {
        switch self {
        case .php: "php"
        case .node: "node"
        }
    }
}

struct InstalledRuntime: Identifiable, Hashable, Sendable {
    let id: String
    let runtime: DevRuntimeType
    let version: String
    let formulaName: String
    let rootDirectory: String
    let binaryPath: String
    let isDefault: Bool

    var semanticVersion: SemanticVersion {
        SemanticVersion(version)
    }
}

struct RuntimeFormulaSpec: Identifiable, Hashable, Sendable {
    let runtime: DevRuntimeType
    let formula: String
    let tap: String?
    let displayVersion: String
    let subtitle: String
    let lts: Bool

    var id: String { formula }

    var shortFormulaName: String {
        formula.split(separator: "/").last.map(String.init) ?? formula
    }
}

enum RuntimeFormulaCatalog {
    static let all: [RuntimeFormulaSpec] = [
        // PHP
        RuntimeFormulaSpec(
            runtime: .php,
            formula: "php",
            tap: nil,
            displayVersion: "最新穩定版",
            subtitle: "Homebrew 官方最新穩定版本",
            lts: true
        ),
        RuntimeFormulaSpec(
            runtime: .php,
            formula: "php@8.4",
            tap: nil,
            displayVersion: "8.4",
            subtitle: "PHP 8.4 穩定版本（推薦）",
            lts: true
        ),
        RuntimeFormulaSpec(
            runtime: .php,
            formula: "php@8.3",
            tap: nil,
            displayVersion: "8.3",
            subtitle: "PHP 8.3 廣泛相容穩定版本",
            lts: true
        ),
        RuntimeFormulaSpec(
            runtime: .php,
            formula: "php@8.2",
            tap: nil,
            displayVersion: "8.2",
            subtitle: "PHP 8.2 系列",
            lts: false
        ),
        RuntimeFormulaSpec(
            runtime: .php,
            formula: "shivammathur/php/php@8.1",
            tap: "shivammathur/php",
            displayVersion: "8.1",
            subtitle: "透過 shivammathur/php 安裝 8.1 維護版本",
            lts: false
        ),
        RuntimeFormulaSpec(
            runtime: .php,
            formula: "shivammathur/php/php@7.4",
            tap: "shivammathur/php",
            displayVersion: "7.4",
            subtitle: "透過 shivammathur/php 安裝經典 7.4 版本",
            lts: false
        ),

        // Node.js
        RuntimeFormulaSpec(
            runtime: .node,
            formula: "node",
            tap: nil,
            displayVersion: "最新版本 (Current)",
            subtitle: "Homebrew 官方最新功能版本",
            lts: false
        ),
        RuntimeFormulaSpec(
            runtime: .node,
            formula: "node@24",
            tap: nil,
            displayVersion: "24 LTS",
            subtitle: "Node.js 24 長期支援版本（推薦）",
            lts: true
        ),
        RuntimeFormulaSpec(
            runtime: .node,
            formula: "node@22",
            tap: nil,
            displayVersion: "22 LTS",
            subtitle: "Node.js 22 長期支援版本",
            lts: true
        ),
        RuntimeFormulaSpec(
            runtime: .node,
            formula: "node@20",
            tap: nil,
            displayVersion: "20 LTS",
            subtitle: "Node.js 20 維護中長期支援版本",
            lts: true
        )
    ]

    static func specs(for runtime: DevRuntimeType) -> [RuntimeFormulaSpec] {
        all.filter { $0.runtime == runtime }
    }
}
