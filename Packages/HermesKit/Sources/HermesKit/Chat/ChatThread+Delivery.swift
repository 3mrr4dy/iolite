import Foundation

extension QueuedMessage {
    /// An enqueue can be cut off between writing the request and getting its admission ID.
    /// Keep it just like a direct send until the gateway takes custody of the queued turn.
    var keptForDelivery: QueuedMessage? {
        if outbox != nil { return self }
        guard !isFromWidget, isSending, submittedTo != nil else { return nil }
        var copy = self
        copy.missingReceipt = true
        copy.outbox = .failed
        return copy
    }
}

extension ChatThread {
    /// Persist before dispatch, not after the socket fails. A quit between those points
    /// leaves a message that needs confirmation, never an instruction to send it again.
    func trackSend(
        _ text: String, sessionID: String, files: [AttachmentRef] = [], originals: [Attachment] = [],
        spoken: Bool = false
    ) -> QueuedMessage {
        var item = QueuedMessage(
            id: UUID().uuidString, text: text, files: files, originals: originals, outbox: .failed)
        item.submittedTo = queuesOnGateway ? sessionID : nil
        item.voiceTurn = spoken ? true : nil
        item.missingReceipt = true
        pendingDirect.append(item)
        outboxChanged?(pendingDirect + queue.compactMap(\.keptForDelivery))
        return item
    }

    func sendTracked(_ item: QueuedMessage, sessionID: String, channel: JSONRPCChannel) async {
        guard pendingDirect.contains(where: { $0.id == item.id }) else { return }
        guard liveSessionID == sessionID else {
            holdSend(item, error: GatewayError.disconnected)
            return
        }
        var fields: [String: JSONValue] = [:]
        if queuesOnGateway {
            fields = item.submitParams
            fields["submission_id"] = .string(item.id)
        } else if item.voiceTurn == true {
            fields["voice_turn"] = true
        }
        await submit(
            Self.message(item.text, with: item.files), sessionID: sessionID, channel: channel,
            extra: fields, tracked: item)
    }

    func forgetPending(_ id: String) {
        guard let index = pendingDirect.firstIndex(where: { $0.id == id }) else { return }
        pendingDirect.remove(at: index)
        outboxChanged?(pendingDirect + queue.compactMap(\.keptForDelivery))
    }

    func holdSend(_ sent: QueuedMessage, error: any Error) {
        var item = sent
        if case .rpc = error as? GatewayError {
            item.missingReceipt = nil
            item.unsure = false
            item.failure = AppModel.describe(error)
        }
        // One write changes the copy on disk from in-flight to held.
        pendingDirect.removeAll { $0.id == item.id }
        sentDirectly.remove(item.id)
        queue.insert(item, at: 0)
    }

    /// It was for a chat this one replaced, or for a gateway with receipts this one hasn't.
    func isElsewhere(_ item: QueuedMessage) -> Bool {
        guard let sessionID = liveSessionID else { return false }
        return !queuesOnGateway || item.submittedTo.map { $0 != sessionID } ?? false
    }

    /// Takes back one the gateway may have: it's cancelled there by the ID it went under, which
    /// also stops a submission still on its way. Until the gateway says so it stays here, as
    /// unconfirmed, and only then can it go back in the box. One in the outbox stops waiting to go
    /// by itself. `nil` when it ran, or that isn't known. `keeps`: you still want it.
    func withdraw(_ item: QueuedMessage, keeps: Bool) async -> QueuedMessage? {
        guard !takenBack.contains(item.id), let index = queue.firstIndex(where: { $0.id == item.id }) else {
            return nil
        }
        if item.outbox != nil || isElsewhere(item) {
            queue[index].isHeld = false
            queue[index].outbox = .failed
            queue[index].missingReceipt = true
        }
        if isElsewhere(item) { return nil }
        guard let sessionID = liveSessionID, let channel = channel() else {
            state.addNotice(
                String(
                    localized:
                        "Hermes may already have this message. Connect to take it back."))
            return nil
        }
        takenBack.insert(item.id)
        cancelsUnderWay += 1
        defer { cancelsUnderWay -= 1 }
        do {
            let receipt = try await channel.call(
                "prompt.cancel", params: ["session_id": .string(sessionID), "input_id": .string(item.id)])
            let outcome = receipt["outcome"]?.stringValue
            guard receipt["status"] == "started" || (receipt["status"] == "terminal" && outcome != nil) else {
                throw GatewayError.invalidResponse
            }
            queue.removeAll { $0.id == item.id }
            if receipt["status"] == "terminal", outcome == "cancelled" {
                return keeps ? kept(item, of: sessionID) : item.renewed()
            }
            state.addNotice(
                String(localized: "Hermes already had that message. Check the chat before sending it again."))
        } catch {
            takenBack.remove(item.id)
            state.addNotice(String(localized: "Couldn't take your queued message back: \(AppModel.describe(error))"))
        }
        return nil
    }

    /// One the gateway cancelled, to go again or back in the box. If the chat went while it was
    /// asked, another may take its place: then it's held here as the old chat's, and `nil`.
    func kept(_ item: QueuedMessage, of sessionID: String) -> QueuedMessage? {
        var item = item.renewed()
        if liveSessionID == sessionID, !isReplaced { return item }
        item.submittedTo = sessionID
        item.isHeld = true
        item.outbox = nil
        queue.append(item)
        return nil
    }

    /// A matching user row or admission is conclusive. Text alone never is.
    func confirmDeliveries(_ ids: Set<String>, in session: String) {
        guard !ids.isEmpty else { return }
        func acknowledged(_ item: QueuedMessage) -> Bool {
            item.submittedTo == session && ids.contains(item.id)
        }
        let before = pendingDirect.count
        pendingDirect.removeAll { acknowledged($0) }
        if queue.contains(where: { $0.outbox == .failed && acknowledged($0) }) {
            queue.removeAll { $0.outbox == .failed && acknowledged($0) }
        } else if before != pendingDirect.count {
            outboxChanged?(pendingDirect + queue.compactMap(\.keptForDelivery))
        }
    }
}
