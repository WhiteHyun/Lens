import DesignTokens
import MotionUI
import OnboardingIntroUI
import SwiftUI
import TooltipUI
import UniformTypeIdentifiers

public struct WelcomeStepContent: View {
  public init() {
  }

  private static let memberName = NSFullUserName().isEmpty ? "Lens Member" : NSFullUserName()

  @State private var emblemVariant: Int = CardEmblem.dealt(for: WelcomeStepContent.memberName)
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  @State private var showsConfetti = false

  public var body: some View {
    #if DEBUG
    if ProcessInfo.processInfo.environment["LENS_CARD_EMBLEM"] == "grid" {
      EmblemSheet()
    } else {
      content
    }
    #else
    content
    #endif
  }

  private var content: some View {
    ZStack {
      if showsConfetti, !reduceMotion {
        ConfettiBurst()
          .accessibilityHidden(true)
      }

      VStack(spacing: 16) {
        ReflectiveLensCard(fullName: Self.memberName, emblemVariant: emblemVariant)
          .frame(width: 240, height: 340)

        HStack(spacing: 22) {
          if let card = shareableCard() {
            ShareLink(item: card.item, preview: SharePreview("Lens Card", image: card.preview)) {
              Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(.pressableBacked)
            .lensTooltip("Share your Lens Card")
          }
          cardControl("square.and.arrow.down", help: String(localized: "Save your Lens Card as a PNG"), action: saveCard)
          cardControl("dice", help: String(localized: "Deal a different emblem"), action: shuffleEmblem)
        }
        .foregroundStyle(Color.lensTextTertiary)
      }
      .padding(30)
    }
    .task {
      guard !reduceMotion else { return }
      do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
      guard !reduceMotion else { return }
      showsConfetti = true
      do { try await Task.sleep(for: .seconds(3.8)) } catch { return }
      showsConfetti = false
    }
    .onChange(of: reduceMotion) { _, reduced in
      if reduced {
        showsConfetti = false
      }
    }
    #if DEBUG
    .task { await runDebugHooks() }
    #endif
  }

  private func cardControl(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 14, weight: .medium))
    }
    .buttonStyle(.pressableBacked)
    .lensTooltip(verbatim: help)
  }

  private func shuffleEmblem() {
    var next = emblemVariant
    while next == emblemVariant {
      next = Int.random(in: 0 ..< CardEmblem.variantCount)
    }
    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { emblemVariant = next }
  }

  @MainActor
  private func saveCard() {
    guard let png = renderPNG() else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Lens Card"
    Task {
      if await panel.begin() == .OK, let url = panel.url {
        try? png.write(to: url)
      }
    }
  }

  @MainActor
  private func renderCardImage() -> CGImage? {
    let cream = Color(appHex: "#FBF8EA") ?? .white
    let ink = Color(appHex: "#5B3FB0") ?? .purple
    let face = ReflectiveLensCard(fullName: Self.memberName, emblemVariant: emblemVariant)
      .cardFace(cream: cream, ink: ink)
      .frame(width: 240, height: 340)
    let renderer = ImageRenderer(content: face)
    renderer.scale = 3
    renderer.isOpaque = false
    return renderer.cgImage
  }

  @MainActor
  private func renderPNG() -> Data? {
    guard let image = renderCardImage() else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }

  @MainActor
  private func shareableCard() -> (item: LensCardTransfer, preview: Image)? {
    guard
      let image = renderCardImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { return nil }
    let preview = Image(nsImage: NSImage(cgImage: image, size: NSSize(width: 240, height: 340)))
    return (LensCardTransfer(png: png), preview)
  }

  #if DEBUG
  private func runDebugHooks() async {
    if let path = ProcessInfo.processInfo.environment["LENS_CARD_EXPORT"] {
      try? renderPNG()?.write(to: URL(fileURLWithPath: path))
    }
    if ProcessInfo.processInfo.environment["LENS_CARD_SHUFFLE"] == "auto" {
      try? await Task.sleep(for: .seconds(1.2))
      shuffleEmblem()
    }
  }
  #endif
}

private struct LensCardTransfer: Transferable {
  let png: Data

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .png) { $0.png }
      .suggestedFileName("Lens Card.png")
  }
}

struct ReflectiveLensCard: View {
  let fullName: String
  let emblemVariant: Int

  @State private var tiltX: Double = 0
  @State private var tiltY: Double = 0
  @State private var hovering = false
  @State private var redealScale: CGFloat = 1
  @State private var hasAppeared = false
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
  @Environment(\.ambientMotion) private var ambientMotion

  private var reduceMotion: Bool {
    SetupMotion.prefersReducedMotion(systemPreference: systemReduceMotion)
  }

  private let role = "Traffic Director"
  fileprivate static let artHexes = ["#5B3FB0", "#C026D3", "#E8915B"]

