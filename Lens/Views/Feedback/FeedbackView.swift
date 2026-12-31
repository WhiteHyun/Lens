import AlertUI
import AppKit
import DesignTokens
import LensTelemetry
import SwiftUI

struct FeedbackView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @State private var kind: FeedbackMessage.Kind = .bug
  @State private var text = ""
  @State private var email = ""
  @State private var phase: Phase = .writing
  @FocusState private var isWriting: Bool
  let relay: FeedbackRelay

  enum Phase: Equatable {
    case writing
    case sending
    case sent
    case failed(FeedbackRelay.Failure)
  }

  init(relay: FeedbackRelay = .live) {
    self.relay = relay
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Send Feedback")
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(ink())
      Text("Lens sends your message with the Lens and macOS versions. Nothing from your traffic is attached.")
        .font(.system(size: 13))
        .foregroundStyle(ink(colorScheme == .dark ? 0.8 : 1))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 12)

      Picker("Kind", selection: $kind) {
        Text("Bug").tag(FeedbackMessage.Kind.bug)
        Text("Idea").tag(FeedbackMessage.Kind.idea)
        Text("Question").tag(FeedbackMessage.Kind.question)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
      .padding(.top, 18)

      messageEditor
        .padding(.top, 12)

      replyField
        .padding(.top, 12)

      footer
        .padding(.top, 24)
    }
    .padding(.horizontal, 24)
    .padding(.top, 6)
    .padding(.bottom, 25)
    .frame(width: 480)
    .background(LensInk.panel(colorScheme).ignoresSafeArea())
    .onChange(of: text) { _, new in
      if phase == .sent, !new.isEmpty {
        phase = .writing
      }
    }
    .onAppear { isWriting = true }
  }

  private var messageEditor: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return TextEditor(text: $text)
      .font(.system(size: 13))
      .scrollContentBackground(.hidden)
      .focused($isWriting)
      .onKeyPress(.escape) { escapePressed() }
      .padding(.horizontal, 5)
      .padding(.vertical, 7)
      .overlay(alignment: .topLeading) {
        if text.isEmpty {
          Text(placeholder)
            .font(.system(size: 13))
            .foregroundStyle(Color(nsColor: .placeholderTextColor))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .frame(height: 180)
      .background(LensInk.panel(colorScheme), in: shape)
      .overlay {
        shape.strokeBorder(ink(isWriting ? 0.32 : 0.12), lineWidth: 1)
      }
      .accessibilityLabel(Text(placeholder))
  }

  private var placeholder: LocalizedStringKey {
    switch kind {
    case .bug: "What happened, and what did you expect?"
    case .idea: "What would make Lens better for you?"
    case .question: "What would you like to know?"
    }
  }

  private var replyField: some View {
    VStack(alignment: .leading, spacing: 6) {
      TextField("Reply email (optional)", text: $email)
        .textFieldStyle(.lensField)
      if !isReplyAddressValid {
        Text("Enter an address like name@example.com, or leave it empty.")
          .font(.appCaption)
          .foregroundStyle(LensInk.destructive)
      }
    }
  }

  private var isReplyAddressValid: Bool {
    let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
    return address.isEmpty || FeedbackMessage.looksLikeEmail(address)
  }

  private var footer: some View {
    HStack(spacing: 8) {
      status
      Spacer(minLength: 12)
      Button("Close") { dismiss() }
        .lensDialogButton(role: .secondary, shortcut: .cancel)
      Button("Send") { sendButtonTapped() }
        .lensDialogButton(role: .primary, shortcut: .commandReturn)
        .disabled(!message.isSendable || phase == .sending)
    }
  }

  @ViewBuilder
  private var status: some View {
    switch phase {
    case .writing:
      EmptyView()

    case .sending:
      ProgressView().controlSize(.small)

    case .sent:
      Label("Sent to the Lens team", systemImage: "checkmark.circle.fill")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(ink(0.85))

    case let .failed(failure):
      Label {
        Text(failureText(failure))
          .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "exclamationmark.circle")
      }
      .font(.system(size: 12))
      .foregroundStyle(LensInk.destructive)
    }
  }

  private func failureText(_ failure: FeedbackRelay.Failure) -> LocalizedStringKey {
    switch failure {
    case .rejected: "Lens couldn't send this message. Check the reply address and try a shorter message."
    case .tooMany: "Too many messages from this network. Try again in a minute."
    case .unavailable: "Lens couldn't reach its feedback service. Check your connection and try again."
    }
  }

  private var message: FeedbackMessage {
    FeedbackMessage(kind: kind, text: text, email: email)
  }

  private func sendButtonTapped() {
    guard phase != .sending else { return }
    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() {
      editor.unmarkText()
      editor.inputContext?.discardMarkedText()
    }
    phase = .sending
    Task { await send() }
  }

  private func send() async {
    let sentText = text
    let message = message
    do {
      try await relay.send(message)
      AppTelemetry.send(.feedbackSent(kind: message.kind.rawValue))
      if text == sentText {
        text = ""
      }
      phase = .sent
      isWriting = true
    } catch {
      phase = .failed(error)
    }
  }

  private func escapePressed() -> KeyPress.Result {
    dismiss()
    return .handled
  }

  private func ink(_ opacity: Double = 1) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }
}
