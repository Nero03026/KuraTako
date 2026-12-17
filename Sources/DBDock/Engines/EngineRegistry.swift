import Foundation

enum EngineRegistry {
    static func engine(for type: DatabaseEngineType) -> any DatabaseEngine {
        switch type {
        case .mysql: MySQLEngine()
        case .mariadb: MariaDBEngine()
        case .postgresql: PostgreSQLEngine()
        case .redis: RedisEngine(engineType: .redis)
        case .valkey: RedisEngine(engineType: .valkey)
        case .mongodb: MongoDBEngine()
        case .memcached: MemcachedEngine()
        }
    }
}
