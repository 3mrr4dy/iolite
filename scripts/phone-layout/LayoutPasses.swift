#if DEBUG && targetEnvironment(simulator)
    import Foundation
    import Synchronization

    /// Standalone probe build. Record only fixed component names and counts.
    public enum LayoutPasses {
        private static let counts = Mutex<[String: Int]>([:])
        private static let changes = Mutex<[[String]]>([])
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

        // Observation calls this on the writer's stack. Sample at most a few invalidations.
        // Only return addresses belonging to this disposable build go to the local symbolizer.
        static func invalidated() {
            let sample = counts.withLock { values in
                values["observedWrite", default: 0] += 1
                return values["observedWrite", default: 0] <= 8
            }
            guard sample else { return }
            var frames = [String]()
            for item in Thread.callStackReturnAddresses {
                let pc = item.uintValue
                var symbol = Dl_info()
                guard let address = UnsafeRawPointer(bitPattern: pc), dladdr(address, &symbol) != 0,
                    let path = symbol.dli_fname, let base = symbol.dli_fbase
                else { continue }
                let name = String(cString: path).split(separator: "/").last
                guard let name, name == "UsualBotMobile.debug.dylib" || name == "UsualBotMobile" else { continue }
                if frames.isEmpty {
                    frames = [String(name), String(UInt(bitPattern: base), radix: 16)]
                }
                if frames.first == String(name) { frames.append(String(pc - 1, radix: 16)) }
                if frames.count == 16 { break }
            }
            if frames.count > 2 { changes.withLock { $0.append(frames) } }
        }

        public static func save() {
            fflush(nil)
            let current = counts.withLock { $0 }
            let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("LayoutPasses.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try? encoder.encode(current).write(to: file, options: .atomic)
            let stackFile = file.deletingLastPathComponent().appendingPathComponent("WriterFrames.json")
            let stacks = changes.withLock { $0 }
            try? encoder.encode(stacks).write(to: stackFile, options: .atomic)
        }
    }
#endif
