import SwiftUI

extension AndroidSettingsMockup {
  func phoneFrame(@ViewBuilder content: () -> some View) -> some View {
    VStack(spacing: 0) {
      ZStack {
        Circle()
          .fill(.black.opacity(0.85))
          .frame(width: 7, height: 7)
        HStack {
          Text("9:41")
            .font(.system(size: 9, weight: .medium))
          Spacer()
          HStack(spacing: 3) {
            Image(systemName: "wifi")
            Image(systemName: "cellularbars")
            Image(systemName: "battery.75percent")
          }
          .font(.system(size: 8))
        }
      }
      .padding(.horizontal, 14)
      .padding(.top, 7)
      .padding(.bottom, 3)
      .background(AndroidColors.surface)
      .zIndex(1)

      content()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

      Capsule()
        .fill(.primary.opacity(0.55))
        .frame(width: 56, height: 3)
        .padding(.vertical, 5)
    }
    .frame(width: Self.phoneSize.width, height: Self.phoneSize.height)
    .background(AndroidColors.surface)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .stroke(.quaternary, lineWidth: 1)
    }
    .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
  }

  func androidScreen(
    title: LocalizedStringResource,
    showsBack: Bool = true,
    trailingIcon: String? = nil,
    @ViewBuilder content: () -> some View,
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        if showsBack {
          Image(systemName: "arrow.left")
            .font(.system(size: 10, weight: .medium))
        }
        Spacer()
        if let trailingIcon {
          Image(systemName: trailingIcon)
            .font(.system(size: 10, weight: .medium))
            .padding(5)
            .androidHighlight(true, cornerRadius: 12)
        }
      }
      .frame(height: 24)
      .padding(.horizontal, 12)

      Text(title)
        .font(.system(size: 17))
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)

      VStack(spacing: 2) {
        content()
      }
      .padding(.horizontal, 8)
      .offset(y: -contentOffset)
      .animation(.easeInOut(duration: 0.8), value: contentOffset)
      .clipped()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AndroidColors.surface)
  }

  func androidRow(
    icon: String? = nil,
    title: Text,
    subtitle: Text? = nil,
    highlighted: Bool = false,
    @ViewBuilder trailing: () -> some View = { EmptyView() },
  ) -> some View {
    HStack(spacing: 9) {
      if let icon {
        Image(systemName: icon)
          .font(.system(size: 9))
          .foregroundStyle(AndroidColors.primary)
          .frame(width: 22, height: 22)
          .background(AndroidColors.primary.opacity(0.12), in: Circle())
      }
      VStack(alignment: .leading, spacing: 1) {
        title
          .font(.system(size: 10))
        if let subtitle {
          subtitle
            .font(.system(size: 7.5))
            .foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 4)
      trailing()
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .frame(minHeight: 30)
    .androidHighlight(highlighted, cornerRadius: 12)
  }

  func androidToggle(isOn: Bool) -> some View {
    Capsule()
      .fill(isOn ? AndroidColors.primary : Color.secondary.opacity(0.3))
      .frame(width: 24, height: 14)
      .overlay(alignment: isOn ? .trailing : .leading) {
        Circle()
          .fill(isOn ? AndroidColors.onPrimary : .white)
          .frame(width: 10, height: 10)
          .padding(2)
      }
  }

  func androidField(label: LocalizedStringResource, value: String, highlighted: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(label)
        .font(.system(size: 6.5))
        .foregroundStyle(highlighted ? AndroidColors.primary : .secondary)
      Text(value)
        .font(.system(size: 9.5, design: .monospaced))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .overlay {
      RoundedRectangle(cornerRadius: 5, style: .continuous)
        .stroke(highlighted ? AndroidColors.primary : Color.secondary.opacity(0.5), lineWidth: highlighted ? 1.2 : 0.6)
    }
  }

  func androidTextButton(_ label: LocalizedStringResource, filled: Bool = false, highlighted: Bool = false) -> some View {
    Text(label)
      .font(.system(size: 9, weight: .medium))
      .foregroundStyle(filled ? AndroidColors.onPrimary : AndroidColors.primary)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(filled ? AndroidColors.primary : .clear, in: Capsule())
      .padding(2)
      .androidHighlight(highlighted && !filled, cornerRadius: 14)
      .overlay {
        if highlighted, filled {
          Capsule().stroke(AndroidColors.primary.opacity(0.45), lineWidth: 1.5).padding(-1)
        }
      }
  }

  func tapIndicator(_ text: LocalizedStringResource) -> some View {
    HStack(spacing: 4) {
      Image(systemName: "hand.tap.fill")
        .font(.system(size: 9))
        .symbolEffect(.pulse.wholeSymbol, isActive: plays)
      Text(text)
        .font(.system(size: 8, weight: .medium))
        .multilineTextAlignment(.center)
    }
    .foregroundStyle(AndroidColors.primary)
    .padding(.horizontal, 10)
    .padding(.vertical, 4)
    .background(AndroidColors.primary.opacity(0.1), in: Capsule())
    .frame(maxWidth: .infinity)
    .padding(.top, 6)
    .opacity(tapHintVisible ? 1 : 0)
  }
}

extension View {
  func androidHighlight(_ highlighted: Bool, cornerRadius: CGFloat) -> some View {
    background(
      highlighted ? AndroidColors.primary.opacity(0.1) : .clear,
      in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
    )
    .overlay {
      if highlighted {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .stroke(AndroidColors.primary.opacity(0.5), lineWidth: 1)
      }
    }
  }
}
