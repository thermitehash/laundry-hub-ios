import Foundation

/// The fake server's own serial executor: one thread with an 8 MB stack.
///
/// The fake answers every command synchronously inside one actor call (big
/// switches, deep JSON encoding of whole garments). On the cooperative pool's
/// 512 KB stacks that ran out of room as the API grew (a SIGBUS in the tests),
/// so the actor runs its jobs here instead. The thread ends with the executor.
final class BigStackExecutor: SerialExecutor, @unchecked Sendable {
    private final class Queue: @unchecked Sendable {
        let condition = NSCondition()
        var jobs: [UnownedJob] = []
        var stopped = false
        /// Weak: the thread needs the executor to run a job on, without keeping it alive.
        weak var executor: BigStackExecutor?
    }

    private let queue = Queue()

    init(name: String) {
        let queue = queue
        let thread = Thread {
            while true {
                queue.condition.lock()
                while queue.jobs.isEmpty, !queue.stopped { queue.condition.wait() }
                if queue.jobs.isEmpty { queue.condition.unlock(); return }
                let job = queue.jobs.removeFirst()
                let executor = queue.executor
                queue.condition.unlock()
                guard let executor else { return }
                job.runSynchronously(on: executor.asUnownedSerialExecutor())
            }
        }
        thread.name = name
        thread.stackSize = 8 << 20
        queue.executor = self
        thread.start()
    }

    deinit {
        queue.condition.lock()
        queue.stopped = true
        queue.condition.signal()
        queue.condition.unlock()
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.condition.lock()
        queue.jobs.append(job)
        queue.condition.signal()
        queue.condition.unlock()
    }

    func asUnownedSerialExecutor() -> UnownedSerialExecutor { UnownedSerialExecutor(ordinary: self) }
}
