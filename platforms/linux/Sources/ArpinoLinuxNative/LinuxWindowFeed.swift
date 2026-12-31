import Foundation
import Glibc

/// One-way packets to a Qt helper. A blocked helper cannot stall the
/// listener. The child inherits only the read end as standard input.
struct LinuxWindowFeed: Sendable {
    let input: FileHandle
    private let output: FileHandle

    init?() {
        var sockets = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, Int32(SOCK_SEQPACKET.rawValue | SOCK_CLOEXEC.rawValue), 0, &sockets) == 0
        else { return nil }
        output = FileHandle(fileDescriptor: sockets[0], closeOnDealloc: true)
        input = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: true)
        guard shutdown(sockets[0], Int32(SHUT_RD)) == 0,
              shutdown(sockets[1], Int32(SHUT_WR)) == 0 else { return nil }
    }

    func send(_ data: Data) {
        _ = data.withUnsafeBytes {
            Glibc.send(output.fileDescriptor, $0.baseAddress, $0.count, Int32(MSG_DONTWAIT | MSG_NOSIGNAL))
        }
    }

    func close() { try? output.close() }
}