  private var intensity: Double {
    min(sqrt(tiltX * tiltX + tiltY * tiltY) / 16, 1)
  }

  var body: some View {
    let cream = Color(appHex: "#FBF8EA") ?? .white
    let ink = Color(appHex: "#5B3FB0") ?? .purple

    GeometryReader { geo in
      cardBody(cream: cream, ink: ink, reduceMotion: reduceMotion)
        .overlay { glare }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(.white.opacity(0.5), lineWidth: 1)
            .blendMode(.overlay)
        }
        .rotation3DEffect(.degrees(reduceMotion ? 0 : tiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        .rotation3DEffect(.degrees(reduceMotion ? 0 : tiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .shadow(color: .black.opacity(0.18 + intensity * 0.12), radius: 22, y: 14)
        .scaleEffect(reduceMotion ? 1 : redealScale * (hovering ? 1.1 : 1))
        .contentShape(Rectangle())
        .onContinuousHover { phase in
          guard !reduceMotion else { return }
          switch phase {
          case let .active(point):
            hovering = true
            tilt(to: point, in: geo.size)

          case .ended:
            hovering = false
            springBack()
          }
        }
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { value in
              guard !reduceMotion else { return }
              withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.7)) {
                tiltX = (-value.translation.height / 8).clampedTilt(20)
                tiltY = (value.translation.width / 8).clampedTilt(20)
              }
            }
            .onEnded { _ in springBack() }
        )
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.95, blendDuration: 0.1), value: hovering)
        .task(id: emblemVariant) {
          guard hasAppeared else { hasAppeared = true; return }
          guard !reduceMotion else { return }
          withAnimation(SetupMotion.title) { redealScale = 0.93 }
          do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
          withAnimation(reduceMotion ? nil : SetupMotion.title) { redealScale = 1 }
        }
        .onChange(of: reduceMotion) { _, reduced in
          if reduced {
            tiltX = 0
            tiltY = 0
            redealScale = 1
            hovering = false
          }
        }
    }
  }

  fileprivate func cardFace(cream: Color, ink: Color) -> some View {
    cardBody(cream: cream, ink: ink, reduceMotion: true)
      .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
  }

  private func tilt(to point: CGPoint, in size: CGSize) {
    let nx = (point.x / max(size.width, 1)) - 0.5
    let ny = (point.y / max(size.height, 1)) - 0.5
    withAnimation(.spring(response: 0.3, dampingFraction: 0.95, blendDuration: 0.1)) {
      tiltX = (-ny * 24).clampedTilt(14)
      tiltY = (nx * 24).clampedTilt(16)
    }
  }

  private func springBack() {
    guard !reduceMotion else { return }
    withAnimation(.spring(response: 0.3, dampingFraction: 0.95, blendDuration: 0.1)) {
      tiltX = 0
      tiltY = 0
    }
  }

  private func cardBody(cream: Color, ink: Color, reduceMotion: Bool) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      art(cream: cream, reduceMotion: reduceMotion)
        .frame(height: 178)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

      VStack(alignment: .leading, spacing: 4) {
        Text(fullName)
          .font(.system(size: 19, weight: .bold))
          .foregroundStyle(ink)
        Text(role)
          .font(.system(size: 11, weight: .medium, design: .monospaced))
          .foregroundStyle(ink.opacity(0.7))
      }

      Spacer(minLength: 0)

      HStack {
        HStack(spacing: 6) {
          Text("LENS").font(.system(size: 9, weight: .bold))
          Text("//").font(.system(size: 9, weight: .bold)).opacity(0.5)
          Text(Date.now.formatted(.dateTime.month(.abbreviated).day().year()))
            .font(.system(size: 9, weight: .medium))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(ink.opacity(0.4), lineWidth: 1))

        Spacer()

        Text("JOURNEY")
          .font(.system(size: 9, weight: .bold))
          .foregroundStyle(ink)
      }
    }
    .padding(16)
    .background(cream)
  }

  private var glare: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      ZStack {
        blob(colors: [.white, .clear], size: w * 0.9)
          .offset(x: -tiltY * 6, y: -tiltX * 6)
          .blendMode(.overlay)
        blob(colors: [Color(appHex: "#8FB2FF") ?? .blue, .clear], size: w * 0.7)
          .offset(x: -tiltY * 10 + w * 0.18, y: -tiltX * 10 - h * 0.12)
          .blendMode(.softLight)
      }
      .opacity(0.25 + intensity * 0.75)
      .allowsHitTesting(false)
    }
  }

  private func blob(colors: [Color], size: CGFloat) -> some View {
    Circle()
      .fill(RadialGradient(colors: colors, center: .center, startRadius: 0, endRadius: size / 2))
      .frame(width: size, height: size)
      .blur(radius: 28)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func art(cream: Color, reduceMotion: Bool) -> some View {
    TimelineView(
      .animation(minimumInterval: 1 / 30, paused: reduceMotion || !ambientMotion.isRunning)
    ) { context in
      let t = reduceMotion ? 0 : ambientMotion.time(at: context.date) * 0.22
      let dx = cos(t) * 0.55
      let dy = sin(t) * 0.55
      LinearGradient(
        colors: Self.artHexes.map { Color(appHex: $0) ?? .purple },
        startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 + dy),
        endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 - dy),
      )
    }
    .overlay {
      ZStack {
        CardEmblem(variant: emblemVariant, cream: cream)
          .id(emblemVariant)
          .transition(.opacity)
      }
    }
  }
}

