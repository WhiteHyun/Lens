#!/usr/bin/env swift

import AppKit
import WebKit

let pointSize: CGSize = .init(width: 660, height: 420)
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let assetsURL = scriptURL.deletingLastPathComponent().appendingPathComponent("assets")
let pageURL = assetsURL.appendingPathComponent("dmg-background.html")

var previewURL: URL?
var previewApp = "/Applications/Lens.app"
let arguments: Array = .init(CommandLine.arguments.dropFirst())
if !arguments.isEmpty {
  guard arguments[0] == "--preview", (2 ... 3).contains(arguments.count) else {
    let usage = """
      Usage: swift scripts/render-dmg-background.swift
             swift scripts/render-dmg-background.swift --preview <out.png> [Lens.app]

      """
    FileHandle.standardError.write(Data(usage.utf8))
    exit(64)
  }
  previewURL = URL(fileURLWithPath: arguments[1])
  if arguments.count == 3 {
    previewApp = arguments[2]
  }
}

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(1)
}

func bitmap(_ size: CGSize, scale: CGFloat, draw: () -> Void) -> NSBitmapImageRep {
  guard
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: Int(size.width * scale),
      pixelsHigh: Int(size.height * scale),
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0,
    )?.retagging(with: .sRGB)
  else { fail("Could not create a bitmap") }
  rep.size = size
  guard let context = NSGraphicsContext(bitmapImageRep: rep) else { fail("Could not create a context") }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  context.imageInterpolation = .high
  draw()
  NSGraphicsContext.restoreGraphicsState()
  return rep
}

func write(_ rep: NSBitmapImageRep, to url: URL) {
  guard let data = rep.representation(using: .png, properties: [:]) else { fail("Could not encode \(url.path)") }
  do { try data.write(to: url) } catch { fail("Could not write \(url.path): \(error)") }
  FileHandle.standardOutput.write(Data("Wrote \(url.path) (\(rep.pixelsWide) × \(rep.pixelsHigh))\n".utf8))
}

func drawFinderItems(appPath: String, dark: Bool, origin: CGPoint) {
  let items: [(String, String, CGFloat)] = [
    (appPath, "Lens", 165),
    ("/Applications", "Applications", 495),
  ]
  for (path, name, centerX) in items {
    let icon = NSWorkspace.shared.icon(forFile: path)
    let iconRect = CGRect(
      x: origin.x + centerX - 56,
      y: origin.y + pointSize.height - 205 - 56,
      width: 112,
      height: 112,
    )
    icon.draw(in: iconRect)
    let shadow = NSShadow()
    shadow.shadowColor = dark ? NSColor.black.withAlphaComponent(0.6) : .clear
    shadow.shadowBlurRadius = 2
    shadow.shadowOffset = CGSize(width: 0, height: -1)
    let text = NSAttributedString(string: name, attributes: [
      .font: NSFont.systemFont(ofSize: 12),
      .foregroundColor: dark ? NSColor.white : NSColor.black,
      .shadow: shadow,
    ])
    let size = text.size()
    text.draw(at: CGPoint(
      x: origin.x + centerX - size.width / 2,
      y: origin.y + pointSize.height - 279 - size.height / 2,
    ))
  }
}

// swiftlint:disable implicitly_unwrapped_optional
final class Renderer: NSObject, WKNavigationDelegate {
  let webView: WKWebView
  let window: NSWindow

  override init() {
    let frame = CGRect(x: 0, y: 0, width: pointSize.width * 2, height: pointSize.height * 2)
    webView = WKWebView(frame: frame)
    window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    super.init()
    window.contentView = webView
    window.setFrameOrigin(CGPoint(x: -10000, y: -10000))
    window.orderBack(nil)
    webView.navigationDelegate = self
    webView.loadFileURL(pageURL, allowingReadAccessTo: assetsURL)
  }

  func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) {
    fail("Could not load the page: \(error)")
  }

  func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
    fail("Could not open \(pageURL.path): \(error)")
  }

  func webViewWebContentProcessDidTerminate(_: WKWebView) {
    fail("The web content process stopped while rendering")
  }

  func webView(_: WKWebView, didFinish _: WKNavigation!) {
    let script = """
      await document.fonts.ready;
      const wanted = ['600 27px Geist', '400 10px "Geist Mono"', 'italic 400 30px "Instrument Serif"'];
      // load() resolves with the faces it found. check() is no use here: it is true for a family
      // that has no face at all, which is the case when the stylesheet itself did not load.
      const faces = await Promise.all(wanted.map((font) => document.fonts.load(font).catch(() => [])));
      return wanted.filter((font, index) => faces[index].length === 0).join(', ');
      """
    webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
      switch result {
      case let .failure(error):
        fail("Could not check the typefaces: \(error)")
      case let .success(value):
        if let missing = value as? String, !missing.isEmpty {
          fail("These typefaces did not load (is the network reachable?): \(missing)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.snapshot() }
      }
    }
  }

  // WebKit: can refuse a snapshot of a page it has only just laid out.
  func snapshot(attemptsLeft: Int = 8) {
    let configuration = WKSnapshotConfiguration()
    configuration.rect = webView.bounds
    webView.takeSnapshot(with: configuration) { image, error in
      guard let image else {
        guard attemptsLeft > 1 else { fail("Could not take the snapshot: \(String(describing: error))") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.snapshot(attemptsLeft: attemptsLeft - 1) }
        return
      }
      let whole = CGRect(origin: .zero, size: pointSize)
      if let previewURL {
        let gap: CGFloat = 24
        let size = CGSize(width: pointSize.width * 2 + gap * 3, height: pointSize.height + gap * 2)
        write(bitmap(size, scale: 2) {
          NSColor(white: 0.5, alpha: 1).setFill()
          CGRect(origin: .zero, size: size).fill()
          for (index, dark) in [false, true].enumerated() {
            let origin = CGPoint(x: gap + CGFloat(index) * (pointSize.width + gap), y: gap)
            image.draw(in: CGRect(origin: origin, size: pointSize))
            drawFinderItems(appPath: previewApp, dark: dark, origin: origin)
            NSColor(white: 0.5, alpha: 1).setFill()
            CGRect(x: origin.x, y: origin.y, width: pointSize.width, height: 32).fill()
          }
        }, to: previewURL)
      } else {
        for (name, scale) in [("dmg-background.png", CGFloat(1)), ("dmg-background@2x.png", CGFloat(2))] {
          write(bitmap(pointSize, scale: scale) { image.draw(in: whole) }, to: assetsURL.appendingPathComponent(name))
        }
      }
      exit(0)
    }
  }
}

let application: NSApplication = .shared
application.setActivationPolicy(.accessory)
let renderer: Renderer = .init()
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { fail("Timed out while rendering") }
application.run()
