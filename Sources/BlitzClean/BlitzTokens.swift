import SwiftUI

enum BlitzType {
  static let largeTitle = Font.system(size: 24, weight: .semibold)
  static let title = Font.system(size: 17, weight: .semibold)
  static let headline = Font.system(size: 15, weight: .semibold)
  static let section = Font.system(size: 13, weight: .semibold)
  static let callout = Font.system(size: 13)
  static let rowTitle = Font.system(size: 13, weight: .medium)
  static let body = Font.system(size: 12)
  static let label = Font.system(size: 12, weight: .medium)
  static let caption = Font.system(size: 11)
  static let captionEmphasis = Font.system(size: 11, weight: .medium)
  static let numeric = Font.system(size: 12).monospacedDigit()
}

enum BlitzUI {
  static let mint = Color(red: 0.09, green: 1.0, blue: 0.65)
  static let lavender = mint
  static let warning = Color(red: 1.0, green: 0.72, blue: 0.22)
  static let recordRed = Color(red: 1.0, green: 0.27, blue: 0.27)
  static let canvasBackground = Color(red: 0.035, green: 0.035, blue: 0.043)
  static let panelBackground = Color(white: 0.105)
  static let sidebarBackground = panelBackground
  static let menuFill = Color(white: 0.13)
  static let panelStroke = Color.white.opacity(0.10)
  static let separator = Color.white.opacity(0.08)
  static let cardFill = Color.white.opacity(0.035)
  static let quietFill = Color.white.opacity(0.045)
  static let controlFill = Color.white.opacity(0.055)
  static let hoverFill = Color.white.opacity(0.075)
  static let selectedFill = Color.white.opacity(0.10)
  static let strongFill = Color.white.opacity(0.16)
  static let strongStroke = Color.white.opacity(0.22)
  static let primaryText = Color.white.opacity(0.92)
  static let supportingText = Color.white.opacity(0.72)
  static let secondaryText = Color.white.opacity(0.56)
  static let tertiaryText = Color.white.opacity(0.46)
  static let controlRadius: CGFloat = 8
  static let cardRadius: CGFloat = 12
  static let pagePadding: CGFloat = 28
  static let toolbarHeight: CGFloat = 52
  static let titleFont = BlitzType.largeTitle
  static let valueFont = Font.system(size: 32, weight: .medium)

  static func sectionLabel(_ title: String) -> some View {
    Text(title).font(BlitzType.captionEmphasis).foregroundStyle(secondaryText).lineLimit(1)
  }
}

enum BlitzStatusTone: Equatable {
  case good, working, warning, critical, muted

  var color: Color {
    switch self {
    case .good: BlitzUI.mint
    case .working: BlitzUI.supportingText
    case .warning: BlitzUI.warning
    case .critical: BlitzUI.recordRed
    case .muted: BlitzUI.tertiaryText
    }
  }
}
