import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI
import VariableFieldUI

public struct OAuthTokenView: View {
  let store: StoreOf<OAuthToken>
  let asked: OAuthToken.State.Asked

  @Environment(\.templateVariables) private var variables

  public init(store: StoreOf<OAuthToken>, setting: RequestAuth.OAuth2, spaceID: UUID) {
    self.store = store
    asked = OAuthToken.State.Asked(setting: setting, spaceID: spaceID)
  }

  public var body: some View {
    let phase = store.state.phase(of: asked)
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      HStack(spacing: AppLayout.Padding.sm) {
        if phase == .asking || phase == .loggingIn {
          Button("Cancel") { store.send(.cancelButtonTapped) }
            .buttonStyle(.lensQuiet)
            .accessibilityIdentifier("oauthCancelToken")
          ProgressView()
            .controlSize(.small)
          Text(phase == .loggingIn ? "Waiting for the login in your browser…" : "Getting a token…")
        } else {
          Button { store.send(.getTokenButtonTapped(asked)) } label: {
            Text(hasToken ? "Get New Token" : "Get Token")
          }
          .buttonStyle(.lensQuiet)
          .disabled(!canAsk)
          .accessibilityIdentifier("oauthGetToken")
          if hasToken {
            Text("Token in \(Text(verbatim: "{{\(asked.setting.tokenName)}}").font(.appMonoSmall))")
              .accessibilityIdentifier("oauthTokenSaved")
          } else if canAsk {
            Text("No token yet")
              .accessibilityIdentifier("oauthNoToken")
          }
        }
      }
      .foregroundStyle(.secondary)
      .lineLimit(1)
      if case let .failed(reason) = phase {
        Text("Couldn’t get a token: \(reason)")
          .foregroundStyle(Color.lensTextDanger)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .accessibilityIdentifier("oauthTokenFailure")
      }
    }
    .font(.appCaption)
  }

  private var hasToken: Bool {
    variables?.layer(of: asked.setting.tokenName) != nil
  }

  private var canAsk: Bool {
    asked.setting.isComplete && asked.setting.hasValidTokenName && asked.setting.hasValidRedirectURL
  }
}
