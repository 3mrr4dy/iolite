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
            item.failure = AppModel.describe(error)
        }
        // One write changes the copy on disk from in-flight to held.
        pendingDirect.removeAll { $0.id == item.id }
        sentDirectly.remove(item.id)
        queue.insert(item, at: 0)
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
