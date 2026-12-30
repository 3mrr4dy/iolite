import AuthenticationServices
import HermesKit
import SwiftUI

/// The system authentication session is only for an external sign-in opened
/// explicitly in Settings. Conversations are entirely SwiftUI.
@MainActor
final class SignInSheet: NSObject, SignInPresenter, ASWebAuthenticationPresentationContextProviding {
    private var sheet: ASWebAuthenticationSession?

    func present(_ url: URL, onCancel: @escaping @MainActor () -> Void) {
        guard url.scheme == "https" else { onCancel(); return }
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme("usualbot-unused")) { _, error in
            if error != nil { Task { @MainActor in onCancel() } }
        }
        session.presentationContextProvider = self
        sheet = session
        if !session.start() { onCancel() }
    }

    func dismiss() {
        sheet?.cancel()
        sheet = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.compactMap(\.keyWindow).first ?? UIWindow(windowScene: scenes[0])
        }
    }
}

struct PhoneLogin: View {
    let state: PhoneState
    @State private var user = ""
    @State private var password = ""
    @FocusState private var focused: Field?
    private enum Field { case user, password }

    private var canSubmit: Bool {
        !state.connecting && !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private func submit() {
        guard canSubmit else { return }
        focused = nil
        state.connect(user: user.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        password = ""
    }

    private func credential(_ title: LocalizedStringKey, field: Field, @ViewBuilder input: () -> some View) -> some View
    {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(focused == field ? Color(uiColor: PhonePalette.accent) : .secondary)
                .accessibilityHidden(true)
            input().accessibilityLabel(Text(title))
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .onTapGesture { focused = field }
    }

    var body: some View {
        PhoneAccessPage(state: state, title: "Sign in to Hermes") {
            VStack(spacing: 0) {
                credential("Username", field: .user) {
                    TextField("Username", text: $user, prompt: Text(verbatim: ""))
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled().focused($focused, equals: .user)
                        .submitLabel(.next).onSubmit { focused = .password }
                }
                Divider()
                credential("Password", field: .password) {
                    SecureField("Password", text: $password, prompt: Text(verbatim: ""))
                        .textContentType(.password).focused($focused, equals: .password)
                        .submitLabel(.go).onSubmit(submit)
                }
            }
            .padding(.horizontal, 16)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(focused == nil ? Color.clear : Color(uiColor: PhonePalette.accent), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
            .disabled(state.connecting)
            if let problem = state.problem {
                Text(verbatim: problem).foregroundStyle(.red)
            }
            PhoneContinue(title: "Sign In", working: state.connecting, action: submit)
                .disabled(!canSubmit)
        }
        .onChange(of: state.failures) { _, _ in
            if !state.connecting && state.needsSignIn { focused = .password }
        }
        .onDisappear { password = "" }
    }
}

/// Keep the destination visible and editable throughout sign-in and recovery.
struct PhoneAccessPage<Content: View>: View {
    let state: PhoneState
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    @Environment(\.verticalSizeClass) private var vertical

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if vertical != .compact {
                    Image("IoLaunch").resizable().frame(width: 76, height: 76)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Button {
                        state.changeServer?()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "lock")
                            Text(verbatim: state.service.server.origin)
                                .multilineTextAlignment(.leading)
                                .environment(\.layoutDirection, .leftToRight)
                            Image(systemName: "pencil")
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .disabled(state.needsSignIn && state.connecting)
                    .accessibilityHint("Change server address")
                }
                content
            }
            .frame(maxWidth: 440, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 30)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .defaultScrollAnchor(.center, for: .alignment)
        .tint(Color(uiColor: PhonePalette.accent))
        .onChange(of: state.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
    }
}

struct PhoneContinue: View {
    let title: LocalizedStringKey
    let working: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if working { ProgressView().tint(Color(uiColor: PhonePalette.ink)) }
                Text(working ? "Connecting…" : title).font(.headline)
                if !working { Image(systemName: "arrow.forward").accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(enabled || working ? Color(uiColor: PhonePalette.ink) : Color.secondary)
            .background(
                Color(uiColor: enabled || working ? PhonePalette.lilac : .secondarySystemBackground),
                in: .rect(cornerRadius: 16)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PhoneContinueStyle())
        .disabled(working)
    }
}

private struct PhoneContinueStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.68 : 1)
    }
}
