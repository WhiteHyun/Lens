import SwiftUI

enum iOSColors {
  static let systemGroupedBackground: Color = .init(nsColor: NSColor(
    name: nil,
    dynamicProvider: { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(red: 0, green: 0, blue: 0, alpha: 1)
        : NSColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
    },
  ))

  static let secondarySystemGroupedBackground: Color = .init(nsColor: NSColor(
    name: nil,
    dynamicProvider: { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
        : NSColor(red: 1, green: 1, blue: 1, alpha: 1)
    },
  ))
}

extension iOSSettingsMockup {
  func phoneFrame(@ViewBuilder content: () -> some View) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text("9:41")
          .font(.system(size: 10, weight: .semibold, design: .rounded))
        Spacer()
        HStack(spacing: 4) {
          Image(systemName: "cellularbars")
          Image(systemName: "wifi")
          Image(systemName: "battery.75percent")
        }
        .font(.system(size: 9))
      }
      .foregroundStyle(.primary)
      .padding(.horizontal, 14)
      .padding(.top, 6)
      .padding(.bottom, 2)
      .background(iOSColors.systemGroupedBackground)
      .zIndex(1)

      content()
        .frame(maxHeight: .infinity, alignment: .top)
    }
    .frame(width: 220, height: 380)
    .background(iOSColors.systemGroupedBackground)
    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 24, style: .continuous)
        .stroke(.quaternary, lineWidth: 1)
    }
    .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
  }

  func iOSScreen(
    title: Text,
    backTitle: Text?,
    @ViewBuilder content: () -> some View,
  ) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        if let backTitle {
          HStack(spacing: 2) {
            Image(systemName: "chevron.left")
              .font(.system(size: 10, weight: .semibold))
            backTitle
              .font(.system(size: 10))
          }
          .foregroundStyle(.blue)
        }
        Spacer()
      }
      .frame(height: 20)
      .padding(.horizontal, 10)

      title
        .font(.system(size: 16, weight: .bold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)

      VStack(spacing: 12) {
        content()
      }
      .padding(.horizontal, 10)
      .padding(.bottom, 12)
      .offset(y: -contentOffset)
      .animation(.easeInOut(duration: 0.8), value: contentOffset)
      .clipped()
    }
    .background(iOSColors.systemGroupedBackground)
  }

  func iOSSection(
    header: LocalizedStringResource? = nil,
    footer: LocalizedStringResource? = nil,
    @ViewBuilder content: () -> some View,
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if let header {
        Text(header)
          .font(.system(size: 7, weight: .regular))
          .foregroundStyle(.secondary)
          .padding(.leading, 6)
      }
      VStack(spacing: 0) {
        content()
      }
      .background(iOSColors.secondarySystemGroupedBackground)
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      if let footer {
        Text(footer)
          .font(.system(size: 6.5))
          .foregroundStyle(.secondary)
          .padding(.leading, 6)
      }
    }
  }

  func iOSRowBase(
    highlighted: Bool = false,
    @ViewBuilder content: () -> some View,
  ) -> some View {
    HStack(spacing: 6) {
      content()
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background {
      if highlighted {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(.blue.opacity(0.08))
          .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .stroke(.blue.opacity(0.3), lineWidth: 0.5)
          }
      }
    }
  }

  func iOSNavRow(label: LocalizedStringResource, detail: LocalizedStringResource? = nil, highlighted: Bool = false) -> some View {
    iOSRowBase(highlighted: highlighted) {
      Text(label).font(.system(size: 9))
      Spacer()
      if let detail {
        Text(detail)
          .font(.system(size: 9))
          .foregroundStyle(.secondary)
      }
      Image(systemName: "chevron.right")
        .font(.system(size: 7, weight: .semibold))
        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
    }
  }

  func iOSDetailRow(label: LocalizedStringResource, value: Text) -> some View {
    iOSRowBase {
      Text(label).font(.system(size: 9))
      Spacer()
      value
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
    }
  }

  func iOSToggleRow(label: Text, isOn: Bool, highlighted: Bool = false) -> some View {
    iOSRowBase(highlighted: highlighted) {
      label.font(.system(size: 9))
      Spacer()
      Capsule()
        .fill(isOn ? Color.green : Color.gray.opacity(0.3))
        .frame(width: 26, height: 16)
        .overlay(alignment: isOn ? .trailing : .leading) {
          Circle()
            .fill(.white)
            .shadow(radius: 1)
            .frame(width: 14, height: 14)
            .padding(.horizontal, 1)
        }
    }
  }

  func iOSIconRow(
    icon: String,
    iconBg: Color,
    label: Text,
    detail: Text? = nil,
    highlighted: Bool = false,
  ) -> some View {
    iOSRowBase(highlighted: highlighted) {
      Image(systemName: icon)
        .font(.system(size: 8))
        .foregroundStyle(.white)
        .frame(width: 18, height: 18)
        .background(iconBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      label.font(.system(size: 9))
      Spacer()
      if let detail {
        detail
          .font(.system(size: 8))
          .foregroundStyle(.secondary)
      }
      Image(systemName: "chevron.right")
        .font(.system(size: 7, weight: .semibold))
        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
    }
  }

  func iOSInputRow(label: LocalizedStringResource, placeholder: LocalizedStringResource, highlighted: Bool = false) -> some View {
    iOSRowBase(highlighted: highlighted) {
      Text(label)
        .font(.system(size: 9))
        .frame(width: 40, alignment: .leading)
      Text(placeholder)
        .font(.system(size: 9))
        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
      Spacer()
    }
  }

  func iOSSegmentRow(options: [String], selected: Int) -> some View {
    HStack(spacing: 1) {
      ForEach(Array(options.enumerated()), id: \.offset) { index, option in
        Text(option)
          .font(.system(size: 8, weight: index == selected ? .semibold : .regular))
          .frame(maxWidth: .infinity)
          .padding(.vertical, 5)
          .background(
            index == selected ? AnyShapeStyle(.background) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous),
          )
          .shadow(color: index == selected ? .black.opacity(0.06) : .clear, radius: 1, y: 1)
      }
    }
    .padding(2)
    .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
  }

  func iOSWiFiRow(name: String, connected: Bool, highlighted: Bool = false) -> some View {
    iOSRowBase(highlighted: highlighted) {
      if connected {
        Image(systemName: "checkmark")
          .font(.system(size: 8, weight: .bold))
          .foregroundStyle(.blue)
          .frame(width: 12)
      } else {
        Spacer().frame(width: 12)
      }
      Text(name).font(.system(size: 9))
      Spacer()
      if connected {
        Image(systemName: "info.circle")
          .font(.system(size: 11))
          .foregroundStyle(.blue)
      }
      Image(systemName: "lock.fill")
        .font(.system(size: 6))
        .foregroundStyle(.secondary)
      Image(systemName: "wifi")
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
    }
  }

  func iOSDialogButton(label: LocalizedStringResource, style: DialogButtonStyle, highlighted: Bool) -> some View {
    Text(label)
      .font(.system(size: 10, weight: style == .prominent ? .semibold : .regular))
      .foregroundStyle(style == .cancel ? Color.secondary : Color.blue)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 7)
      .background(
        highlighted ? Color.blue.opacity(0.12) : Color.gray.opacity(0.06),
        in: RoundedRectangle(cornerRadius: 8, style: .continuous),
      )
      .overlay {
        if highlighted {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(.blue.opacity(0.4), lineWidth: 1)
        }
      }
  }

  func tapIndicator(_ text: LocalizedStringResource) -> some View {
    HStack(spacing: 4) {
      Image(systemName: "hand.tap.fill")
        .font(.system(size: 9))
        .symbolEffect(.pulse.wholeSymbol)
      Text(text)
        .font(.system(size: 8, weight: .medium))
    }
    .foregroundStyle(.blue)
    .padding(.horizontal, 10)
    .padding(.vertical, 4)
    .background(.blue.opacity(0.08), in: Capsule())
    .padding(.top, 6)
    .opacity(tapHintVisible ? 1 : 0)
  }

  var scrollIndicator: some View {
    HStack(spacing: 3) {
      Image(systemName: "chevron.compact.down")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary.opacity(0.5))
    }
    .padding(.vertical, 2)
    .opacity(contentOffset == 0 ? 1 : 0)
    .animation(.easeOut(duration: 0.3), value: contentOffset)
  }
}

extension iOSSettingsMockup {
  enum DialogButtonStyle { case prominent, cancel }
}
