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
            worker(reading)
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

    private func worker(_ reading: WhatsAppDesk.Reading) -> some View {
        let status = reading.status
        return Section {
            row("Reply worker", Self.name(of: status.worker))
            if !status.hasAssistant { row("Reply model", String(localized: "Not set up")) }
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
        } footer: {
            VStack(alignment: .leading, spacing: 0) {
                TimelineView(.periodic(from: reading.at, by: 60)) { _ in
                    if reading.isOld(at: .now) {
                        Text("These numbers are old. Refresh for new ones.")
                            .foregroundStyle(Theme.needsYouInk)
                            .padding(.bottom, 6)
                    }
                }
                Text("The worker writes the replies. Ready doesn't mean WhatsApp itself is online.")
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
                counts(rows, none: "No private replies")
                if let last = outcomes.lastChange { row("Last change", Self.time(last)) }
            } else {
                unread
            }
        } header: {
            ProfileSectionHeader("Updated in the Last 24 Hours")
        } footer: {
            if let outcomes, !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if outcomes.unknown > 0 {
                        Text("Unknown may have gone out. Don't resend; check the chat in WhatsApp.")
                            .foregroundStyle(Theme.ink)
                    }
                    if outcomes.sent > 0 { Text("Sent includes reactions, and doesn't confirm delivery.") }
                    Text("A reply can be here and in the queue, so don't add the two.")
                }
            }
        }
    }

    private var unread: some View {
        Text("Couldn't be read this time.").foregroundStyle(Theme.secondaryInk)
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

    fileprivate static func time(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// As it was when the gateway checked, by the gateway's own clock.
    fileprivate static func age(of date: Date, at checked: Date) -> String {
        RelativeDateTimeFormatter().localizedString(for: min(date, checked), relativeTo: checked)
    }
}
