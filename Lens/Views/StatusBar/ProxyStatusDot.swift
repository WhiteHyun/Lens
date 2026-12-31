import SwiftUI

struct ProxyStatusDot: View {
  let isRunning: Bool

  @State private var isPulsing = false

  var body: some View {
    ZStack {
      if isRunning {
        Circle()
          .fill(Color.green.opacity(isPulsing ? 0.0 : 0.35))
          .frame(width: 10, height: 10)
          .scaleEffect(isPulsing ? 1.6 : 1.0)
          .animation(
            .easeOut(duration: 1.4).repeatForever(autoreverses: false),
            value: isPulsing,
          )
      }
      Circle()
        .fill(isRunning ? Color.green : Color.secondary.opacity(0.4))
        .frame(width: 7, height: 7)
    }
    .frame(width: 10, height: 10)
    .onAppear {
      if isRunning {
        isPulsing = true
      }
    }
    .onChange(of: isRunning) { _, running in
      isPulsing = running
    }
  }
}
