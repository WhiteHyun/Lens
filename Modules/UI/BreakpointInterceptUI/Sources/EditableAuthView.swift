import SwiftUI

struct EditableAuthView: View {
  @Binding var auth: AuthFields

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Picker("Type", selection: $auth.type) {
        ForEach(AuthType.allCases) { type in
          Text(type.title).tag(type)
        }
      }
      .pickerStyle(.segmented)
      .frame(maxWidth: 400)

      switch auth.type {
      case .none:
        Text("No authentication")
          .foregroundStyle(.secondary)
          .italic()

      case .bearer:
        LabeledContent("Token") {
          TextField("Bearer token", text: $auth.bearerToken)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
        }

      case .basic:
        LabeledContent("Username") {
          TextField("Username", text: $auth.basicUsername)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
        }
        LabeledContent("Password") {
          SecureField("Password", text: $auth.basicPassword)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
        }

      case .other:
        LabeledContent("Authorization") {
          TextField("Authorization header value", text: $auth.otherValue)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
        }
      }

      Spacer()
    }
    .padding()
  }
}

struct ReadOnlyAuthView: View {
  let headers: [(String, String)]

  var body: some View {
    let authHeader = headers.first { $0.0.lowercased() == "authorization" }

    VStack(alignment: .leading, spacing: 8) {
      if let auth = authHeader {
        let value = auth.1
        if value.hasPrefix("Bearer ") {
          LabeledContent("Type") {
            Text("Bearer")
              .font(.system(.body, design: .monospaced))
          }
          LabeledContent("Token") {
            Text(String(value.dropFirst("Bearer ".count)))
              .font(.system(.body, design: .monospaced))
              .textSelection(.enabled)
          }
        } else if value.hasPrefix("Basic ") {
          LabeledContent("Type") {
            Text("Basic")
              .font(.system(.body, design: .monospaced))
          }
          let encoded = String(value.dropFirst("Basic ".count))
          if
            let decoded = Data(base64Encoded: encoded),
            let decodedString = String(data: decoded, encoding: .utf8) {
            let parts = decodedString.split(separator: ":", maxSplits: 1)
            LabeledContent("Username") {
              Text(String(parts.first ?? ""))
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
            }
            if parts.count > 1 {
              LabeledContent("Password") {
                Text(String(parts[1]))
                  .font(.system(.body, design: .monospaced))
                  .textSelection(.enabled)
              }
            }
          }
        } else {
          LabeledContent("Type") {
            Text("Other")
              .font(.system(.body, design: .monospaced))
          }
          LabeledContent("Value") {
            Text(value)
              .font(.system(.body, design: .monospaced))
              .textSelection(.enabled)
          }
        }
      } else {
        Text("No authentication")
          .foregroundStyle(.secondary)
          .italic()
      }

      Spacer()
    }
    .padding()
  }
}