struct CardEmblem: View {
  let variant: Int
  let cream: Color

  static let variantCount = 9

  static func dealt(for name: String) -> Int {
    #if DEBUG
    if let raw = ProcessInfo.processInfo.environment["LENS_CARD_EMBLEM"], let forced = Int(raw) {
      return ((forced % variantCount) + variantCount) % variantCount
    }
    #endif
    var hash: UInt64 = 5381
    for byte in name.utf8 {
      hash = hash &* 33 &+ UInt64(byte)
    }
    return Int(hash % UInt64(variantCount))
  }

  var body: some View {
    Canvas { context, size in
      if variant.isMultiple(of: Self.variantCount) {
        let markSize = CGSize(width: size.width * 0.76, height: size.height * 0.76)
        context.translateBy(x: (size.width - markSize.width) / 2, y: (size.height - markSize.height) / 2)
        for pane in LensMark.panes(in: markSize) {
          context.fill(pane, with: .color(cream))
        }
      } else {
        context.stroke(
          Self.path(variant: variant, in: size),
          with: .color(cream),
          style: StrokeStyle(lineWidth: size.width * 0.115, lineJoin: .round),
        )
      }
    }
    .allowsHitTesting(false)
  }

  private static func path(variant: Int, in size: CGSize) -> Path {
    let w = size.width
    let h = size.height
    let bleed = w * 0.1
    var p = Path()

    switch ((variant % variantCount) + variantCount) % variantCount {
    case 1:
      let r = w * 0.20
      let gap = w * 0.09
      p.addEllipse(in: CGRect(x: w * 0.5 - r, y: h * 0.5 - r, width: r * 2, height: r * 2))
      p.move(to: CGPoint(x: w * 0.5, y: -bleed))
      p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.5 - r - gap))
      p.move(to: CGPoint(x: w * 0.5, y: h + bleed))
      p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.5 + r + gap))
      p.move(to: CGPoint(x: -bleed, y: h * 0.5))
      p.addLine(to: CGPoint(x: w * 0.5 - r - gap, y: h * 0.5))
      p.move(to: CGPoint(x: w + bleed, y: h * 0.5))
      p.addLine(to: CGPoint(x: w * 0.5 + r + gap, y: h * 0.5))

    case 2:
      p.move(to: CGPoint(x: w * 0.36, y: -bleed))
      p.addArc(
        tangent1End: CGPoint(x: w * 0.36, y: h * 0.52),
        tangent2End: CGPoint(x: w + bleed, y: h * 0.98),
        radius: w * 0.16,
      )
      p.addLine(to: CGPoint(x: w + bleed, y: h * 0.98))

    case 3:
      let r = w * 0.17
      p.move(to: CGPoint(x: -bleed, y: h * 0.30))
      p.addArc(
        tangent1End: CGPoint(x: w * 0.62, y: h * 0.30),
        tangent2End: CGPoint(x: w * 0.62, y: h * 0.70),
        radius: r,
      )
      p.addArc(
        tangent1End: CGPoint(x: w * 0.62, y: h * 0.70),
        tangent2End: CGPoint(x: w + bleed, y: h * 0.70),
        radius: r,
      )
      p.addLine(to: CGPoint(x: w + bleed, y: h * 0.70))

    case 4:
      p.move(to: CGPoint(x: w * 0.5, y: h * 0.10))
      p.addQuadCurve(
        to: CGPoint(x: w * 0.5, y: h * 0.90),
        control: CGPoint(x: w * 0.06, y: h * 0.5),
      )
      p.addQuadCurve(
        to: CGPoint(x: w * 0.5, y: h * 0.10),
        control: CGPoint(x: w * 0.94, y: h * 0.5),
      )
      p.closeSubpath()

    case 5:
      for sy in [-1.0, 1.0] {
        p.move(to: CGPoint(x: -bleed, y: h * 0.5))
        p.addArc(
          tangent1End: CGPoint(x: w * 0.48, y: h * 0.5),
          tangent2End: CGPoint(x: w + bleed, y: h * 0.5 + sy * h * 0.42),
          radius: w * 0.17,
        )
        p.addLine(to: CGPoint(x: w + bleed, y: h * 0.5 + sy * h * 0.42))
      }

    case 6:
      let r = h * 0.55
      p.move(to: CGPoint(x: 0, y: h - r))
      p.addArc(
        tangent1End: CGPoint(x: r, y: h - r),
        tangent2End: CGPoint(x: r, y: h),
        radius: r,
      )
      p.move(to: CGPoint(x: w - r, y: 0))
      p.addArc(
        tangent1End: CGPoint(x: w - r, y: r),
        tangent2End: CGPoint(x: w, y: r),
        radius: r,
      )

    case 7:
      p.move(to: CGPoint(x: w * 0.64, y: -bleed))
      p.addLine(to: CGPoint(x: w * 0.64, y: h + bleed))
      p.move(to: CGPoint(x: -bleed, y: h * 0.36))
      p.addLine(to: CGPoint(x: w + bleed, y: h * 0.36))

    default:
      let r = w * 0.20
      let center = CGPoint(x: w * 0.44, y: h * 0.42)
      p.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
      p.move(to: CGPoint(x: center.x + r * 0.72, y: center.y + r * 0.72))
      p.addLine(to: CGPoint(x: w + bleed, y: center.y + r * 0.72 + (w + bleed - center.x - r * 0.72)))
    }
    return p
  }
}

