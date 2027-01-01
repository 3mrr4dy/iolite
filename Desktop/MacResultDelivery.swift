import Foundation

/// Only the result already approved for sharing, held by this call until the original lease ends.
/// A receipt contains neither the input nor the output. It never grants a new lease.
@MainActor
enum MacResultDelivery {
    enum Payload {
        case answer([String: Any])
        case image(String)
    }

    enum Outcome { case delivered, unconfirmed, stopped }

    static func deliver(
        _ payload: Payload, id: String, expires: Date, current: () -> Bool,
        send: (String, [String: Any]) async throws -> [String: Any],
        wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async -> Outcome {
        let operation: String
        let fields: [String: Any]
        switch payload {
        case .answer(let result):
            operation = "answer"
            fields = ["id": id, "result": result]
        case .image(let data):
            operation = "image"
            fields = ["id": id, "data": data]
        }

        func stopped() -> Bool { Task.isCancelled || !current() }
        guard !stopped() else { return .stopped }
        guard expires > Date() else { return .unconfirmed }
        do {
            let reply = try await send(operation, fields)
            return reply["accepted"] as? Bool == true ? .delivered : .unconfirmed
        } catch {
            guard transient(error) else { return .unconfirmed }
        }

        // The original answer may be in flight, already consumed or missing. Only an
        // authenticated "waiting" for the same ID allows one more upload. An older gateway
        // without receipt support, a closed lease or loss of the account ends recovery.
        var resent = false
        for delay in [250, 800, 2_000, 4_000, 6_000] {
            guard !stopped() else { return .stopped }
            guard expires.timeIntervalSinceNow > Double(delay) / 1_000 else { return .unconfirmed }
            do { try await wait(.milliseconds(delay)) } catch { return .stopped }
            guard !stopped() else { return .stopped }
            guard expires > Date() else { return .unconfirmed }

            do {
                let reply = try await send("receipt", ["id": id])
                guard !stopped() else { return .stopped }
                switch reply["state"] as? String {
                case "received": return .delivered
                case "waiting":
                    guard !resent, expires > Date() else { return .unconfirmed }
                    resent = true
                    let response = try await send(operation, fields)
                    if response["accepted"] as? Bool == true { return .delivered }
                // The first answer may have won the race. Check only the receipt now.
                default: return .unconfirmed
                }
            } catch {
                guard transient(error) else { return .unconfirmed }
            }
        }
        return .unconfirmed
    }

    private static func transient(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == "MacWork.HTTP" {
            return [0, 408, 429, 500, 502, 503, 504].contains(error.code)
        }
        guard error.domain == NSURLErrorDomain else { return false }
        return [
            NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet,
            NSURLErrorCannotConnectToHost,
        ].contains(error.code)
    }
}
