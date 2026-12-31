import SwiftUI

public struct IntroMaterialView: View {
  let frame: IntroTimeline.Frame

  public var body: some View {
    GeometryReader { geometry in
      ZStack {
        material(size: geometry.size, orb: false)
          .blur(radius: 75)
          .opacity(frame.backgroundOpacity)

        ZStack {
          if frame.orbOpacity > 0 {
            material(size: geometry.size, orb: true)
              .blur(radius: 30)
              .opacity(frame.orbOpacity)
              .scaleEffect(frame.orbScale)
          }
          Rectangle()
            .fill(.white)
            .colorEffect(ShaderLibrary.lensWelcomeGrain(.float(frame.elapsed)))
        }
        .mask {
          ZStack {
            RadialGradient(
              colors: [.black, .clear],
              center: .center,
              startRadius: 0,
              endRadius: max(0.001, frame.maskRadius),
            )
            .blur(radius: 20)
            if frame.orbOpacity > 0 {
              IntroOrbSilhouette(time: frame.elapsed)
                .fill(.black)
                .frame(width: 300, height: 300)
                .scaleEffect(frame.blobScale)
                .opacity(frame.orbOpacity)
                .rotationEffect(.degrees(frame.orbRotation))
                .blur(radius: 50)
            }
          }
        }
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
      .clipped()
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func material(size: CGSize, orb: Bool) -> some View {
    Rectangle()
      .fill(.white)
      .colorEffect(ShaderLibrary.lensWelcomeMaterial(
        .float2(size),
        .float(frame.elapsed),
        .float(orb ? 1 : 0),
      ))
  }
}

private nonisolated struct IntroOrbSilhouette: Shape {
  let time: Double

  func path(in rect: CGRect) -> Path {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let radius = min(rect.width, rect.height) * 0.39
    let phase = time * .pi * 2 / IntroTimeline.orbLoopDuration
    var path = Path()
    for index in 0 ... 160 {
      let angle = Double(index) / 160 * .pi * 2
      let wave = 1 + 0.12 * sin(3 * angle + phase) + 0.07 * cos(5 * angle - phase)
      let point = CGPoint(
        x: center.x + cos(angle) * radius * wave,
        y: center.y + sin(angle) * radius * wave,
      )
      if index == 0 {
        path.move(to: point)
      } else {
        path.addLine(to: point)
      }
    }
    path.closeSubpath()
    return path
  }
}
