import Darwin
import Foundation

// MARK: - Darwin libproc Resource Monitor

enum ResourceMonitor {
    static func isProcessAlive(pid: Int32) -> Bool { pid > 0 && (kill(pid, 0) == 0 || errno == EPERM) }

    static func executablePath(for pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(decoding: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
    }

    static func processName(for pid: Int32) -> String {
        guard pid > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: Int(MAXCOMLEN) * 2 + 1)
        let n = proc_name(pid, &buf, UInt32(buf.count))
        if n > 0 { return String(decoding: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self) }
        return executablePath(for: pid).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
    }

    static func childPIDs(of parentPID: Int32) -> [Int32] {
        guard parentPID > 0 else { return [] }
        var buf = [Int32](repeating: 0, count: 64)
        let bytes = proc_listchildpids(parentPID, &buf, Int32(buf.count * MemoryLayout<Int32>.size))
        guard bytes > 0 else { return [] }
        return buf.prefix(min(buf.count, Int(bytes) / MemoryLayout<Int32>.size)).filter { $0 > 0 }
    }

    static func residentMemoryBytes(for pid: Int32) -> UInt64 {
        guard pid > 0 else { return 0 }
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size ? info.pti_resident_size : 0
    }

    static var isRosettaInstalled: Bool {
        #if arch(arm64)
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/share/rosetta/rosetta")
        #else
        true
        #endif
    }

    static var hostArchitecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }
}

// MARK: - POSIX Sockets + In-Process libproc Port Inspector (>100x faster than lsof)

enum PortScanner {
    static let validPortRange = 1025...65535

