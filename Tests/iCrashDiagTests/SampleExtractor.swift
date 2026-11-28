import Foundation
@testable import iCrashDiag

/// Stands in for `idevicecrashreport`: "extracts" the app's bundled sample logs into the folder
/// the view model gives, and remembers which iPhones it was asked for. No process, no phone.
///
/// `gated`: the extraction waits for `open()`, so a test or the capture bench can look at the
/// page while the logs are being read.
final class SampleExtractor: @unchecked Sendable {
    private let lock = NSLock()
    private var udids: [String] = []
    private var folders: [URL] = []
    private let samples: URL?
    private let gate: DispatchSemaphore?
    private let failsHalfway: Bool

    /// `samples`: `AppViewModel.bundledSamplesURL`, read on the main actor by the caller.
    /// `failsHalfway`: copies ONE sample, then reports a failure — a copy cut by an unplugged cable.
    init(samples: URL?, gated: Bool = false, failsHalfway: Bool = false) {
        self.samples = samples
        self.gate = gated ? DispatchSemaphore(value: 0) : nil
        self.failsHalfway = failsHalfway
    }

    /// The iPhones whose logs were asked for, in order.
    var calls: [String] { lock.withLock { udids } }

    /// The folders the view model asked it to copy into, in order.
    var directories: [URL] { lock.withLock { folders } }

    /// Lets a gated extraction finish.
    func open() { gate?.signal() }

    var extractor: AppViewModel.LogExtractor {
        { [self] udid, directory in
            lock.withLock { udids.append(udid); folders.append(directory) }
            // WHY a semaphore in a detached task: the view model runs the extractor off the
            // main actor (it is a process in the app); blocking that one worker is what the real
            // tool does for the seconds it copies.
            gate?.wait()
            guard let samples,
                  let files = try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil),
                  !files.isEmpty else {
                return (false, "no bundled samples")
            }
            for file in failsHalfway ? Array(files.prefix(1)) : files {
                try? FileManager.default.copyItem(at: file, to: directory.appendingPathComponent(file.lastPathComponent))
            }
            return failsHalfway ? (false, "device disconnected") : (true, "")
        }
    }
}

extension SessionHistoryStore {
    /// A history in a fresh temporary folder, so tests and the bench never write into the
    /// technician's real one (Application Support).
    static func throwaway() -> SessionHistoryStore {
        SessionHistoryStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("iCrashDiag-tests-\(UUID().uuidString)", isDirectory: true))
    }
}
