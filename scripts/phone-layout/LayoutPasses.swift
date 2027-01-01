#if DEBUG && targetEnvironment(simulator)
    import Foundation
    import Synchronization

    /// Standalone probe build. Record only fixed component names and counts.
    public enum LayoutPasses {
        private static let counts = Mutex<[String: Int]>([:])
        private static let redirect: Void = {
            let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ViewChanges")
            let fd = open(file.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            _ = dup2(fd, STDOUT_FILENO)
        }()

        static func note(_ key: String) {
            _ = redirect
            counts.withLock { values in values[key, default: 0] += 1 }
        }

        public static func save() {
            fflush(nil)
            let current = counts.withLock { $0 }
            let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("LayoutPasses.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try? encoder.encode(current).write(to: file, options: .atomic)
        }
    }
#endif
