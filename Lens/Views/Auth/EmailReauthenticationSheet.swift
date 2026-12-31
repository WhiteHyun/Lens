import ButtonsUI
import SwiftUI

struct EmailReauthenticationSheet: View {
  @Environment(AuthSessionStore.self) private var authSessionStore
  @Environment(\.dismiss) private var dismiss

  let expectedUserID: UUID?
  let onAuthenticated: () -> Void

  @State private var email = ""
  @State private var code = ""
  @State private var didRequestCode = false
  @State private var isWorking = false
  @State private var errorMessage: String?
  @State private var completed = false
  @FocusState private var focusedField: Field?

  private enum Field {
    case email
    case code
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      VStack(alignment: .leading, spacing: 6) {
        Label("Confirm Your Identity", systemImage: "lock.shield")
          .font(.title2.weight(.semibold))
        Text("Lens requires a recent email sign-in before deleting your account.")
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      Form {
        if didRequestCode {
          TextField("6-digit code", text: $code)
            .textFieldStyle(.roundedBorder)
            .focused($focusedField, equals: .code)
            .onChange(of: code) { _, newValue in
              code = String(newValue.filter(\.isNumber).prefix(6))
            }
            .onSubmit { Task { await verifyCode() } }

          Text("Enter the one-time code sent to \(email).")
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
          TextField("Email", text: $email)
            .textFieldStyle(.roundedBorder)
            .focused($focusedField, equals: .email)
            .onSubmit { Task { await requestCode() } }

          Text("Use the email address for the Lens account currently signed in on this Mac.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if let errorMessage {
          Label(errorMessage, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.red)
        }
      }
      .formStyle(.grouped)

      HStack {
        Button("Cancel", role: .cancel) {
          cancel()
        }
        .buttonStyle(.lensQuiet)
        .keyboardShortcut(.cancelAction)

        Spacer()

        if didRequestCode {
          Button("Use Different Email") {
            code = ""
            errorMessage = nil
            didRequestCode = false
            focusedField = .email
          }
          .buttonStyle(.lensQuiet)
          .disabled(isWorking)

          Button(isWorking ? "Verifying…" : "Verify") {
            Task { await verifyCode() }
          }
          .buttonStyle(.lensPrimary)
          .keyboardShortcut(.defaultAction)
          .disabled(isWorking || code.count != 6)
        } else {
          Button(isWorking ? "Sending…" : "Send Code") {
            Task { await requestCode() }
          }
          .buttonStyle(.lensPrimary)
          .keyboardShortcut(.defaultAction)
          .disabled(isWorking || !isEmailValid)
        }
      }
    }
    .padding(24)
    .frame(width: 430)
    .interactiveDismissDisabled(isWorking)
    .onAppear { focusedField = .email }
    .onDisappear {
      if !completed {
        authSessionStore.cancelAuthentication()
      }
    }
  }

  private var isEmailValid: Bool {
    let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.contains("@") && trimmed.contains(".")
  }

  private func requestCode() async {
    guard isEmailValid else { return }
    isWorking = true
    errorMessage = nil
    let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    await authSessionStore.requestEmailOTP(normalizedEmail, createUser: false)
    isWorking = false

    guard case .awaitingEmailOTP = authSessionStore.state else {
      errorMessage = String(localized: "Lens couldn't send a sign-in code. Check your connection and try again.")
      return
    }
    email = normalizedEmail
    didRequestCode = true
    focusedField = .code
  }

  private func verifyCode() async {
    guard code.count == 6 else { return }
    isWorking = true
    errorMessage = nil
    let outcome = await authSessionStore.verifyEmailOTP(
      email: email,
      code: code,
      expectedUserID: expectedUserID,
    )
    isWorking = false

    switch outcome {
    case .accountMismatch:
      errorMessage = String(localized: "Sign in with the same Lens account to continue.")
      return

    case .failed:
      errorMessage = String(localized: "That code couldn't be verified. Request a new code and try again.")
      return

    case .authenticated:
      break
    }
    guard case let .authenticated(identity) = authSessionStore.state else {
      errorMessage = String(localized: "That code couldn't be verified. Request a new code and try again.")
      return
    }
    guard expectedUserID == nil || identity.userID == expectedUserID else { return }

    completed = true
    dismiss()
    onAuthenticated()
  }

  private func cancel() {
    authSessionStore.cancelAuthentication()
    completed = true
    dismiss()
  }
}
