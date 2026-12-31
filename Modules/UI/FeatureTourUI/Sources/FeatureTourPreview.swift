import DesignTokens
import OnboardingIntroUI
import SwiftUI

public struct FeatureTourPreview: View {
  let chapter: FeatureTourChapter
  let elapsed: TimeInterval
  let reduceMotion: Bool

  private var isWork: Bool {
    chapter == .spaces && elapsed >= 3
  }

  private var revealsDetail: Bool {
    elapsed >= 2 || chapter == .rules || chapter == .replay
  }

  private var ruleName: String {
    elapsed < 2.8 ? "Map Local" : elapsed < 5.6 ? "Rewrite" : "Breakpoints"
  }

  private var section: String {
    chapter == .rules ? ruleName : String(localized: "Traffic")
  }

  private var changeAnimation: Animation? {
    reduceMotion ? nil : .easeInOut(duration: 0.38)
  }

  public var body: some View {
    VStack(spacing: 0) {
      titleBar
      HStack(spacing: 0) {
        sidebar
          .frame(width: 124)
        VStack(spacing: 0) {
          traffic
          if revealsDetail {
            detail
              .transition(.opacity.combined(with: .offset(y: 14)))
          }
        }
        .background(Color.lensBackgroundDefault)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .padding([.trailing, .bottom], 7)
      }
    }
    .background(isWork ? Color.lensFillBrandWeak : Color.lensCanvas)
    .clipShape(RoundedRectangle(cornerRadius: 15))
    .overlay {
      RoundedRectangle(cornerRadius: 15)
        .strokeBorder(Color.lensBorderDefault, lineWidth: 1)
    }
    .overlay {
      if !reduceMotion {
        GeometryReader { geometry in
          Image(systemName: "cursorarrow")
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(Color.lensTextStrong)
            .shadow(color: Color.lensBackgroundDefault, radius: 2)
            .position(pointer(in: geometry.size))
        }
        .allowsHitTesting(false)
      }
    }
    .animation(changeAnimation, value: revealsDetail)
    .animation(changeAnimation, value: isWork)
    .animation(changeAnimation, value: ruleName)
    .animation(changeAnimation, value: chapter)
  }

  private var titleBar: some View {
    HStack(spacing: 5) {
      ForEach(0 ..< 3) { _ in
        Circle().fill(Color.lensTextQuaternary.opacity(0.4)).frame(width: 7, height: 7)
      }
      Spacer()
      LensMark().frame(width: 10, height: 12).foregroundStyle(Color.lensTextBrand)
      Text("Lens").font(.system(size: 10, weight: .semibold))
      Spacer()
      Image(systemName: "sidebar.left").font(.system(size: 10))
    }
    .foregroundStyle(Color.lensTextSecondary)
    .padding(.horizontal, 13)
    .frame(height: 30)
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        LensMark().frame(width: 15, height: 18).foregroundStyle(Color.lensTextBrand)
        VStack(alignment: .leading, spacing: 1) {
          Text(isWork ? "API Project" : "Personal").font(.system(size: 10, weight: .semibold))
          Text("Local Space").font(.system(size: 8)).foregroundStyle(Color.lensTextSecondary)
        }
      }
      .padding(.vertical, 8)

