import Foundation
import ToastUI

extension AppState {
  func savedRequestSent(_ name: String, statusCode: Int?, transactionID: UUID) {
    let message = statusCode.map { String(localized: "Sent “\(name)” · \(String($0))") }
      ?? String(localized: "Sent “\(name)”")
    ToastCenter.shared.show(message, action: String(localized: "Show")) { [weak self] in
      self?.showInTraffic(transactionID)
    }
  }
}
