import AlertUI
import DesignTokens
import FoundationModels
import ProxyEngine
import SwiftUI

struct TrafficAnalysisView: View {
  let store: TrafficStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var scheme
  @State private var generation = 0
  @State private var snapshot: TrafficAnalysis?
  @State private var result: TrafficAnalysis.Result?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Live Traffic Analysis")
        .font(.system(size: 18, weight: .semibold))
      Text(
        "All finished requests in the live capture, excluding tunnels. Only counts, status codes and timings go to the model on this Mac."
      )
      .foregroundStyle(ink(0.75))
      .fixedSize(horizontal: false, vertical: true)
      if let snapshot, snapshot.count > 0 {
        metrics(snapshot)
        Divider()
      }
      ScrollView {
        advice
          .frame(maxWidth: .infinity, alignment: .leading)
          .textSelection(.enabled)
      }
      .frame(height: 150)
      HStack(spacing: 8) {
        Spacer()
        Button("Close") { dismiss() }
          .lensDialogButton(role: .secondary, shortcut: .cancel)
        Button("Analyze Again") { generation += 1 }
          .lensDialogButton(role: .primary, shortcut: .return)
          .disabled(result == nil)
      }
    }
    .font(.system(size: 13))
    .foregroundStyle(ink(1))
    .padding(.horizontal, 24)
    .padding(.top, 6)
    .padding(.bottom, 25)
    .frame(width: 480)
    .background(LensInk.panel(scheme).ignoresSafeArea())
    .task(id: generation) {
      result = nil
      let traffic = TrafficAnalysis(store.transactions)
      snapshot = traffic
      let output = await traffic.analyze(korean: Bundle.main.preferredLocalizations.first == "ko")
      guard !Task.isCancelled else { return }
      result = output
    }
  }

  private func metrics(_ snapshot: TrafficAnalysis) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
        GridRow {
          metric(Text("Requests"), String(snapshot.count))
          metric(Text("Errors"), String(snapshot.errors))
          metric(Text("Duplicates"), String(snapshot.duplicates))
        }
        GridRow {
          metric(Text("Median"), milliseconds(snapshot.median))
          metric(Text("P95"), milliseconds(snapshot.p95))
          metric(Text("N+1 requests"), String(snapshot.nPlusOne))
        }
      }
      if !snapshot.topErrors.isEmpty {
        Text(verbatim: "HTTP  " + snapshot.topErrors)
          .monospacedDigit()
      }
    }
    .textSelection(.enabled)
  }

  private func milliseconds(_ value: Int?) -> String {
    value.map { "\($0) ms" } ?? "—"
  }

  private func metric(_ label: Text, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      label.foregroundStyle(ink(0.65))
      Text(verbatim: value).font(.system(size: 15, weight: .medium)).monospacedDigit()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder
  private var advice: some View {
    switch result {
    case nil:
      HStack {
        ProgressView().controlSize(.small)
        Text("Analyzing on this Mac…")
      }

    case .empty:
      Text("No finished requests yet. Capture a request and try again.")

    case .unavailable(.appleIntelligenceNotEnabled):
      Text("Turn on Apple Intelligence in System Settings to get an on-device analysis.")

    case .unavailable(.modelNotReady):
      Text("Apple Intelligence is preparing the model. Try again when it’s ready.")

    case .unavailable:
      Text("On-device analysis is unavailable on this Mac.")

    case .failed:
      Text("The model couldn’t analyze this capture. You can still review the measurements above.")

    case let .generated(advice):
      VStack(alignment: .leading, spacing: 6) {
        Text("On-device AI").fontWeight(.semibold)
        Text(verbatim: advice.question)
        Text("What to check next").fontWeight(.semibold).padding(.top, 6)
        Text(verbatim: advice.nextStep)
      }
    }
  }

  private func ink(_ opacity: Double) -> Color {
    LensInk.color(opacity, scheme: scheme)
  }
}
