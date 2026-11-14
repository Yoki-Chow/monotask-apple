import GRDB

/// ValueObservation 异步值序列的密封包装（同 Store/ItemsFeed 模式）：公共面只有 AsyncSequence。
/// 首值（初始查询结果）在迭代开始时立即发射。
public struct TagsFeed: AsyncSequence {
    public typealias Element = [Tag]

    let source: AsyncValueObservation<[Tag]>

    init(source: AsyncValueObservation<[Tag]>) {
        self.source = source
    }

    public struct AsyncIterator: AsyncIteratorProtocol {
        let advance: () async throws -> [Tag]?

        public mutating func next() async throws -> [Tag]? {
            try await advance()
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        var inner = source.makeAsyncIterator()
        return AsyncIterator(advance: { try await inner.next() })
    }
}

/// 详情面板单条监听：条目不存在 / 被物理清除时发射 nil。
public struct TaskItemFeed: AsyncSequence {
    public typealias Element = TaskItem?

    let source: AsyncValueObservation<TaskItem?>

    init(source: AsyncValueObservation<TaskItem?>) {
        self.source = source
    }

    public struct AsyncIterator: AsyncIteratorProtocol {
        let advance: () async throws -> TaskItem??

        public mutating func next() async throws -> TaskItem?? {
            try await advance()
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        var inner = source.makeAsyncIterator()
        return AsyncIterator(advance: { try await inner.next() })
    }
}

extension AppDatabase {
    func observeTags(_ fetch: @escaping (Database) throws -> [Tag]) -> TagsFeed {
        TagsFeed(source: ValueObservation.tracking(fetch).values(in: dbQueue))
    }

    func observeTaskItem(_ fetch: @escaping (Database) throws -> TaskItem?) -> TaskItemFeed {
        TaskItemFeed(source: ValueObservation.tracking(fetch).values(in: dbQueue))
    }
}
