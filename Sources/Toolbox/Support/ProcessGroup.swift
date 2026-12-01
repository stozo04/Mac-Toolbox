import Darwin
import Foundation

/// A program started as the leader of a process group of its own, so one signal reaches it and every process it started.
struct ProcessGroup {
    struct Streams {
        let input: FileHandle?
        let output: FileHandle
        let error: FileHandle
    }

    let leader: pid_t

    static func start(_ path: String, _ arguments: [String], _ streams: Streams) -> ProcessGroup? {
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }

        var everySignal = sigset_t(), noSignal = sigset_t()
        sigfillset(&everySignal)
        sigemptyset(&noSignal)
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        var prepared = posix_spawnattr_setpgroup(&attributes, 0) == 0
            && posix_spawnattr_setsigdefault(&attributes, &everySignal) == 0
            && posix_spawnattr_setsigmask(&attributes, &noSignal) == 0
            && posix_spawnattr_setflags(&attributes, Int16(flags)) == 0
        if let input = streams.input {
            prepared = prepared && posix_spawn_file_actions_adddup2(&actions, input.fileDescriptor, STDIN_FILENO) == 0
        } else {
            prepared = prepared && posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0
        }
        prepared = prepared && posix_spawn_file_actions_adddup2(&actions, streams.output.fileDescriptor, STDOUT_FILENO) == 0
            && posix_spawn_file_actions_adddup2(&actions, streams.error.fileDescriptor, STDERR_FILENO) == 0
        guard prepared else { return nil }

        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var leader: pid_t = 0
        guard posix_spawn(&leader, path, &actions, &attributes, argv, environ) == 0 else { return nil }
        return ProcessGroup(leader: leader)
    }

    /// Leaves the leader unreaped: until `reap`, its number, and so the group's, cannot be given to another process.
    func waitForLeaderToExit() {
        var info = siginfo_t()
        while waitid(P_PID, id_t(leader), &info, WEXITED | WNOWAIT) == -1, errno == EINTR {}
    }

    /// The leader's exit status, or the number of the signal that ended it.
    func reap() -> Int32 {
        var status: Int32 = 0
        while waitpid(leader, &status, 0) == -1, errno == EINTR {}
        let endingSignal = status & Self.signalBits
        return endingSignal == 0 ? (status >> Self.exitStatusShift) & Self.exitStatusBits : endingSignal
    }

    func signal(_ signal: Int32) { kill(-leader, signal) }

    var hasLivingMembers: Bool {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PGRP, leader]
        let stride = MemoryLayout<kinfo_proc>.stride
        let levels = UInt32(name.count)
        for _ in 0..<Self.triesWhenTheGroupOutgrowsTheRoom {
            var size = 0
            guard sysctl(&name, levels, nil, &size, nil, 0) == 0, size > 0 else { return false }
            var members = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + Self.roomForProcessesStartedMeanwhile)
            size = members.count * stride
            if sysctl(&name, levels, &members, &size, nil, 0) == 0 {
                return members.prefix(size / stride).contains { $0.kp_proc.p_stat != SZOMB }
            }
            guard errno == ENOMEM else { return false }
        }
        return true
    }

    private static let signalBits: Int32 = 0x7f
    private static let exitStatusShift: Int32 = 8
    private static let exitStatusBits: Int32 = 0xff
    private static let roomForProcessesStartedMeanwhile = 32
    private static let triesWhenTheGroupOutgrowsTheRoom = 3
}
