import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI
import VariableFieldUI

extension RequestAuthDraft.Kind {
  public var title: LocalizedStringResource {
    switch self {
    case .inherit: "Inherit"
    case .none: "No Auth"
    case .bearer: "Bearer Token"
    case .basic: "Basic Auth"
    case .apiKey: "API Key"
    case .oauth2: "OAuth 2.0"
    }
  }
}

public struct AuthSource: Equatable, Sendable {
  public var kind: RequestAuthDraft.Kind
  public var collectionID: UUID?
  public var collectionName: String
  public var isOverridden: Bool

  public init(kind: RequestAuthDraft.Kind, collectionID: UUID? = nil, collectionName: String = "", isOverridden: Bool = false) {
    self.kind = kind
    self.collectionID = collectionID
    self.collectionName = collectionName
    self.isOverridden = isOverridden
  }

  public init(_ effective: EffectiveAuth, collectionName: String = "") {
    self.init(
      kind: RequestAuthDraft(effective.auth).kind,
      collectionID: effective.collectionID,
      collectionName: collectionName,
      isOverridden: effective.isReplacedByHeader,
    )
  }
}

public struct AuthSourceRow: View {
  let source: AuthSource
  var onShowCollection: ((UUID) -> Void)?

  public init(source: AuthSource, onShowCollection: ((UUID) -> Void)? = nil) {
    self.source = source
    self.onShowCollection = onShowCollection
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Text(source.kind.title)
        .font(.appBody)
        .foregroundStyle(.secondary)
      if let collectionID = source.collectionID {
        Text(verbatim: "·")
          .font(.appCaption)
          .foregroundStyle(.tertiary)
        CollectionLink(id: collectionID, name: source.collectionName, onShowCollection: onShowCollection)
      }
      if source.isOverridden {
        Text("Overridden")
          .font(.appCaption)
          .foregroundStyle(.tertiary)
          .padding(.leading, AppLayout.Padding.xs)
      }
    }
    .lineLimit(1)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("authSource")
  }
}

struct CollectionLink: View {
  let id: UUID
  let name: String
  var onShowCollection: ((UUID) -> Void)?

  var body: some View {
    Group {
      if let onShowCollection {
        Button {
          onShowCollection(id)
        } label: {
          Text("From \(name)")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
      } else {
        Text("From \(name)")
          .foregroundStyle(.tertiary)
      }
    }
    .font(.appCaption)
    .lineLimit(1)
  }
}

public struct AuthHeaderRow: View {
  let name: String
  let value: String?
  let source: AuthSource

  var onShowCollection: ((UUID) -> Void)?

  @Environment(\.templateVariables) private var variables

  public init(name: String, value: String?, source: AuthSource, onShowCollection: ((UUID) -> Void)? = nil) {
    self.name = name
    self.value = value
    self.source = source
    self.onShowCollection = onShowCollection
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
      HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
        Text(VariableHighlight.text(name, variables: source.isOverridden ? nil : variables))
          .fontWeight(.medium)
          .layoutPriority(1)
        if let value {
          Text(VariableHighlight.text(value, variables: source.isOverridden ? nil : variables))
            .truncationMode(.middle)
        } else {
          Text("Basic · encoded when sent")
        }
      }
      .font(.appMono)
      .lineLimit(1)
      .strikethrough(source.isOverridden)
      .foregroundStyle(source.isOverridden ? .tertiary : .secondary)
      .textSelection(.enabled)

      HStack(spacing: AppLayout.Padding.sm) {
        Text("Auth")
          .foregroundStyle(.tertiary)
        if let collectionID = source.collectionID {
          CollectionLink(id: collectionID, name: source.collectionName, onShowCollection: onShowCollection)
        }
        if source.isOverridden {
          Text("Overridden")
            .foregroundStyle(.tertiary)
        }
      }
      .font(.appCaption)
      .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("authHeader-\(name)")
  }
}

