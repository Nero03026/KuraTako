import SwiftUI

enum DatabaseEngineType: String, Codable, CaseIterable, Identifiable, Sendable {
    case mysql
    case mariadb
    case postgresql
    case redis
    case valkey
    case mongodb
    case memcached

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mysql: "MySQL"
        case .mariadb: "MariaDB"
        case .postgresql: "PostgreSQL"
        case .redis: "Redis"
        case .valkey: "Valkey"
        case .mongodb: "MongoDB"
        case .memcached: "Memcached"
        }
    }

    var defaultPort: Int {
        switch self {
        case .mysql, .mariadb: 3306
        case .postgresql: 5432
        case .redis, .valkey: 6379
        case .mongodb: 27017
        case .memcached: 11211
        }
    }

    var defaultUsername: String? {
        switch self {
        case .mysql, .mariadb: "root"
        case .postgresql: "postgres"
        case .redis, .valkey, .mongodb, .memcached: nil
        }
    }

    var sfSymbol: String {
        switch self {
        case .mysql, .mariadb: "cylinder.split.1x2.fill"
        case .postgresql: "cylinder.fill"
        case .redis, .valkey: "bolt.circle.fill"
        case .mongodb: "leaf.circle.fill"
        case .memcached: "memorychip.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .mysql: .blue
        case .mariadb: .teal
        case .postgresql: .indigo
        case .redis: .red
        case .valkey: .orange
        case .mongodb: .green
        case .memcached: .purple
        }
    }

    var category: String {
        switch self {
        case .mysql, .mariadb, .postgresql: "關聯式資料庫 (SQL)"
        case .redis, .valkey, .memcached: "記憶體快取 (Key-Value)"
        case .mongodb: "文件型資料庫 (NoSQL)"
        }
    }

    var configFileName: String {
        switch self {
        case .mysql, .mariadb: "my.cnf"
        case .postgresql: "postgresql.conf"
        case .redis: "redis.conf"
        case .valkey: "valkey.conf"
        case .mongodb: "mongod.conf"
        case .memcached: "memcached.args"
        }
    }

    var homebrewFormulaPrefixes: [String] {
        switch self {
        case .mysql: ["mysql"]
        case .mariadb: ["mariadb"]
        case .postgresql: ["postgresql", "libpq"]
        case .redis: ["redis"]
        case .valkey: ["valkey"]
        case .mongodb: ["mongodb-community"]
        case .memcached: ["memcached"]
        }
    }
}
