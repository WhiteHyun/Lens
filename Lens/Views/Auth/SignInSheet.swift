import ButtonsUI
import DesignTokens
import SwiftUI

nonisolated enum SignInReason {
  case invite
  case settings
  case share

  var message: LocalizedStringResource {
    switch self {
    case .invite: "Sign in to see the invitation and join the team."
    case .settings: "Only Team Spaces need an account. Everything else works without one."
    case .share: "Team Spaces need an account. Your own Spaces work without one."
    }
  }
}

struct SignInSheet: View {
  let reason: SignInReason
  let signedIn: () -> Void

  private enum Page: Hashable { case ways, email, code }

  private enum Repair { case signOut, session, account }

  @Environment(AuthSessionStore.self) private var session
  @Environment(AccountStore.self) private var account
  @Environment(\.dismiss) private var dismiss
  @State private var page: Page = .ways
  @State private var email = ""
  @State private var code = ""
  @State private var issue: String?
  @State private var work: Task<Void, Never>?
  @FocusState private var focus: Page?

  init(reason: SignInReason, signedIn: @escaping () -> Void = {
  }) {
    self.reason = reason
    self.signedIn = signedIn
  }

  private var repair: Repair? {
    if session.hasPendingSignOutCleanup {
      .signOut
    } else if session.hasPersistedSessionForRecovery {
      .session
    } else if session.state.isAuthenticated {
      .account
    } else {
      nil
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        Text(title).font(.title2.weight(.semibold))
        Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if repair == nil {
        switch page {
        case .ways: ways
        case .email: emailField
        case .code: codeField
        }
      }
      if let issue {
        Label(issue, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("signInIssue")
      }
      buttons
    }
    .padding(AppLayout.Padding.xl)
    .frame(width: 400)
    .onChange(of: session.state.canUseSessionFeatures, initial: true) { _, isUsable in
      if isUsable {
        start(setUpAccount)
      }
    }
    .onDisappear(perform: closed)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("signIn")
  }

  private var title: LocalizedStringResource {
    switch repair {
    case .signOut: "Finish signing out"
    case .session: "Reconnect your Lens account"
    case .account, nil:
      switch page {
      case .ways: "Sign In to Lens"
      case .email: "Continue with Email"
      case .code: "Enter your code"
      }
    }
  }

  private var message: LocalizedStringResource {
    switch repair {
    case .signOut:
      "Lens blocked the previous session, but Keychain cleanup did not finish. Retry it before signing in again."

    case .session:
      switch session.state {
      case .failed(.clockSkew):
        "Lens preserved your session, but your Mac's date or time appears incorrect. Correct it, then retry."
      case .failed(.rateLimited):
        "Lens preserved your session, but the sign-in service asked it to wait. Try again in a moment."
      default:
        "Lens preserved your session but could not restore it. Check your connection and try again."
      }

    case .account:
      "You are signed in. Your account isn't set up yet."

    case nil:
      switch page {
      case .ways:
        session.hasUnresolvedServerRevocation
          ? "Sign Out Everywhere did not finish. Sign in, then sign out everywhere again."
          : reason.message

      case .email: "We'll email you a six-digit code. No password needed."

      case .code: "We sent a six-digit code to \(email)."
      }
    }
  }

  private var ways: some View {
    VStack(spacing: AppLayout.Padding.sm) {
      Button { start(signInWithGoogle) } label: {
        Text("Continue with Google").frame(maxWidth: .infinity)
      }
      .buttonStyle(.lensPrimary)
      .accessibilityIdentifier("signInGoogle")
      Button { emailButtonTapped() } label: {
        Text("Continue with Email").frame(maxWidth: .infinity)
      }
      .buttonStyle(.lensQuiet)
      .accessibilityIdentifier("signInEmail")
      Text("By continuing you agree to our Terms of Service and Privacy Policy.")
        .font(.appCaption).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, AppLayout.Padding.xs)
    }
    .controlSize(.large)
    .disabled(work != nil)
  }

  private var emailField: some View {
    TextField("Email", text: $email, prompt: Text(verbatim: "you@example.com"))
      .textFieldStyle(.roundedBorder)
      .textContentType(.emailAddress)
      .focused($focus, equals: .email)
      .disabled(work != nil)
      .onSubmit { start(requestCode) }
  }

  private var codeField: some View {
    TextField("Code", text: $code, prompt: Text(verbatim: "123456"))
      .textFieldStyle(.roundedBorder)
      .textContentType(.oneTimeCode)
      .monospacedDigit()
      .focused($focus, equals: .code)
      .disabled(work != nil)
      .onChange(of: code) { _, typed in code = String(typed.filter(\.isNumber).prefix(6)) }
      .onSubmit { start(verifyCode) }
  }

