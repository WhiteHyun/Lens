#if os(macOS)
import AppKit
import MapLocalEditorFeature
import SwiftUI
import XCTest
@testable import Lens
@testable import ProxyEngine

final class MapLocalEditorVisualFixtureTests: XCTestCase {
  @MainActor
  func testCaptureWideAndCompactEditors() throws {
    guard ProcessInfo.processInfo.environment["LENS_CAPTURE_MAP_LOCAL_FIXTURES"] == "1" else {
      throw XCTSkip("Set LENS_CAPTURE_MAP_LOCAL_FIXTURES=1 to write Map Local visual fixtures.")
    }

    let outputDirectory = ProcessInfo.processInfo.environment["LENS_VISUAL_ARTIFACT_DIR"]
      ?? FileManager.default.temporaryDirectory
      .appendingPathComponent("lens-map-local-editor-fixtures", isDirectory: true).path
    try FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)

    let trafficStore = TrafficStore()
    seedTraffic(in: trafficStore)
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))

    try capture(
      MapLocalEditorPreviewFixtures.editor(.create(prefill: MapLocalEditorPreviewFixtures.trafficPrefill))
        .environment(trafficStore)
        .tint(.indigo),
      named: "wide",
      size: NSSize(width: 1120, height: 760),
      in: outputDirectory,
    )

    try capture(
      MapLocalEditorPreviewFixtures.editor(.edit(MapLocalEditorPreviewFixtures.missingFile))
        .environment(TrafficStore())
        .tint(.orange)
        .preferredColorScheme(.dark),
      named: "compact-dark",
      size: NSSize(width: 720, height: 860),
      in: outputDirectory,
    )
  }

  @MainActor
  private func seedTraffic(in trafficStore: TrafficStore) {
    for index in 0 ..< 4 {
      trafficStore.recordNewRequest(
        id: UUID(),
        method: "GET",
        url: URL(string: "https://api.example.com/orders/\(23832 - index)")!,
        host: "api.example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
      )
    }
  }

  @MainActor
  private func capture(
    _ view: some View,
    named name: String,
    size: NSSize,
    in directory: String,
  ) throws {
    let hostingView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    hostingView.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    if name.contains("dark") {
      window.appearance = NSAppearance(named: .darkAqua)
      hostingView.appearance = window.appearance
    }
    window.contentView = hostingView
    window.makeKeyAndOrderFront(nil)
    hostingView.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))

    guard let imageRep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
      throw NSError(
        domain: "MapLocalEditorVisualFixture",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Could not create bitmap image rep"],
      )
    }
    hostingView.cacheDisplay(in: hostingView.bounds, to: imageRep)
    guard let data = imageRep.representation(using: .png, properties: [:]) else {
      throw NSError(
        domain: "MapLocalEditorVisualFixture",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG"],
      )
    }
    try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("map-local-editor-\(name).png"))
    window.orderOut(nil)
  }
}
#endif
