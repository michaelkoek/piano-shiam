import Synchronization

/// Lock-free single-producer / single-consumer ring of Float samples.
/// The producer is the realtime audio thread: `write` does no allocation and takes no lock.
/// The consumer is the analysis queue.
public final class SPSCRingBuffer: @unchecked Sendable {
    public let capacity: Int
    private let storage: UnsafeMutablePointer<Float>
    /// Monotonic counters (never wrapped), so full and empty are unambiguous.
    private let written = Atomic<Int>(0)
    private let read = Atomic<Int>(0)
    /// Samples dropped because the consumer fell behind.
    private let overflowCount = Atomic<Int>(0)

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit { storage.deallocate() }

    public var overflowedSamples: Int { overflowCount.load(ordering: .relaxed) }
    public var totalWritten: Int { written.load(ordering: .acquiring) }
    /// Samples consumed so far (consumer side). Sample index n of the stream = n-th sample ever written.
    public var totalRead: Int { read.load(ordering: .acquiring) }

    /// Producer side. Drops the samples that do not fit.
    public func write(_ source: UnsafePointer<Float>, count: Int) {
        let w = written.load(ordering: .relaxed)
        let r = read.load(ordering: .acquiring)
        let free = capacity - (w - r)
        let n = min(count, free)
        if n < count { overflowCount.add(count - n, ordering: .relaxed) }
        guard n > 0 else { return }
        let start = w % capacity
        let first = min(n, capacity - start)
        (storage + start).update(from: source, count: first)
        if first < n { storage.update(from: source + first, count: n - first) }
        written.store(w + n, ordering: .releasing)
    }

    /// Consumer side. Appends everything available to `out`; returns the count.
    @discardableResult
    public func readAll(into out: inout [Float]) -> Int {
        let r = read.load(ordering: .relaxed)
        let w = written.load(ordering: .acquiring)
        let n = w - r
        guard n > 0 else { return 0 }
        let start = r % capacity
        let first = min(n, capacity - start)
        out.append(contentsOf: UnsafeBufferPointer(start: storage + start, count: first))
        if first < n { out.append(contentsOf: UnsafeBufferPointer(start: storage, count: n - first)) }
        read.store(r + n, ordering: .releasing)
        return n
    }
}