  private var buttons: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      if work != nil {
        ProgressView().controlSize(.small)
      }
      if repair == nil, page != .ways {
        Button("Back") { backButtonTapped() }.buttonStyle(.lensQuiet).disabled(work != nil)
      } else if repair == .session {
        Button("Use another account") { start(leaveSession) }.buttonStyle(.lensQuiet).disabled(work != nil)
      }
      Spacer()
      Button("Cancel", role: .cancel) { dismiss() }
        .buttonStyle(.lensQuiet)
        .keyboardShortcut(.cancelAction)
      switch repair {
      case .signOut: primary("Try Again", finishSigningOut)
      case .session: primary("Try Again", restoreSession)
      case .account: primary("Try Again", setUpAccount)
      case nil:
        switch page {
        case .ways: EmptyView()
        case .email: primary("Send Code", requestCode, isEnabled: isEmailValid)
        case .code: primary("Verify", verifyCode, isEnabled: code.count == 6)
        }
      }
    }
  }

  private func primary(
    _ title: LocalizedStringKey,
    _ action: @escaping @MainActor () async -> Void,
    isEnabled: Bool = true,
  ) -> some View {
    Button(title) { start(action) }
      .buttonStyle(.lensPrimary)
      .keyboardShortcut(.defaultAction)
      .disabled(work != nil || !isEnabled)
  }

  private func emailButtonTapped() {
    issue = nil
    page = .email
    focus = .email
  }

  private func backButtonTapped() {
    issue = nil
    code = ""
    page = page == .code ? .email : .ways
    focus = page == .email ? .email : nil
  }

  private func start(_ step: @escaping @MainActor () async -> Void) {
    guard work == nil else { return }
    issue = nil
    work = Task {
      await step()
      work = nil
    }
  }

  private func closed() {
    work?.cancel()
    if !session.state.canUseSessionFeatures {
      session.cancelAuthentication()
    }
  }

  private func signInWithGoogle() async {
    switch await session.signInWithGoogle() {
    case .authenticated: await setUpAccount()
    case .cancelled: break
    case .failed: issue = failure
    }
  }

  private var isEmailValid: Bool {
    let typed = email.trimmingCharacters(in: .whitespacesAndNewlines)
    return typed.contains("@") && typed.contains(".") && typed.count >= 6
  }

  private func requestCode() async {
    guard isEmailValid else { return }
    email = email.trimmingCharacters(in: .whitespacesAndNewlines)
    await session.requestEmailOTP(email)
    guard case .awaitingEmailOTP = session.state else {
      issue = failure
      return
    }
    page = .code
    focus = .code
  }

  private func verifyCode() async {
    guard code.count == 6 else { return }
    guard await session.verifyEmailOTP(email: email, code: code) == .authenticated else {
      issue = failure
      return
    }
    await setUpAccount()
  }

  private func setUpAccount() async {
    guard let identity = session.identity else {
      issue = failure
      return
    }
    if account.accountState != .ready(identity.userID) {
      await account.retryAccountBootstrapIfNeeded(for: identity.userID)
    }
    guard account.accountState == .ready(identity.userID) else {
      issue = String(localized: "Lens account setup is unavailable. Check your connection and try again.")
      return
    }
    signedIn()
    dismiss()
  }

  private func restoreSession() async {
    await session.retryRestore()
    if session.state.isAuthenticated {
      await setUpAccount()
    }
  }

  private func leaveSession() async {
    await session.signOut()
  }

  private func finishSigningOut() async {
    guard await !session.retryPendingSignOutCleanup() else { return }
    issue = String(
      localized: "Lens still cannot remove the previous session from Keychain. Try again after unlocking it."
    )
  }

  private var failure: String {
    switch session.state {
    case .failed(.accountConflict):
      String(localized: "That sign-in identity is already linked to another Lens account.")

    case .failed(.invalidCredentials):
      String(localized: "That code is invalid or expired. Request a new code and try again.")

    case .failed(.invalidSession):
      String(localized: "Lens could not verify the sign-in response. Please try again.")

    case .failed(.revoked):
      String(localized: "Your authorization expired or was revoked. Sign in again.")

    case .failed(.rateLimited):
      String(localized: "Too many attempts. Wait a moment before trying again.")

    case .failed(.network):
      String(localized: "Lens could not reach the sign-in service. Check your connection and try again.")

    case .failed(.configuration):
      String(localized: "Sign-in is not configured in this build.")

    case .failed(.keychain):
      session.hasPendingSignOutCleanup
        ? String(localized: "Lens blocked the previous session but could not finish Keychain cleanup.")
        : String(localized: "Lens could not securely save your session in Keychain.")

    default:
      String(localized: "Lens could not complete sign-in. Please try again.")
    }
  }
}
