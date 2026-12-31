import DesignTokens
import ProxyEngine
import SwiftUI

struct TrafficDifferences: View {
  let baseline: HttpTransaction
  let latest: HttpTransaction
  @Environment(AppState.self) private var appState
  @State private var changes: [ResponseDifference]?
  @State private var takesLong = false

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        if let changes {
          let groups = ResponseDifference.Groups(changes, ignoring: [])
          if groups.unavailable {
            Text("Some captured bodies are unavailable.").foregroundStyle(.secondary)
          }
          if changes.isEmpty {
            Text("No differences found").foregroundStyle(.secondary)
          }
          DifferenceSections(groups: groups)
        } else if takesLong {
          ProgressView().controlSize(.small)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(AppLayout.Padding.md)
      .textSelection(.enabled)
    }
    .task(id: [baseline.id, latest.id]) { await compare() }
  }

  private func compare() async {
    changes = nil
    takesLong = false
    let spinner = Task {
      try await Task.sleep(for: .milliseconds(150))
      takesLong = true
    }
    defer { spinner.cancel() }
    let found = await ResponseDifference.load(baseline, latest, appState: appState)
    if !Task.isCancelled {
      changes = found
    }
  }
}
