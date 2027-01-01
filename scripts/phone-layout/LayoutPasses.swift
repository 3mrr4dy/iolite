#if DEBUG && targetEnvironment(simulator)
    import Foundation
    import Synchronization

    /// Standalone probe build. Record only fixed component names and counts.
    public enum LayoutPasses {
        private static let counts = Mutex<[String: Int]>([:])

        static func note(_ key: String) {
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
