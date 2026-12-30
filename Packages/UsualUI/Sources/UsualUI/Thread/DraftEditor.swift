import HermesKit
import SwiftUI

#if os(macOS)
    import AppKit
#endif

/// The larger editor for a long draft. It edits the message box's own text, selection,
/// attachments and dictation: nothing is copied, and closing leaves the draft in the box.
struct DraftEditor: View {
    @Binding var text: String
    @Binding var selection: TextSelection?
    var attaching: AttachmentSending?
    var voiceNotes: VoiceNoteRecorder?
    var videos: PreparingVideos?
    var dictation: Dictation
    /// iPhone: why Send is off, under the draft.
    var sendWait: String?
    var talk: MicButton.Talk?
    var talking: Bool
    var inCall: Bool
    var dictationBar: Bool
    var isRunning: Bool
    var canSubmit: Bool
    var queue: ((String) -> Void)?
    var hasAttachments: Bool
    var startDictation: () -> Void
    var send: () -> Void
    var queueSend: () -> Void
    var close: () -> Void
    var attach: () -> AnyView

    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chatContact) private var contact
    private var accent: Color { contact?.accent ?? Theme.primary }

    var body: some View {
        #if os(iOS)
            phone
        #else
            mac
        #endif
    }

    #if os(iOS)
        /// A whole page for a long draft, under a line with the way back and what sends it.
        private var phone: some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Button(action: close) {
                        Image(systemName: "chevron.down")
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(Theme.ink)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.clickable)
                    .accessibilityLabel(Text("Close"))
                    .accessibilityHint(Text("Your draft stays in the message box"))
                    Spacer()
                    if queue != nil, isRunning {
                        Button(action: queueSend) {
                            Text("Queue")
                                .scaledFont(size: 16, weight: .semibold)
                                .foregroundStyle(canSubmit ? Theme.ink : Theme.secondaryInk)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.clickable)
                        .accessibilityHint(Text("Sends when this reply ends"))
                        .disabled(!canSubmit)
                    }
                    Button(action: send) {
                        ComposerGlyph(systemImage: "arrow.up", scale: 12, weight: .bold, prominent: true)
                    }
                    .composerGlass(prominent: true)
                    .accessibilityLabel(Text("Send"))
                    .disabled(!canSubmit)
                }
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .padding(.top, 16)
                chips.padding(.horizontal, 12)
                TextEditor(text: $text, selection: $selection)
                    .textInputTint()
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.visible)
                    .chatFont(size: 19)
                    .lineSpacing(4)
                    .foregroundStyle(Theme.ink)
                    .naturalTextDirection()
                    .focused($focused)
                    .background(PhoneEditorScrollFlash().accessibilityHidden(true))
                    // The text view's own 5 pt makes it the page's 20.
                    .padding(.horizontal, 15)
                if !text.isEmpty { PhoneSendWait(reason: sendWait).padding(.horizontal, 8) }
                HStack {
                    attach()
                    Spacer()
                    mic
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .environment(\.composerButtonSize, PhoneComposerMetrics.key)
            .presentationBackground(Theme.pane)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .onAppear { focused = true }
        }
    #endif

    #if os(macOS)
        private var mac: some View {
            VStack(spacing: 0) {
                HStack {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .zoomedFont(size: 12, weight: .bold)
                            .foregroundStyle(Theme.secondaryInk)
                            .zoomedFrame(width: 30, height: 30)
                    }
                    .buttonStyle(.clickable)
                    .accessibilityLabel(Text("Close"))
                    .tip("Close", hint: false)
                    .testFrame("editorClose")
                    Spacer()
                    if queue != nil, isRunning {
                        Button(action: queueSend) {
                            Image(systemName: "text.line.last.and.arrowtriangle.forward")
                                .zoomedFrame(width: 30, height: 30)
                        }
                        .buttonStyle(.clickable)
                        .accessibilityLabel(Text("Queue"))
                        .disabled(!canSubmit)
                        .testFrame("editorQueue")
                    }
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .zoomedFont(size: 12, weight: .bold)
                            .foregroundStyle(.white)
                            .zoomedFrame(width: 30, height: 30)
                            .background(accent, in: Circle())
                    }
                    .buttonStyle(.clickable)
                    .accessibilityLabel(Text("Send"))
                    .disabled(!canSubmit)
                    .testFrame("editorSend")
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                chips
                    .padding(.horizontal, 16)
                DraftEditorText(text: $text, selection: $selection, close: close)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                HStack {
                    attach()
                    Spacer()
                    Text("Esc closes · ⌘Return sends")
                        .zoomedFont(size: 11)
                        .foregroundStyle(Theme.secondaryInk)
                    Spacer()
                    mic
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
            .frame(width: 640, height: 448)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.boxEdge, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
            .onKeyPress(.escape) {
                close()
                return .handled
            }
            .onKeyPress(.return, phases: .down) { press in
                if press.modifiers.contains(.command) {
                    if press.modifiers.contains(.option), queue != nil, isRunning {
                        queueSend()
                    } else {
                        send()
                    }
                    return .handled
                }
                return .ignored
            }
        }
    #endif

    @ViewBuilder private var chips: some View {
        if let attaching, !attaching.attachments.isEmpty {
            AttachmentChips(
                attachments: attaching.$attachments, voiceNotes: voiceNotes, videos: videos, putBack: nil)
        }
    }

    @ViewBuilder private var mic: some View {
        if !inCall {
            MicButton(
                dictation: dictation, talk: talk, talking: talking, start: startDictation
            )
        }
    }
}

#if os(macOS)
    /// Covers the chat with the Mac editor panel. The box behind is hidden by the caller.
    struct DraftEditorMacCover: View {
        var editor: DraftEditor
        var close: () -> Void
        @State private var escapeMonitor: Any?
        @State private var mouseMonitor: Any?
        @State private var caretWatch: Timer?

        var body: some View {
            GeometryReader { geo in
                // Under the header, centred in what is left: in a 640 pt window that is about y 123.
                let top = ThreadPane.headerHeight
                let y = top + max((geo.size.height - top - 448) / 2, 0)
                ZStack(alignment: .top) {
                    // The dim is the panel's scrim, `CommandPalette`'s `Color.black.opacity(0.4)`.
                    // This clear layer takes the click that closes the editor.
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture(perform: close)
                    editor
                        .padding(.top, y)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .ignoresSafeArea()
            .onAppear {
                // The panel's text view keeps Esc, so the cover closes on it itself.
                escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 53 else { return event }
                    close()
                    return nil
                }
                // The editor's caret lives in the field editor. A click on Close or the scrim
                // moves focus first, so keep the last range while the panel is key.
                DraftEditorCaret.remember()
                mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    DraftEditorCaret.remember()
                    return event
                }
                caretWatch = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                    Task { @MainActor in DraftEditorCaret.remember() }
                }
            }
            .onDisappear {
                if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
                if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
                caretWatch?.invalidate()
                escapeMonitor = nil
                mouseMonitor = nil
                caretWatch = nil
            }
        }
    }

    /// The editor's caret, kept across the click that closes it.
    @MainActor enum DraftEditorCaret {
        static var last: NSRange?

        static func remember() {
            // SwiftUI's TextEditor edits through the window's field editor, not a plain text view.
            guard let panel = NSApp.keyWindow as? NSPanel,
                let editor = panel.firstResponder as? NSTextView, editor.isFieldEditor
            else { return }
            last = editor.selectedRange()
        }
    }
#endif
