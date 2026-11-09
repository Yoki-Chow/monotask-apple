import Foundation

/// 混合逻辑时钟：各段定宽零填充，字典序 == 逻辑序，是同步侧 LWW 的唯一依据。
struct Hlc: Equatable, Comparable, CustomStringConvertible {
    let millis: Int
    let counter: Int
    let nodeId: String

    init(_ millis: Int, _ counter: Int, _ nodeId: String) throws {
        guard millis >= 0, counter >= 0, counter <= 99_999 else {
            throw MonotaskError.malformedHlc("millis/counter out of range: \(millis)/\(counter)")
        }
        guard Hlc.isValidNodeId(nodeId) else {
            throw MonotaskError.malformedHlc("nodeId must be 8 lowercase hex chars: \(nodeId)")
        }
        self.millis = millis
        self.counter = counter
        self.nodeId = nodeId
    }

    static func isValidNodeId(_ nodeId: String) -> Bool {
        guard nodeId.count == 8 else { return false }
        for c in nodeId {
            if !((c >= "0" && c <= "9") || (c >= "a" && c <= "f")) {
                return false
            }
        }
        return true
    }

    var value: String {
        Hlc.pad(millis, width: 16) + "-" + Hlc.pad(counter, width: 5) + "-" + nodeId
    }

    private static func pad(_ number: Int, width: Int) -> String {
        let digits = String(number)
        if digits.count >= width { return digits }
        return String(repeating: "0", count: width - digits.count) + digits
    }

    static func parse(_ value: String) throws -> Hlc {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let millis = Int(parts[0]),
              let counter = Int(parts[1]) else {
            throw MonotaskError.malformedHlc(value)
        }
        return try Hlc(millis, counter, String(parts[2]))
    }

    static func < (lhs: Hlc, rhs: Hlc) -> Bool {
        lhs.value < rhs.value
    }

    var description: String { value }
}

/// tick 只允许在写事务内调用：互斥由事务串行化保证，类型自身不加锁。
final class HlcClock {
    let nodeId: String
    private let physicalMillis: () -> Int
    private var last: Hlc?

    init(nodeId: String, physicalMillis: (() -> Int)? = nil) {
        self.nodeId = nodeId
        self.physicalMillis = physicalMillis ?? { Int(Date().timeIntervalSince1970 * 1000) }
    }

    func tick() throws -> Hlc {
        let now = physicalMillis()
        let next: Hlc
        if let last {
            if now > last.millis {
                next = try Hlc(now, 0, nodeId)
            } else {
                next = try Hlc(last.millis, last.counter + 1, nodeId)
            }
        } else {
            next = try Hlc(now, 0, nodeId)
        }
        last = next
        return next
    }
}
