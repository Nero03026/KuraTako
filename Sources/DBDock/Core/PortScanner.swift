import Darwin
import Foundation

enum PortScanner {
    /// Returns true if 127.0.0.1:<port> can be bound right now.
    static func isPortAvailable(_ port: Int) -> Bool {
        guard port > 0 && port <= 65535 else { return false }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    /// Returns true if a service is currently accepting TCP connections on host:port.
    static func isTCPPortOpen(host: String = "127.0.0.1", port: Int) -> Bool {
        guard port > 0 && port <= 65535 else { return false }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr(host))

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    /// Finds the next available port starting from `preferred`, avoiding both reserved and in-use ports.
    static func nextAvailablePort(startingFrom preferred: Int, excluding reserved: Set<Int>) -> Int {
        var candidate = max(1025, preferred)
        while candidate < 65535 {
            if !reserved.contains(candidate) && isPortAvailable(candidate) {
                return candidate
            }
            candidate += 1
        }
        return preferred
    }

    /// Uses `lsof` to identify the process occupying a port (best-effort diagnostic).
    static func portOwnerDescription(port: Int) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "cn"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            return nil
        }

        var pid: String?
        var command: String?
        for line in output.split(separator: "\n") {
            if line.hasPrefix("p") {
                pid = String(line.dropFirst())
            } else if line.hasPrefix("c") {
                command = String(line.dropFirst())
            }
        }

        if let command, let pid {
            return "\(command) (PID \(pid))"
        }
        return command ?? pid
    }

    /// Uses `lsof` to list currently established TCP client connections to `port`.
    static func activeClientConnections(port: Int, serverPID: Int32?) -> [ActiveClientConnection] {
        guard port > 0 && port <= 65535 else { return [] }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:ESTABLISHED", "-F", "pcn"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            return []
        }

        let targetSuffix = ":\(port)"
        var currentPID: Int32?
        var currentCommand = ""
        var clientConnections: [ActiveClientConnection] = []
        var serverSideRemotes: [String] = []

        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine)
            if line.hasPrefix("p") {
                currentPID = Int32(line.dropFirst())
                currentCommand = ""
            } else if line.hasPrefix("c") {
                currentCommand = String(line.dropFirst()).replacingOccurrences(of: "\\x20", with: " ")
            } else if line.hasPrefix("n") {
                let name = String(line.dropFirst())
                let parts = name.components(separatedBy: "->")
                guard parts.count == 2 else { continue }
                let localAddr = parts[0]
                let remoteAddr = parts[1]

                if remoteAddr.hasSuffix(targetSuffix), currentPID != serverPID {
                    clientConnections.append(
                        ActiveClientConnection(
                            processName: currentCommand.isEmpty ? "未知程式" : currentCommand,
                            pid: currentPID,
                            endpoint: localAddr
                        )
                    )
                } else if localAddr.hasSuffix(targetSuffix), serverPID == nil || currentPID == serverPID {
                    serverSideRemotes.append(remoteAddr)
                }
            }
        }

        if !clientConnections.isEmpty {
            return clientConnections
        }
        return serverSideRemotes.map {
            ActiveClientConnection(processName: "外部用戶端", pid: nil, endpoint: $0)
        }
    }
}