    static func isPortAvailable(_ port: Int) -> Bool {
        guard (1...65535).contains(port) else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0); guard fd >= 0 else { return false }; defer { close(fd) }
        var addr = makeAddr(host: "127.0.0.1", port: port)
        return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
    }

    static func isTCPPortOpen(host: String = "127.0.0.1", port: Int) -> Bool {
        guard (1...65535).contains(port) else { return false }
        let resolved = host == "localhost" ? "127.0.0.1" : host
        guard inet_addr(resolved) != INADDR_NONE else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0); guard fd >= 0 else { return false }; defer { close(fd) }
        var tv = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = makeAddr(host: resolved, port: port)
        return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
    }

    static func nextAvailablePort(startingFrom preferred: Int, excluding reserved: Set<Int>, isAvailable: (Int) -> Bool = isPortAvailable) -> Int {
        let start = min(max(validPortRange.lowerBound, preferred), validPortRange.upperBound)
        for p in start...validPortRange.upperBound where !reserved.contains(p) && isAvailable(p) { return p }
        if start > validPortRange.lowerBound {
            for p in validPortRange.lowerBound..<start where !reserved.contains(p) && isAvailable(p) { return p }
        }
        return start
    }

    static func portOwnerDescription(port: Int) -> String? {
        guard (1...65535).contains(port) else { return nil }
        let target = UInt16(port)
        var found: (Int32, String)?
        inspectTCPSockets(pids: currentUserPIDs()) { pid, tcp in
            guard tcp.tcpsi_state == TSI_S_LISTEN, UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport)) == target else { return false }
            found = (pid, ResourceMonitor.processName(for: pid)); return true
        }
        return found.map { $1.isEmpty ? "PID \($0)" : "\($1) (PID \($0))" }
    }

    static func activeClientConnections(port: Int, serverPID: Int32?) -> [ActiveClientConnection] {
        activeClientConnections(forPorts: [port: serverPID])[port] ?? []
    }

    /// Single-pass batched `libproc` client connection lookup with ~0.02ms idle server-PID fast path.
    static func activeClientConnections(forPorts portMap: [Int: Int32?]) -> [Int: [ActiveClientConnection]] {
        let valid = portMap.filter { (1...65535).contains($0.key) }
        guard !valid.isEmpty else { return [:] }
        let targets = Set(valid.keys.map { UInt16($0) })
        var serverRemotes: [Int: [String]] = [:], serverPIDs: [Int: Set<Int32>] = [:], allServerPIDs: [Int32] = []
        var allKnown = true

        for (port, spid) in valid {
            if let spid, spid > 0 {
                let group = Set([spid] + ResourceMonitor.childPIDs(of: spid))
                serverPIDs[port] = group; allServerPIDs.append(contentsOf: group)
            } else { allKnown = false }
        }

        if allKnown && !allServerPIDs.isEmpty {
            inspectTCPSockets(pids: allServerPIDs) { pid, tcp in
                guard tcp.tcpsi_state == TSI_S_ESTABLISHED else { return false }
                let lp = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
                guard targets.contains(lp), serverPIDs[Int(lp)]?.contains(pid) == true else { return false }
                let rp = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_fport))
                serverRemotes[Int(lp), default: []].append(formatIP(tcp.tcpsi_ini, local: false, port: rp))
                return false
            }
            if serverRemotes.isEmpty { return Dictionary(uniqueKeysWithValues: valid.keys.map { ($0, []) }) }
        }

        var clients: [Int: [ActiveClientConnection]] = [:], names: [Int32: String] = [:]
        let active = allKnown ? Set(serverRemotes.keys.map { UInt16($0) }) : targets

        inspectTCPSockets(pids: currentUserPIDs()) { pid, tcp in
            guard tcp.tcpsi_state == TSI_S_ESTABLISHED else { return false }
            let rp = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_fport))
            let lp = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
            if active.contains(rp), serverPIDs[Int(rp)]?.contains(pid) != true {
                let name = names[pid] ?? { let n = ResourceMonitor.processName(for: pid); let l = n.isEmpty ? "未知程式" : n; names[pid] = l; return l }()
                clients[Int(rp), default: []].append(ActiveClientConnection(processName: name, pid: pid, endpoint: formatIP(tcp.tcpsi_ini, local: true, port: lp)))
            } else if !allKnown, active.contains(lp), valid[Int(lp)] == nil || serverPIDs[Int(lp)]?.contains(pid) == true {
                serverRemotes[Int(lp), default: []].append(formatIP(tcp.tcpsi_ini, local: false, port: rp))
            }
            return false
        }

        return Dictionary(uniqueKeysWithValues: valid.keys.map { port in
            if let c = clients[port], !c.isEmpty { return (port, c) }
            if let r = serverRemotes[port], !r.isEmpty { return (port, r.map { ActiveClientConnection(processName: "外部用戶端", pid: nil, endpoint: $0) }) }
            return (port, [])
        })
    }

    private static func makeAddr(host: String, port: Int) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET)
        a.sin_port = in_port_t(port).bigEndian; a.sin_addr = in_addr(s_addr: inet_addr(host))
        return a
    }

    private static func currentUserPIDs() -> [Int32] {
        let uid = getuid()
        var pids = [Int32](repeating: 0, count: 512)
        var bytes = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, Int32(pids.count * MemoryLayout<Int32>.size))
        if Int(bytes) / MemoryLayout<Int32>.size >= pids.count {
            let need = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
            if need > 0 {
                pids = [Int32](repeating: 0, count: Int(need) / MemoryLayout<Int32>.size + 64)
                bytes = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, Int32(pids.count * MemoryLayout<Int32>.size))
            }
        }
        guard bytes > 0 else { return [] }
        return pids.prefix(min(pids.count, Int(bytes) / MemoryLayout<Int32>.size)).filter { $0 > 0 }
    }

    private static func inspectTCPSockets(pids: [Int32], visitor: (Int32, tcp_sockinfo) -> Bool) {
        let fdStride = MemoryLayout<proc_fdinfo>.size, sockSize = Int32(MemoryLayout<socket_fdinfo>.size)
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: 256)
        for pid in pids where pid > 0 {
            var filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * fdStride))
            guard filled > 0 else { continue }
            var count = Int(filled) / fdStride
            if count >= fds.count {
                let exact = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
                if exact > Int32(fds.count * fdStride) {
                    fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(exact) / fdStride + 32)
                    filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * fdStride))
                    guard filled > 0 else { continue }
                    count = Int(filled) / fdStride
                }
            }
            for i in 0..<count where fds[i].proc_fdtype == PROX_FDTYPE_SOCKET {
                var si = socket_fdinfo()
                if proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &si, sockSize) == sockSize, si.psi.soi_kind == SOCKINFO_TCP {
                    if visitor(pid, si.psi.soi_proto.pri_tcp) { return }
                }
            }
        }
    }

    private static func formatIP(_ ini: in_sockinfo, local: Bool, port: UInt16) -> String {
        var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let isV6 = (ini.insi_vflag & UInt8(INI_IPV6)) != 0
        let ok: Bool
        if isV6 {
            var a6 = local ? ini.insi_laddr.ina_6 : ini.insi_faddr.ina_6
            ok = inet_ntop(AF_INET6, &a6, &buf, socklen_t(buf.count)) != nil
        } else {
            var a4 = local ? ini.insi_laddr.ina_46.i46a_addr4 : ini.insi_faddr.ina_46.i46a_addr4
            ok = inet_ntop(AF_INET, &a4, &buf, socklen_t(buf.count)) != nil
        }
        guard ok else { return "127.0.0.1:\(port)" }
        let nul = buf.firstIndex(of: 0) ?? buf.count
        let ip = String(decoding: buf.prefix(nul).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return isV6 ? "[\(ip)]:\(port)" : "\(ip):\(port)"
    }
}