public struct RequestAuthEditor<Token: View>: View {
  @Binding var draft: RequestAuthDraft
  let inherited: AuthSource?
  var canEdit: Bool
  var onShowCollection: ((UUID) -> Void)?
  let token: Token

  @Environment(\.templateVariables) private var variables

  public init(
    draft: Binding<RequestAuthDraft>,
    inherited: AuthSource?,
    canEdit: Bool = true,
    onShowCollection: ((UUID) -> Void)? = nil,
    @ViewBuilder token: () -> Token,
  ) {
    _draft = draft
    self.inherited = inherited
    self.canEdit = canEdit
    self.onShowCollection = onShowCollection
    self.token = token()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      if canEdit {
        Picker("Type", selection: $draft.kind) {
          Text(RequestAuthDraft.Kind.inherit.title).tag(RequestAuthDraft.Kind.inherit)
          Text(RequestAuthDraft.Kind.none.title).tag(RequestAuthDraft.Kind.none)
          Divider()
          Text(RequestAuthDraft.Kind.bearer.title).tag(RequestAuthDraft.Kind.bearer)
          Text(RequestAuthDraft.Kind.basic.title).tag(RequestAuthDraft.Kind.basic)
          Text(RequestAuthDraft.Kind.apiKey.title).tag(RequestAuthDraft.Kind.apiKey)
          Text(RequestAuthDraft.Kind.oauth2.title).tag(RequestAuthDraft.Kind.oauth2)
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("authType")
      } else if draft.kind != .inherit {
        Text(draft.kind.title)
          .font(.appBody)
      }
      fields
      token
      notes
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private var fields: some View {
    switch draft.kind {
    case .inherit:
      if let inherited {
        AuthSourceRow(source: inherited, onShowCollection: onShowCollection)
      } else {
        Text("No auth from a collection")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("authNothingInherited")
      }

    case .none:
      Text("Sent without auth, even where a collection sets one.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("authNoneNote")

    case .bearer:
      field("Token", text: $draft.token, identifier: "authToken")

    case .basic:
      HStack(spacing: AppLayout.Padding.xs) {
        field("Username", text: $draft.username, identifier: "authUsername")
        field("Password", text: $draft.password, identifier: "authPassword")
      }

    case .apiKey:
      HStack(spacing: AppLayout.Padding.xs) {
        field("Name", text: $draft.keyName, identifier: "authKeyName")
          .frame(width: 160)
        field("Value", text: $draft.keyValue, identifier: "authKeyValue")
          .frame(maxWidth: .infinity)
      }
      if canEdit {
        Picker("Add to", selection: $draft.placement) {
          Text("Header").tag(RequestAuth.APIKeyPlacement.header)
          Text("Query").tag(RequestAuth.APIKeyPlacement.query)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityIdentifier("authKeyPlacement")
      } else {
        Text(draft.placement == .header ? "Added as a header" : "Added to the query")
          .font(.appCaption)
          .foregroundStyle(.secondary)
      }

    case .oauth2:
      oauth2Fields
    }
  }

  private var oauth2Fields: some View {
    Grid(alignment: .leading, horizontalSpacing: AppLayout.Padding.sm, verticalSpacing: AppLayout.Padding.sm) {
      GridRow {
        fieldName("Grant type")
        grantType
      }
      if draft.oauth2.grant == .authorizationCode {
        GridRow {
          fieldName("Auth URL")
          field("Auth URL", text: $draft.oauth2.authURL, prompt: "https://", identifier: "authAuthURL")
        }
      }
      GridRow {
        fieldName("Token URL")
        field("Token URL", text: $draft.oauth2.tokenURL, prompt: "https://", identifier: "authTokenURL")
      }
      if draft.oauth2.grant == .authorizationCode {
        GridRow {
          fieldName("Redirect URL")
          field(
            "Redirect URL",
            text: $draft.oauth2.redirectURL,
            prompt: RequestAuth.OAuth2.defaultRedirectURL,
            identifier: "authRedirectURL",
          )
        }
      }
      GridRow {
        fieldName("Client ID")
        field("Client ID", text: $draft.oauth2.clientID, prompt: "", identifier: "authClientID")
      }
      GridRow {
        fieldName("Client Secret")
        field("Client Secret", text: $draft.oauth2.clientSecret, prompt: "", identifier: "authClientSecret")
      }
      if canEdit || !draft.oauth2.scope.isEmpty {
        GridRow {
          fieldName("Scope")
          field(
            "Scope",
            text: $draft.oauth2.scope,
            prompt: String(localized: "Optional"),
            identifier: "authScope",
          )
        }
      }
      if canEdit {
        GridRow {
          fieldName("Send client in")
          Picker("Send client in", selection: $draft.oauth2.clientAuthentication) {
            Text("Header").tag(RequestAuth.OAuth2.ClientAuthentication.header)
            Text("Body").tag(RequestAuth.OAuth2.ClientAuthentication.body)
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .fixedSize()
          .accessibilityIdentifier("authClientPlacement")
        }
        GridRow {
          fieldName("Save token in")
          field(
            "Variable for the token",
            text: $draft.oauth2.tokenVariable,
            prompt: RequestAuth.OAuth2.defaultTokenVariable,
            identifier: "authTokenVariable",
          )
        }
      }
    }
  }

  @ViewBuilder
  private var grantType: some View {
    if canEdit {
      Picker("Grant type", selection: $draft.grant) {
        Text("Client Credentials").tag(RequestAuth.OAuth2.Grant.clientCredentials)
        Text("Authorization Code").tag(RequestAuth.OAuth2.Grant.authorizationCode)
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .fixedSize()
      .accessibilityIdentifier("authGrantType")
    } else {
      Text(draft.oauth2.grant == .authorizationCode ? "Authorization Code" : "Client Credentials")
        .font(.appCaption)
        .foregroundStyle(.secondary)
    }
  }

  private func fieldName(_ name: LocalizedStringResource) -> some View {
    Text(name)
      .font(.appCaption)
      .foregroundStyle(.secondary)
      .fixedSize()
      .accessibilityHidden(canEdit)
  }

  @ViewBuilder
  private func field(
    _ placeholder: LocalizedStringResource,
    text: Binding<String>,
    prompt: String? = nil,
    identifier: String,
  ) -> some View {
    if canEdit {
      VariableTextField(placeholder, text: text, prompt: prompt, accessibilityIdentifier: identifier)
    } else {
      Text(VariableHighlight.text(text.wrappedValue, variables: variables))
        .font(.appMono)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @ViewBuilder
  private var notes: some View {
    if let reserved = draft.reservedHeaderName {
      Text("Lens sets \(reserved) for each request, so an API key can’t be sent as that header.")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextDanger)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("authReservedName")
    } else if let name = draft.invalidTokenVariable {
      Text("“\(name)” can’t be a variable name. Use letters, numbers, _, - and . only.")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextDanger)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("authInvalidTokenVariable")
    } else if draft.isIncomplete {
      Text("Incomplete. Nothing is added to the request yet.")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextWarning)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("authIncomplete")
    } else if draft.hasInvalidRedirectURL {
      Text("Lens waits for the login on this Mac. Use a Redirect URL such as \(RequestAuth.OAuth2.defaultRedirectURL).")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextWarning)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("authInvalidRedirectURL")
    } else if draft.sharesCredential {
      credentialHint
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("authCredentialHint")
    }
  }

  private var credentialHint: Text {
    draft.kind == .oauth2
      ? Text("The client secret syncs with the Space. Write a variable such as {{client_secret}}, and each Mac sends its own.")
      : Text("This value syncs with the Space. Write a variable such as {{token}}, and each Mac sends its own.")
  }
}
