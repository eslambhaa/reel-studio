import Observation
import Testing

@MainActor private final class Late { var task: Task<Void, Never>? }

/// Does `meanwhile` in the middle of `work`: `flag` turning true queues it on the main thread, so it runs at the
/// first pause of the work and before the work goes on. No waiting for a moment that may already have passed.
@MainActor func during(
  _ flag: () -> Bool, of work: () async -> Void, _ meanwhile: @escaping @MainActor () async -> Void
) async {
  let late = Late()
  withObservationTracking {
    _ = flag()
  } onChange: {
    MainActor.assumeIsolated { late.task = Task { await meanwhile() } }
  }
  await work()
  #expect(late.task != nil, "it never started")
  await late.task?.value
}
