import Darwin

enum ProcessTree {
    struct Member: Equatable {
        let pid: pid_t
        let startSeconds: Int
        let startMicroseconds: Int32
    }

    static func descendants(of roots: [pid_t]) -> [Member] {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let table = entries(&name).map { (member: member($0), parent: $0.kp_eproc.e_ppid) }
        var seen = Set(roots)
        var frontier = roots
        var found: [Member] = []
        while let parent = frontier.popLast() {
            for entry in table where entry.parent == parent && seen.insert(entry.member.pid).inserted {
                found.append(entry.member)
                frontier.append(entry.member.pid)
            }
        }
        return found
    }

    static func isAlive(_ member: Member) -> Bool {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, member.pid]
        return entries(&name).contains { self.member($0) == member }
    }

    static func signal(_ members: [Member], _ signal: Int32) {
        for member in members where isAlive(member) { kill(member.pid, signal) }
    }

    private static func member(_ info: kinfo_proc) -> Member {
        let started = info.kp_proc.p_starttime
        return Member(pid: info.kp_proc.p_pid, startSeconds: started.tv_sec, startMicroseconds: started.tv_usec)
    }

    private static let roomForProcessesStartedMeanwhile = 32
    private static let triesWhenTheTableOutgrowsTheRoom = 3

    private static func entries(_ name: inout [Int32]) -> [kinfo_proc] {
        let stride = MemoryLayout<kinfo_proc>.stride
        let levels = UInt32(name.count)
        for _ in 0..<triesWhenTheTableOutgrowsTheRoom {
            var size = 0
            guard sysctl(&name, levels, nil, &size, nil, 0) == 0, size > 0 else { return [] }
            var table = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + roomForProcessesStartedMeanwhile)
            size = table.count * stride
            if sysctl(&name, levels, &table, &size, nil, 0) == 0 { return Array(table.prefix(size / stride)) }
            guard errno == ENOMEM else { return [] }
        }
        return []
    }
}