      nav(String(localized: "Traffic"), symbol: "waveform.path.ecg")
      Text("LIBRARY").font(.system(size: 7, weight: .semibold)).padding(.top, 9)
      nav(String(localized: "Sessions"), symbol: "clock")
      nav(String(localized: "Collections"), symbol: "folder")
      Text("RULES").font(.system(size: 7, weight: .semibold)).padding(.top, 9)
      nav("Breakpoints", symbol: "pause.circle")
      nav("Map Local", symbol: "doc")
      nav("Rewrite", symbol: "pencil")
      Spacer(minLength: 8)
      HStack(spacing: 5) {
        Circle().fill(Color.lensFillSuccess).frame(width: 5, height: 5)
        Text("Proxy Running").font(.system(size: 8, weight: .medium))
      }
      .padding(.bottom, 12)
      HStack(spacing: 12) {
        Circle().fill(Color.lensFillBrand).frame(width: isWork ? 5 : 8, height: isWork ? 5 : 8)
        Circle().fill(Color.lensTextSecondary).frame(width: isWork ? 8 : 5, height: isWork ? 8 : 5)
        Spacer()
        Image(systemName: "plus").font(.system(size: 10))
      }
    }
    .foregroundStyle(Color.lensTextPrimary)
    .padding(10)
    .padding(.bottom, 6)
  }

  private func nav(_ title: String, symbol: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).frame(width: 10)
      Text(title)
      Spacer(minLength: 0)
    }
    .font(.system(size: 9, weight: section == title ? .semibold : .regular))
    .padding(.horizontal, 6)
    .frame(height: 25)
    .background(section == title ? Color.lensFillBrandWeak : .clear, in: RoundedRectangle(cornerRadius: 5))
  }

  private var traffic: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "record.circle").foregroundStyle(Color.lensTextBrand)
        Label("Search traffic", systemImage: "magnifyingglass")
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(6)
          .background(Color.lensFillNeutralWeak, in: RoundedRectangle(cornerRadius: 5))
      }
      .font(.system(size: 9))
      .foregroundStyle(Color.lensTextSecondary)
      .padding(9)

      HStack {
        Text("METHOD · PATH")
        Spacer()
        Text("STATUS")
      }
      .font(.system(size: 7, weight: .semibold))
      .foregroundStyle(Color.lensTextTertiary)
      .padding(.horizontal, 10)
      .padding(.bottom, 5)

      ForEach(0 ..< 4) { index in
        HStack(spacing: 8) {
          Text(index == 2 ? "POST" : "GET")
            .font(.system(size: 8, weight: .bold, design: .monospaced))
            .foregroundStyle(Color.forHTTPMethod(index == 2 ? "POST" : "GET"))
            .frame(width: 29, alignment: .leading)
          Text(path(at: index))
            .font(.system(size: 9, design: .monospaced))
            .lineLimit(1)
          Spacer(minLength: 0)
          Text(chapter == .rules && ruleName == "Breakpoints" && index == 0 ? "Paused" : "200")
            .font(.system(size: 8, weight: .medium, design: .monospaced))
            .foregroundStyle(chapter == .rules && ruleName == "Breakpoints" && index == 0
              ? Color.lensTextWarning
              : Color.lensTextSuccess)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(index == 0 && revealsDetail ? Color.lensFillBrandWeak : .clear)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .opacity(elapsed >= Double(index) * 0.32 || chapter != .inspect ? 1 : 0)
      }
      if !revealsDetail {
        Spacer(minLength: 0)
      }
    }
    .foregroundStyle(Color.lensTextPrimary)
  }

  private var detail: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 7) {
        Text(detailTitle).font(.system(size: 11, weight: .semibold))
        Spacer(minLength: 0)
        Text(chapter == .rules ? ruleName : "GET")
          .font(.system(size: 8, weight: .medium))
          .foregroundStyle(Color.lensTextBrand)
          .padding(.horizontal, 6).padding(.vertical, 3)
          .background(Color.lensFillBrandWeak, in: Capsule())
      }
      if chapter == .replay {
        comparison
      } else {
        HStack(spacing: 14) {
          Text(chapter == .rules ? "Matching rule" : "Response")
          Text("Headers").foregroundStyle(Color.lensTextTertiary)
          Text("Body").foregroundStyle(Color.lensTextBrand)
        }
        .font(.system(size: 9, weight: .medium))
        Text(demoBody)
          .font(.system(size: 11, design: .monospaced))
          .lineSpacing(4)
          .foregroundStyle(Color.lensTextPrimary)
          .frame(maxWidth: .infinity, alignment: .leading)
        Spacer(minLength: 0)
        Label(detailCaption, systemImage: chapter == .rules ? "slider.horizontal.3" : "checkmark.circle.fill")
          .font(.system(size: 9))
          .foregroundStyle(chapter == .rules ? Color.lensTextBrand : Color.lensTextSuccess)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color.lensBackgroundFloated)
    .overlay(alignment: .top) { Divider() }
  }

  private var comparison: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 16) {
        Text("Request")
        Text("Response").foregroundStyle(Color.lensTextBrand)
        Text("Compare").foregroundStyle(Color.lensTextBrand)
      }
      .font(.system(size: 9, weight: .medium))
      HStack(alignment: .top, spacing: 8) {
        comparePane(String(localized: "Original"), value: "false", changed: false)
        comparePane(String(localized: "Replayed"), value: elapsed >= 3 ? "true" : "…", changed: elapsed >= 3)
      }
      Spacer(minLength: 0)
      Label(
        elapsed >= 3 ? "1 response value changed" : "Replaying sample request…",
        systemImage: elapsed >= 3 ? "arrow.left.arrow.right" : "arrow.clockwise",
      )
      .font(.system(size: 9))
      .foregroundStyle(Color.lensTextBrand)
    }
  }

  private func comparePane(_ title: String, value: String, changed: Bool) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(title).font(.system(size: 9, weight: .semibold))
      Text("{\n  \"ready\":\n  \(value)\n}")
        .font(.system(size: 11, design: .monospaced))
        .lineSpacing(3)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(changed ? Color.lensFillSuccessWeak : Color.lensFillNeutralWeak, in: RoundedRectangle(cornerRadius: 6))
  }

  private var detailTitle: String {
    chapter == .replay ? String(localized: "Replay & compare") : path(at: 0)
  }

  private var demoBody: String {
    if chapter == .rules {
      switch ruleName {
      case "Map Local": "GET /v1/profile\n   ↓ profile.json\n{ \"name\": \"Taylor\" }"
      case "Rewrite": String(localized: "Response body\n\"plan\": \"free\"\n   ↓\n\"plan\": \"pro\"")
      default: String(localized: "Response paused\n\nInspect → Edit → Continue")
      }
    } else {
      "{\n  \"name\": \"Taylor\",\n  \"ready\": true\n}"
    }
  }

  private var detailCaption: String {
    if chapter == .rules {
      ruleName == "Breakpoints"
        ? String(localized: "Decide when the response continues")
        : String(localized: "Rule applied to the sample response")
    } else {
      isWork ? String(localized: "A separate capture for this project") : "200 OK · application/json · 24 ms"
    }
  }

  private func path(at index: Int) -> String {
    let paths = isWork
      ? ["/api/builds/latest", "/api/projects", "/api/deploy", "/api/health"]
      : ["/v1/profile", "/v1/projects", "/v1/session", "/assets/logo.svg"]
    return paths[index]
  }

  private func pointer(in size: CGSize) -> CGPoint {
    let travel = min(max(elapsed / 2, 0), 1)
    let eased = travel * travel * (3 - 2 * travel)
    let destination =
      switch chapter {
      case .inspect: CGPoint(x: 0.58, y: 0.25)
      case .spaces: CGPoint(x: 0.085, y: 0.945)
      case .rules: CGPoint(x: 0.14, y: elapsed < 2.8 ? 0.54 : elapsed < 5.6 ? 0.61 : 0.48)
      case .replay: CGPoint(x: 0.78, y: 0.68)
      }
    return CGPoint(
      x: size.width * (0.88 + (destination.x - 0.88) * eased),
      y: size.height * (0.86 + (destination.y - 0.86) * eased),
    )
  }
}
