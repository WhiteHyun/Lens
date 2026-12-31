import SwiftUI

struct Sample: Identifiable, Equatable {
  let id: Int
  let method: String
  let path: String
  let status: Int
  let milliseconds: Int
  var host: String {
    "api.lens.example"
  }

  var response: String {
    switch status {
    case 304: "Not modified"
    case 404: "Not found"
    case 503: "Service unavailable"
    case 201: "Created"
    default: "OK"
    }
  }

  static let all = [
    Sample(id: 1, method: "GET", path: "/v1/collections", status: 200, milliseconds: 84),
    Sample(id: 2, method: "GET", path: "/v1/collections/42", status: 200, milliseconds: 62),
    Sample(id: 3, method: "POST", path: "/v1/exports", status: 201, milliseconds: 180),
    Sample(id: 4, method: "GET", path: "/v1/exports/12", status: 503, milliseconds: 1204),
    Sample(id: 5, method: "GET", path: "/v1/exports/12", status: 200, milliseconds: 140),
    Sample(id: 6, method: "GET", path: "/v1/notes", status: 304, milliseconds: 32),
    Sample(id: 7, method: "GET", path: "/v1/notes/18", status: 404, milliseconds: 91),
    Sample(id: 8, method: "GET", path: "/v1/notes/19", status: 200, milliseconds: 47),
    Sample(id: 9, method: "POST", path: "/v1/notes", status: 201, milliseconds: 132),
    Sample(id: 10, method: "GET", path: "/v1/collections/42/notes", status: 200, milliseconds: 66),
  ]

  var bodyText: String {
    if status >= 400 {
      return """
        {
          "status": \(status),
          "error": "\(response)",
          "path": "\(path)",
          "retryable": \(status == 503)
        }
        """
    }
    if status == 304 {
      return "No response body"
    }
    return """
      {
        "path": "\(path)",
        "status": \(status),
        "request_id": "preview-\(id)",
        "duration_ms": \(milliseconds)
      }
      """
  }
}

struct Status: View {
  let sample: Sample

  var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Circle().fill(sample.status >= 400 ? Color.red : .green).frame(width: 8, height: 8)
      Text(String(sample.status)).font(.appMono)
    }
  }
}

struct PeekLabel: View {
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    Label("Peek", systemImage: "rectangle.inset.filled")
      .font(.appBody.weight(.medium))
      .frame(width: 76, height: 28)
      .background(LensInk.color(0.06, scheme: scheme), in: .rect(cornerRadius: AppLayout.CornerRadius.md))
  }
}

struct TrafficRow: View {
  let sample: Sample
  let isSelected: Bool
  let open: (CGRect, Bool) -> Void
  @FocusState.Binding var focus: Int?
  @State private var source: CGRect = .zero
  @State private var hovered = false

  var body: some View {
    HStack(spacing: AppLayout.Padding.md) {
      Text(sample.method).font(.appBadge).foregroundStyle(.secondary).frame(width: 36, alignment: .leading)
      Text(sample.path).font(.appMono).lineLimit(1).truncationMode(.middle)
      Spacer(minLength: 0)
      Status(sample: sample)
      ViewThatFits {
        Text("\(sample.milliseconds) ms").font(.appMonoSmall).foregroundStyle(.secondary)
          .frame(width: 64, alignment: .trailing)
        Color.clear.frame(width: 0)
      }
      Button { open(source, true) } label: {
        if isSelected {
          Label("Viewing", systemImage: "checkmark").frame(width: 76, height: 28)
        } else {
          PeekLabel()
        }
      }
      .buttonStyle(.plain)
      .focused($focus, equals: sample.id)
      .accessibilityLabel("Peek at \(sample.path)")
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("canvas")) } action: { source = $0 }
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .frame(height: 48)
    .contentShape(Rectangle())
    .background(.primary.opacity(isSelected ? 0.08 : hovered ? 0.06 : 0), in: .rect(cornerRadius: AppLayout.CornerRadius.lg))
    .onHover { hovered = $0 }
    .gesture(
      SpatialTapGesture(coordinateSpace: .named("canvas"))
        .modifiers(.shift)
        .onEnded { open(PeekMotion.fallback(at: $0.location), false) }
    )
  }
}

struct Inspector: View {
  let sample: Sample
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xl) {
        VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
          Text(sample.method + "  " + sample.path).font(.title2.weight(.semibold))
          HStack(spacing: AppLayout.Padding.sm) {
            Status(sample: sample)
            Text(sample.response)
            Text("·  \(sample.milliseconds) ms").foregroundStyle(.secondary)
          }
        }
        section("Response body", sample.bodyText)
        section("Response headers", """
          date: Wed, 16 Dec 2026 08:42:00 GMT
          content-type: application/json
          cache-control: no-cache
          x-request-id: preview-\(sample.id)
          server-timing: app;dur=\(sample.milliseconds)
          """)
        section("Request headers", """
          :method: \(sample.method)
          :authority: \(sample.host)
          :path: \(sample.path)
          accept: application/json
          accept-language: ko-KR
          user-agent: Lens Preview
          """)
        section("Timing", "Waiting    \(sample.milliseconds - 12) ms\nReceiving  12 ms")
      }
      .textSelection(.enabled)
      .frame(maxWidth: 720, alignment: .leading)
      .padding(AppLayout.Padding.xl)
      .frame(maxWidth: .infinity)
    }
  }

  private func section(_ name: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text(name).font(.appHeadline)
      Text(value)
        .font(.appMono).lineSpacing(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppLayout.Padding.lg)
        .background(LensInk.color(0.045, scheme: scheme), in: .rect(cornerRadius: AppLayout.CornerRadius.lg))
    }
  }
}
