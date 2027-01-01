import HermesKit
import SwiftUI

/// How the WhatsApp Bot's private replies are doing: counts and times, never a message. It only
/// reads: nothing here sends, resends or turns replies on. A page of the Bot's profile; its chat's
/// menu opens the same in a sheet (`WhatsAppStatusSheet`).
struct WhatsAppStatusView: View {
    let desk: WhatsAppDesk
    /// The Mac panel's page title, above the page.
    var top: AnyView? = nil

    var body: some View {
        ProfileForm(top: top) { WhatsAppStatusSections(desk: desk) }
            .readsWhatsAppStatus(desk)
    }
}

struct WhatsAppStatusSheet: View {
    let desk: WhatsAppDesk
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetForm(title: Text("WhatsApp Status"), action: SheetAction(title: "Done") { dismiss() }) {
            Form { WhatsAppStatusSections(desk: desk) }
                .readsWhatsAppStatus(desk)
        }
    }
}

extension View {
    fileprivate func readsWhatsAppStatus(_ desk: WhatsAppDesk) -> some View {
        modifier(ReadsWhatsAppStatus(desk: desk))
    }
}

/// Reads once on opening and on a pull down. After a dropped link it waits to be asked, so a poor
/// network can't use up the plugin's few reads a minute.
private struct ReadsWhatsAppStatus: ViewModifier {
    let desk: WhatsAppDesk
    @State private var hasRead = false
    @Environment(\.gatewayOnline) private var isOnline

    func body(content: Content) -> some View {
        content
            .refreshable { if isOnline { await desk.refresh() } }
            .task(id: isOnline) {
                guard isOnline, !hasRead else { return }
                hasRead = true
                await desk.refresh()
            }
            .onDisappear {
                hasRead = false
                desk.clear()
            }
    }
}

private struct WhatsAppStatusSections: View {
    let desk: WhatsAppDesk
    /// The link has been down long enough to say so.
    @State private var linkNote: LinkNote?
    @Environment(\.gatewayOnline) private var isOnline
    @Environment(\.linkStatus) private var linkStatus

    var body: some View {
        if let reading = desk.reading {
            setup(reading)
            confirmations(reading.status.confirmations, checkedAt: reading.status.checkedAt)
            queue(reading.status.queue, checkedAt: reading.status.checkedAt)
            outcomes(reading.status.outcomes)
        } else {
            Section {
                if let failure = desk.failure, !desk.isReading {
                    ProfileFailure(message: failure) { await desk.refresh() }
                        .disabled(!isOnline)
                } else if linkNote != nil {
                    Text("The gateway is offline. The status shows once it's back.")
                        .foregroundStyle(Theme.secondaryInk)
                } else {
                    ProfileLoading().accessibilityLabel(Text("Reading the status…"))
                }
            } header: {
                // On the header: on the section it would run for each row.
                ProfileSectionHeader("Status").delayedLinkNote(linkStatus.note(), into: $linkNote)
            }
        }
    }

    private func setup(_ reading: WhatsAppDesk.Reading) -> some View {
        let status = reading.status
        return Section {
            if let note = status.setupNote { Text(note).foregroundStyle(Theme.ink) }
            if let reception = status.reception {
                row("WhatsApp sender", Self.name(of: reception.sender))
                row("Replies to you", Self.name(of: reception.owner))
            }
            row("Reply model", status.hasAssistant ? String(localized: "Set up") : String(localized: "Not set up"))
            row("Reply worker", Self.name(of: status.worker))
            // Without its bridge the worker already says Not set up.
            if !status.hasOwnerBridge, status.worker != .notConfigured {
                row("Private chat", String(localized: "Not set up"))
            }
        } header: {
            ProfileSectionHeader("Checked \(Self.time(status.checkedAt))") {
                if desk.isReading {
                    ProgressView().controlSize(.small).accessibilityLabel(Text("Reading the status…"))
                } else {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await desk.refresh() } }
                        .disabled(!isOnline)
                }
            }
            .delayedLinkNote(linkStatus.note(), into: $linkNote)
        } footer: {
            VStack(alignment: .leading, spacing: 0) {
                TimelineView(.periodic(from: reading.at, by: 60)) { _ in
                    if let note = reading.ageNote(at: .now, isOffline: linkNote != nil) {
                        Text(note)
                            .foregroundStyle(Theme.needsYouInk)
                            .padding(.bottom, 6)
                    }
                }
                Text(
                    "On means it's set up. Ready covers only the worker that writes the replies. Neither shows whether WhatsApp or the linked number is online."
                )
            }
        }
    }

    private func confirmations(_ confirmations: WhatsAppStatus.Confirmations, checkedAt: Date) -> some View {
        Section {
            switch confirmations {
            case .notReported:
                Text("This plugin version doesn't count these. Update the plugin to see them.")
                    .foregroundStyle(Theme.secondaryInk)
            case .unreadable: unread
            case .read(let unconfirmed):
                counts(unconfirmed.shownCounts, none: "Nothing waiting for confirmation")
                if unconfirmed.total > 0 {
                    row(
                        "Oldest",
                        unconfirmed.oldest.map { Self.age(of: $0, at: checkedAt) } ?? String(localized: "Unknown"))
                }
            }
        } header: {
            ProfileSectionHeader("Waiting for Confirmation, Any Age")
        } footer: {
            if case .read(let unconfirmed) = confirmations, unconfirmed.total > 0 {
                Text(
                    "These replies may already have gone out. Don't resend. Check the chat in WhatsApp."
                )
            }
        }
    }

    @ViewBuilder private func queue(_ queue: WhatsAppStatus.Queue?, checkedAt: Date) -> some View {
        Section {
            if let queue {
                counts(queue.shownCounts, none: "Nothing waiting")
                if let oldest = queue.oldestReceived {
                    row("Oldest received", Self.age(of: oldest, at: checkedAt))
                }
            } else {
                unread
            }
        } header: {
            ProfileSectionHeader("In the Queue Now")
        } footer: {
            if let queue, queue.fenced > 0 {
                Text(
                    "\(queue.fenced) of \(queue.total) had already started sending. If interrupted, that isn't repeated."
                )
            }
        }
    }

    @ViewBuilder private func outcomes(_ outcomes: WhatsAppStatus.Outcomes?) -> some View {
        let rows = outcomes?.shownCounts ?? []
        Section {
            if let outcomes {
                counts(rows, none: "No status changes")
                if let last = outcomes.lastChange { row("Last change", Self.time(last)) }
            } else {
                unread
            }
        } header: {
            ProfileSectionHeader("Status Changed in the Last 24 Hours")
        } footer: {
            if let outcomes, !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if outcomes.unknown > 0 {
                        Text("Unknown may have gone out. Don't resend. Check the chat in WhatsApp.")
                            .foregroundStyle(Theme.ink)
                    }
                    if outcomes.sent > 0 { Text("Sent includes reactions, and doesn't confirm delivery.") }
                    Text("A reply can be in more than one of these lists, so don't add them up.")
                }
            }
        }
    }

    private var unread: some View {
        Text("Couldn't be read this time. Refresh to try again.").foregroundStyle(Theme.secondaryInk)
    }

    @ViewBuilder private func counts(_ rows: [WhatsAppCount], none: LocalizedStringKey) -> some View {
        if rows.isEmpty { Text(none).foregroundStyle(Theme.secondaryInk) }
        ForEach(rows) { row(LocalizedStringKey($0.name), $0.count.formatted()) }
    }

    /// The form moves the value under its name at accessibility sizes.
    private func row(_ name: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(name) {
            Text(verbatim: value).monospacedDigit().foregroundStyle(Theme.secondaryInk)
        }
    }
}

