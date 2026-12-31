import ProxyEngine
import SwiftUI

struct TimingView: View {
  let transaction: HttpTransaction

  private static let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    return formatter
  }()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        timingRow("Start Time", value: Self.dateFormatter.string(from: transaction.startTime))

        if let sent = transaction.requestSentTime {
          timingRow("Request Sent", value: Self.dateFormatter.string(from: sent))
        }

        if let firstByte = transaction.firstByteTime {
          timingRow("First Byte", value: Self.dateFormatter.string(from: firstByte))
        }

        if let completion = transaction.completionTime {
          timingRow("Completion Time", value: Self.dateFormatter.string(from: completion))
        }

        Divider()

        if let duration = transaction.duration {
          timingRow("Duration", value: formattedDuration(duration))
        } else {
          timingRow("Duration", value: String(localized: "In progress..."))
        }

        timingRow(
          "Connection State",
          value: transaction.isCancelled
            ? "Cancelled"
            : transaction.connectionState.rawValue.capitalized,
        )
      }
      .padding()
    }
  }

  private func timingRow(_ label: LocalizedStringResource, value: String) -> some View {
    HStack(alignment: .top) {
      Text(label)
        .font(.headline)
        .frame(width: 140, alignment: .trailing)
      Text(value)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
      Spacer()
    }
  }

  func formattedDuration(_ duration: TimeInterval) -> String {
    if duration < 1 {
      return String(format: "%.0fms", duration * 1000)
    }
    return String(format: "%.2fs", duration)
  }
}
