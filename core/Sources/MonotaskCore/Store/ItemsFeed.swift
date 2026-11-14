import GRDB

/// ValueObservation 异步值序列的密封包装：公共面只有 AsyncSequence，不暴露任何 GRDB 类型。
/// 首值（初始查询结果）在迭代开始时立即发射。
public struct ItemsFeed: AsyncSequence {
    public typealias Element = [TaskItem]

    let source: AsyncValueObservation<[TaskItem]>

    init(source: AsyncValueObservation<[TaskItem]>) {
        self.source = source
    }

    public struct AsyncIterator: AsyncIteratorProtocol {
        let advance: () async throws -> [TaskItem]?

        public mutating func next() async throws -> [TaskItem]? {
            try await advance()
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        var inner = source.makeAsyncIterator()
        return AsyncIterator(advance: { try await inner.next() })
    }
}
