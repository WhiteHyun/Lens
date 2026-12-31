import AlertUI
import ComposableArchitecture
import LensFoundation
import SwiftUI
import UniformTypeIdentifiers

extension View {
  public func sessionDialogs(store: StoreOf<SessionsFeature>) -> some View {
    modifier(SessionDialogs(store: store))
  }

  public func harImportPanel(
    store: StoreOf<SessionsFeature>,
    onChoose: @escaping (URL) -> Void,
  ) -> some View {
    background { HARImportPanel(store: store, onChoose: onChoose) }
  }
}

private struct SessionDialogs: ViewModifier {
  @Bindable var store: StoreOf<SessionsFeature>

  func body(content: Content) -> some View {
    content
      .lensAlert($store.scope(state: \.alert, action: \.alert))
      .fileExporter(
        isPresented: $store.harFile.isPresented,
        document: store.harFile.map { HARDocument(data: $0.data) },
        contentType: HARDocument.contentType,
        defaultFilename: store.harFile.map { "\($0.name).har" },
        onCompletion: harFileSaved,
      )
  }

  private func harFileSaved(_ result: Result<URL, any Error>) {
    switch result {
    case .success: store.send(.exportFinished(failure: nil))
    case let .failure(error): store.send(.exportFinished(failure: error.localizedDescription))
    }
  }
}

private struct HARImportPanel: View {
  let store: StoreOf<SessionsFeature>
  let onChoose: (URL) -> Void
  @State private var isPresented = false

  var body: some View {
    Color.clear
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .fileImporter(
        isPresented: $isPresented,
        allowedContentTypes: HARDocument.readableContentTypes,
        onCompletion: harFileChosen,
      )
      .onChange(of: store.isChoosingHAR, initial: true) { _, isChoosing in isPresented = isChoosing }
      .onChange(of: isPresented) { _, isPresented in panelChanged(isPresented: isPresented) }
  }

  private func harFileChosen(_ result: Result<URL, any Error>) {
    switch result {
    case let .success(url): onChoose(url)
    case let .failure(error): store.send(.importPanelFailed(error.localizedDescription))
    }
  }

  private func panelChanged(isPresented: Bool) {
    if !isPresented, store.isChoosingHAR {
      store.isChoosingHAR = false
    }
  }
}

struct HARDocument: FileDocument {
  static let contentType = UTType(filenameExtension: "har", conformingTo: .json) ?? .json
  static var readableContentTypes: [UTType] {
    [UTType(filenameExtension: "har")].compactMap(\.self) + [contentType, .json]
  }

  var data: Data

  init(data: Data) {
    self.data = data
  }

  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }

  func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}
