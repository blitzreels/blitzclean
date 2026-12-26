import Foundation

enum ConcurrentMap {
  struct Request<Input: Sendable, Output: Sendable> {
    let inputs: [Input]
    let workers: Int
    let transform: @Sendable (Input) -> Output?
  }

  static func run<Input: Sendable, Output: Sendable>(_ request: Request<Input, Output>) -> [Output]
  {
    guard !request.inputs.isEmpty else { return [] }
    let results = Results<Output>(count: request.inputs.count)
    let inputs = request.inputs
    let transform = request.transform
    DispatchQueue.concurrentPerform(iterations: min(request.workers, inputs.count)) { _ in
      while let index = results.next() {
        if let output = transform(inputs[index]) { results.record((index, output)) }
      }
    }
    return results.ordered
  }

  private final class Results<Output: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let count: Int
    private var cursor = 0
    private var values: [Int: Output] = [:]

    init(count: Int) { self.count = count }

    func next() -> Int? {
      lock.withLock {
        guard cursor < count else { return nil }
        defer { cursor += 1 }
        return cursor
      }
    }

    func record(_ value: (index: Int, output: Output)) {
      lock.withLock { values[value.index] = value.output }
    }

    var ordered: [Output] {
      lock.withLock { values.sorted { $0.key < $1.key }.map(\.value) }
    }
  }
}