extension Double {
  fileprivate func clampedTilt(_ limit: Double) -> Double {
    Swift.min(Swift.max(self, -limit), limit)
  }
}

#if DEBUG

private struct EmblemSheet: View {
  var body: some View {
    let cream = Color(appHex: "#FBF8EA") ?? .white
    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
      ForEach(0 ..< 3, id: \.self) { row in
        GridRow {
          ForEach(0 ..< 3, id: \.self) { column in
            let variant = row * 3 + column
            if variant < CardEmblem.variantCount {
              LinearGradient(
                colors: ReflectiveLensCard.artHexes.map { Color(appHex: $0) ?? .purple },
                startPoint: .topLeading,
                endPoint: .bottomTrailing,
              )
              .overlay { CardEmblem(variant: variant, cream: cream) }
              .frame(width: 150, height: 128)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
              .overlay(alignment: .topLeading) {
                Text(String(format: "%02d", variant + 1))
                  .font(.system(size: 10, weight: .bold, design: .monospaced))
                  .foregroundStyle(cream)
                  .padding(5)
              }
            }
          }
        }
      }
    }
    .padding(24)
  }
}
#endif

private struct ConfettiBurst: View {
  private struct Piece: Identifiable {
    let id: UUID = .init()
    let hex: String
    let angle: Double
    let speed: Double
    let spin: Double
    let size: CGFloat
    let delay: Double
  }

  private static let palette = [
    "#F27349",
    "#F5669E",
    "#4DC78D",
    "#5290F2",
    "#996BF2",
    "#F2C74D",
  ]

  private let pieces: [Piece] = (0 ..< 26).map { i in
    let frac = Double(i) / 26
    let angle = -Double.pi * (0.18 + 0.64 * frac) - 0.1 * sin(Double(i) * 1.7)
    return Piece(
      hex: palette[i % palette.count],
      angle: angle,
      speed: 520 + 260 * abs(sin(Double(i) * 2.3)),
      spin: (i.isMultiple(of: 2) ? 1 : -1) * (220 + 160 * Double(i % 5)),
      size: i.isMultiple(of: 3) ? 7 : 6,
      delay: 0.012 * Double(i),
    )
  }

  @State private var start: Date?

  var body: some View {
    GeometryReader { geo in
      let cx = geo.size.width / 2
      let cy = geo.size.height * 0.52
      let gravity = 1500.0

      TimelineView(.animation) { context in
        let elapsed = start.map { context.date.timeIntervalSince($0) } ?? 0
        ZStack {
          ForEach(pieces) { piece in
            let t = max(0, elapsed - piece.delay)
            let vx = cos(piece.angle) * piece.speed
            let vy = sin(piece.angle) * piece.speed
            let x = cx + vx * t
            let y = cy + vy * t + 0.5 * gravity * t * t
            RoundedRectangle(cornerRadius: 1.5)
              .fill(Color(appHex: piece.hex) ?? .pink)
              .frame(width: piece.size, height: piece.size * 1.7)
              .rotationEffect(.degrees(piece.spin * t))
              .position(x: x, y: y)
              .opacity(t <= 0 ? 0 : max(0, 1 - t / 3.4))
          }
        }
      }
    }
    .allowsHitTesting(false)
    .onAppear { start = Date() }
  }
}

#Preview {
  WelcomeStepContent()
    .frame(width: 1040, height: 660)
}
