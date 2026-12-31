import Foundation
import ToastUI

extension AppState {
  func requestsImported(_ count: Int, into collection: String) {
    let message = count == 1
      ? String(localized: "Imported 1 request to “\(collection)”")
      : String(localized: "Imported \(count) requests to “\(collection)”")
    ToastCenter.shared.show(message)
  }

  func environmentImported(_ name: String) {
    ToastCenter.shared.show(String(localized: "Imported environment “\(name)”"))
  }
}
