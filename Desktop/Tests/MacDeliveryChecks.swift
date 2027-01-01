import Foundation

/// The transport has no callback that can run a Mac action. It only sees its completed result.
@main @MainActor
enum MacDeliveryChecks {
    typealias Delivery = MacResultDelivery
    static let job = String(repeating: "7", count: 32)

    enum Step {
        case answerLost, imageLost, stored, declined, waiting, received, closed, unavailable, unauthorized
    }

    static func main() async {
        await check([.stored], .delivered, ["answer"])
        await check([.answerLost, .received], .delivered, ["answer", "receipt"])
        await check([.answerLost, .waiting, .stored], .delivered, ["answer", "receipt", "answer"])
        await check(
            [.imageLost, .unavailable, .waiting, .stored], .delivered,
            ["image", "receipt", "receipt", "image"], image: true)
        await check([.imageLost, .received], .delivered, ["image", "receipt"], image: true)
        await check([.declined], .unconfirmed, ["answer"])
        await check([.unauthorized], .unconfirmed, ["answer"])
        await check([.answerLost, .closed], .unconfirmed, ["answer", "receipt"])
        await check([.answerLost, .unauthorized], .unconfirmed, ["answer", "receipt"])
        await check([.answerLost, .waiting], .stopped, ["answer", "receipt"], moveAfter: 2)
        await check([.imageLost], .stopped, ["image"], image: true, moveAfter: 1)
        await check(
            [.answerLost, .waiting, .declined, .received], .delivered,
            ["answer", "receipt", "answer", "receipt"])
        await check(
            [.answerLost, .waiting, .answerLost, .received], .delivered,
            ["answer", "receipt", "answer", "receipt"])
        await check(
            [.answerLost, .waiting, .answerLost, .waiting], .unconfirmed,
            ["answer", "receipt", "answer", "receipt"])
        await check([], .stopped, [], moveAfter: 0)
        await check([], .unconfirmed, [], expired: true)
        let outage = await Delivery.deliver(
            .answer(["ok": false, "error": "cancelled"]), id: job, expires: .distantFuture,
            current: { true }, send: { _, _ in throw URLError(.timedOut) }, wait: { _ in })
        precondition(outage == .unconfirmed)
        print("PASS result delivery, lost replies, delayed acceptance, images, refusal, expiry and route changes")
    }

    static func check(
        _ steps: [Step], _ expected: Delivery.Outcome, _ operations: [String],
        image: Bool = false, moveAfter: Int? = nil, expired: Bool = false
    ) async {
        var history = [String]()
        var waits = 0
        let outcome = await Delivery.deliver(
            image ? .image("test-pixels") : .answer(["ok": true, "output": "already executed"]),
            id: job, expires: expired ? .distantPast : .distantFuture,
            current: { history.count != moveAfter },
            send: { operation, body in
                precondition(body["id"] as? String == job && steps.indices.contains(history.count))
                switch operation {
                case "receipt":
                    precondition(body.count == 1)
                case "image":
                    precondition(image && body.count == 2 && body["data"] as? String == "test-pixels")
                case "answer":
                    let result = body["result"] as? [String: Any]
                    precondition(!image && body.count == 2 && result?["output"] as? String == "already executed")
                default:
                    preconditionFailure("Unexpected operation")
                }
                let next = steps[history.count]
                history.append(operation)
                switch next {
                case .answerLost: throw NSError(domain: "MacWork.HTTP", code: 0)
                case .imageLost: throw URLError(.networkConnectionLost)
                case .stored: return ["accepted": true]
                case .declined: return ["accepted": false]
                case .waiting: return ["state": "waiting"]
                case .received: return ["state": "received"]
                case .closed: return ["state": "closed"]
                case .unavailable: throw NSError(domain: "MacWork.HTTP", code: 503)
                case .unauthorized: throw NSError(domain: "MacWork.HTTP", code: 401)
                }
            }, wait: { _ in waits += 1 })
        precondition(outcome == expected && history == operations && waits < 8, "Delivery mismatch: \(history)")
    }
}
