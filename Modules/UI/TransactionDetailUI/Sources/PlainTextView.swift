import SwiftUI

struct PlainTextView: View {
  let text: String
  var findController: TextViewerFindController?
  var matchNavigator: BodyMatchNavigator?
  var showing: BodyShowing?

  var body: some View {
    TextViewer(text: text, findController: findController, matchNavigator: matchNavigator, showing: showing)
  }
}
