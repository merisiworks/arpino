import CArpinoLinux
import Foundation
import Glibc

/// The app's one clock, the same one the kernel stamps key events with.
public func nowNanoseconds() -> UInt64 { arpino_now() }

public struct LinuxError: Error, CustomStringConvertible {
    public let what: String
    public let code: Int32
    public init(_ what: String, code: Int32) {
        self.what = what
        self.code = code
    }
    public var description: String { "\(what): \(String(cString: strerror(code)))" }
}

/// A descriptor that wakes a waiting thread. Safe from any thread.
public final class LinuxWakeUp: @unchecked Sendable {
    public let descriptor: Int32
    public init() {
        descriptor = arpino_event_open()
        precondition(descriptor >= 0, "eventfd")
    }
    deinit { close(descriptor) }
    public func signal() { arpino_event_set(descriptor) }
    public func clear() { arpino_event_clear(descriptor) }
}

/// Text from a fixed C array.
func text<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
    }
}

func setBits<T>(_ tuple: T) -> Set<UInt16> {
    withUnsafeBytes(of: tuple) { raw in
        var bits: Set<UInt16> = []
        for (index, byte) in raw.enumerated() where byte != 0 {
            for bit in 0..<8 where byte & (1 << UInt8(bit)) != 0 { bits.insert(UInt16(index * 8 + bit)) }
        }
        return bits
    }
}

/// Calls a C function that fills a buffer with the reason it failed.
func withReason(_ call: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
    var buffer = [CChar](repeating: 0, count: 256)
    let result = buffer.withUnsafeMutableBufferPointer { call($0.baseAddress!, $0.count) }
    if result < 0 {
        throw LinuxReason(text: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
    }
}

/// Why something could not be started, in words.
public struct LinuxReason: Error, CustomStringConvertible {
    public let text: String
    public var description: String { text }
}

/// The kernel's event types (linux/input-event-codes.h).
public enum EventType {
    public static let synchronize: UInt16 = 0
    public static let key: UInt16 = 1
    public static let relative: UInt16 = 2
    public static let absolute: UInt16 = 3
}