/// One count and its name.
struct WhatsAppCount: Identifiable, Equatable {
    let name: String
    let count: Int
    var id: String { name }

    /// Only what's there: a row of 0s says nothing.
    fileprivate static func shown(_ rows: [(String, Int)]) -> [Self] {
        rows.filter { $0.1 > 0 }.map { Self(name: $0.0, count: $0.1) }
    }
}

extension WhatsAppStatus {
    /// What stops replies, or else what isn't known. Nothing when every check is on.
    var setupNote: String? {
        var reasons: [String] = []
        if reception?.sender == .off {
            reasons.append(String(localized: "Harkbook has no active default WuAPI sender."))
        }
        if reception?.owner == .off { reasons.append(String(localized: "Replies to you are turned off.")) }
        if !hasAssistant { reasons.append(String(localized: "The reply model isn't set up.")) }
        if !reasons.isEmpty {
            reasons.insert(String(localized: "The assistant can't reply to you."), at: 0)
            if worker == .ready { reasons.append(String(localized: "The worker itself is ready.")) }
            return reasons.joined(separator: " ")
        }
        guard let reception else {
            return String(
                localized:
                    "This plugin version doesn't say whether the sender and replies to you are on. Update the plugin to see them."
            )
        }
        guard reception.sender == .unreadable || reception.owner == .unreadable else { return nil }
        return String(localized: "Some of this couldn't be read, so replies may be off. Refresh to check again.")
    }
}

extension WhatsAppDesk.Reading {
    /// Why this may no longer be so. Offline comes first, as Refresh can't help yet.
    func ageNote(at now: Date, isOffline: Bool) -> String? {
        if isOffline { return String(localized: "The gateway is offline. This is from the last check.") }
        return isOld(at: now) ? String(localized: "These numbers are old. Refresh for new ones.") : nil
    }
}

extension WhatsAppStatus.Unconfirmed {
    var shownCounts: [WhatsAppCount] {
        WhatsAppCount.shown([
            (String(localized: "Not confirmed"), total), (String(localized: "Without a time"), undated),
        ])
    }
}

extension WhatsAppStatus.Queue {
    /// Without `fenced`, which the others already count.
    var shownCounts: [WhatsAppCount] {
        WhatsAppCount.shown([
            (String(localized: "Waiting"), waiting), (String(localized: "In progress"), running),
            (String(localized: "Waiting to try again"), retryWait), (String(localized: "Interrupted"), leaseExpired),
        ])
    }
}

extension WhatsAppStatus.Outcomes {
    var shownCounts: [WhatsAppCount] {
        WhatsAppCount.shown([
            (String(localized: "Sent"), sent), (String(localized: "Failed"), failed),
            (String(localized: "Unknown"), unknown), (String(localized: "Queued"), queued),
            (String(localized: "Processing"), processing),
        ])
    }
}

extension WhatsAppStatusSections {
    fileprivate static func name(of worker: WhatsAppStatus.Worker) -> String {
        switch worker {
        case .ready: String(localized: "Ready")
        case .unreachable: String(localized: "Not responding")
        case .unexpected: String(localized: "Unexpected answer")
        case .notConfigured: String(localized: "Not set up")
        }
    }

    fileprivate static func name(of setting: WhatsAppStatus.Switch) -> String {
        switch setting {
        case .on: String(localized: "On")
        case .off: String(localized: "Off")
        case .unreadable: String(localized: "Couldn't be read")
        }
    }

    fileprivate static func time(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// As it was when the gateway checked, by the gateway's own clock.
    fileprivate static func age(of date: Date, at checked: Date) -> String {
        RelativeDateTimeFormatter().localizedString(for: min(date, checked), relativeTo: checked)
    }
}
