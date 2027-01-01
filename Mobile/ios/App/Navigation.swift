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

    /// On the open internet a new code is the only way back in.
    private var onlyCodes: Bool { state.service.server.takesOnlyCodes() }

    private var canSubmit: Bool {
        !state.connecting && !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private func submit() {
        guard canSubmit else { return }
        focused = nil
        state.connect(user: user.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        password = ""
    }

    var body: some View {
        NavigationStack {
            Form {
                if SetupController.canScan {
                    Section {
                        Button {
                            focused = nil
                            state.scanCode?()
                        } label: {
                            HStack {
                                Spacer()
                                Label("Scan Code", systemImage: "qrcode.viewfinder").bold()
                                Spacer()
                            }
                        }.disabled(state.connecting)
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(
                                "In iolite on Mac or the web, open Settings → General → Connect Phone by QR. No password needed."
                            )
                            if onlyCodes, let problem = state.problem { Text(problem).foregroundStyle(.red) }
                        }
                    }
                } else if onlyCodes {
                    Text("This server signs phones in with a code, and this phone can’t scan one.")
                }
                if !onlyCodes { passwordSections }
            }
            .navigationTitle("Sign in to Hermes")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Server", systemImage: "server.rack") { state.changeServer?() }
                }
            }
        }
    }

    @ViewBuilder private var passwordSections: some View {
        Section {
            TextField("Username", text: $user)
                .textContentType(.username).textInputAutocapitalization(.never)
                .autocorrectionDisabled().focused($focused, equals: .user)
                .submitLabel(.next).onSubmit { focused = .password }
            SecureField("Password", text: $password)
                .textContentType(.password).focused($focused, equals: .password)
                .submitLabel(.go).onSubmit(submit)
        } header: {
            Text(state.service.server.origin).textCase(nil)
        } footer: {
            if let problem = state.problem { Text(problem).foregroundStyle(.red) }
        }
        Section {
            Button(action: submit) {
                HStack {
                    Spacer(); if state.connecting { ProgressView() } else { Text("Sign In").bold() }; Spacer()
                }
            }.disabled(!canSubmit)
        }
    }
}
