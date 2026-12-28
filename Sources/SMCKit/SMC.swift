import Foundation
import IOKit

public enum SMCError: Error, CustomStringConvertible {
    case serviceNotFound
    case openFailed(kern_return_t)
    case callFailed(key: String, code: kern_return_t)
    case rejected(key: String, result: UInt8)
    case unexpectedType(key: String, type: String)

    public var description: String {
        switch self {
        case .serviceNotFound: return "AppleSMC service not found"
        case .openFailed(let c): return "could not open AppleSMC (0x\(Self.hex(c)))"
        case .callFailed(let k, let c): return "\(k): IOKit error 0x\(Self.hex(c))"
        case .rejected(let k, let r): return "\(k): SMC rejected request (0x\(String(r, radix: 16)))"
        case .unexpectedType(let k, let t): return "\(k): unexpected data type '\(t)'"
        }
    }

    private static func hex(_ c: kern_return_t) -> String {
        String(UInt32(bitPattern: c), radix: 16)
    }
}

/// Minimal AppleSMC client. Reading works as a normal user; writing needs root.
/// Not thread-safe: use each instance from one queue.
public final class SMC {
    /// Byte offsets in the 80-byte struct the AppleSMC driver exchanges.
    private enum Offset {
        static let key = 0, dataSize = 28, dataType = 32
        static let result = 40, command = 42, index = 44, bytes = 48
    }
    private enum Command {
        static let read: UInt8 = 5, write: UInt8 = 6, keyAtIndex: UInt8 = 8, keyInfo: UInt8 = 9
    }
    private static let structSize = 80

    public struct Value {
        public let type: String
        public let bytes: [UInt8]
    }

    private var connection: io_connect_t = 0
    private var infoCache: [String: (size: UInt32, type: String)] = [:]

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw SMCError.serviceNotFound }
        defer { IOObjectRelease(service) }
        let code = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard code == kIOReturnSuccess else { throw SMCError.openFailed(code) }
    }

    deinit { IOServiceClose(connection) }

    // MARK: Raw access

    public func read(_ key: String) throws -> Value {
        let info = try keyInfo(key)
        var input = request(key, Command.read)
        Self.put(&input, Offset.dataSize, info.size)
        let out = try call(input, key: key)
        let count = Int(min(info.size, 32))
        return Value(type: info.type, bytes: Array(out[Offset.bytes..<(Offset.bytes + count)]))
    }

    public func write(_ key: String, bytes: [UInt8]) throws {
        let info = try keyInfo(key)
        precondition(bytes.count == Int(info.size) && bytes.count <= 32, "wrong size for \(key)")
        var input = request(key, Command.write)
        Self.put(&input, Offset.dataSize, info.size)
        input.replaceSubrange(Offset.bytes..<(Offset.bytes + bytes.count), with: bytes)
        _ = try call(input, key: key)
    }

    public func exists(_ key: String) -> Bool { (try? keyInfo(key)) != nil }

    /// Every key name the SMC reports.
    public func allKeys() throws -> [String] {
        // "#KEY" is a big-endian count, unlike most other values on Apple Silicon.
        let count = try read("#KEY").bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return (0..<count).compactMap { index in
            var input = [UInt8](repeating: 0, count: Self.structSize)
            input[Offset.command] = Command.keyAtIndex
            Self.put(&input, Offset.index, index)
            guard let out = try? call(input, key: "#\(index)") else { return nil }
            return Self.string(Self.get(out, Offset.key))
        }
    }

    // MARK: Typed access

    public func float(_ key: String) throws -> Float {
        let value = try read(key)
        guard value.type == "flt ", value.bytes.count == 4 else {
            throw SMCError.unexpectedType(key: key, type: value.type)
        }
        return Float(bitPattern: Self.get(value.bytes, 0))
    }

    public func uint8(_ key: String) throws -> UInt8 {
        let value = try read(key)
        guard value.bytes.count == 1 else {
            throw SMCError.unexpectedType(key: key, type: value.type)
        }
        return value.bytes[0]
    }

    public func setFloat(_ key: String, _ value: Float) throws {
        let info = try keyInfo(key)
        guard info.type == "flt " else { throw SMCError.unexpectedType(key: key, type: info.type) }
        try write(key, bytes: withUnsafeBytes(of: value.bitPattern) { Array($0) })
    }

    public func setUInt8(_ key: String, _ value: UInt8) throws {
        try write(key, bytes: [value])
    }

    // MARK: Plumbing

    private func keyInfo(_ key: String) throws -> (size: UInt32, type: String) {
        if let cached = infoCache[key] { return cached }
        let out = try call(request(key, Command.keyInfo), key: key)
        let info = (size: Self.get(out, Offset.dataSize), type: Self.string(Self.get(out, Offset.dataType)))
        infoCache[key] = info
        return info
    }

    private func request(_ key: String, _ command: UInt8) -> [UInt8] {
        precondition(key.utf8.count == 4, "SMC keys are 4 characters")
        var input = [UInt8](repeating: 0, count: Self.structSize)
        Self.put(&input, Offset.key, key.utf8.reduce(0) { $0 << 8 | UInt32($1) })
        input[Offset.command] = command
        return input
    }

    private func call(_ input: [UInt8], key: String) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: Self.structSize)
        var size = Self.structSize
        let code = IOConnectCallStructMethod(connection, 2, input, input.count, &output, &size)
        guard code == kIOReturnSuccess else { throw SMCError.callFailed(key: key, code: code) }
        guard output[Offset.result] == 0 else {
            throw SMCError.rejected(key: key, result: output[Offset.result])
        }
        return output
    }

    private static func put(_ buffer: inout [UInt8], _ offset: Int, _ value: UInt32) {
        withUnsafeBytes(of: value) { buffer.replaceSubrange(offset..<(offset + 4), with: $0) }
    }

    private static func get(_ buffer: [UInt8], _ offset: Int) -> UInt32 {
        buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    private static func string(_ code: UInt32) -> String {
        String(decoding: withUnsafeBytes(of: code.bigEndian) { Array($0) }, as: UTF8.self)
    }
}
