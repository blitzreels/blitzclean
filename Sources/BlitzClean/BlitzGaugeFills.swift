import SwiftUI

// The moving parts of the gauges. Core Animation eases them to each new share outside the app, where a
// SwiftUI animation would lay out and redraw the whole window on every frame.

/// The filled part of a ring gauge; sweeps in when it first appears.
struct BlitzRingArc: NSViewRepresentable {
  let fraction: Double
  let color: Color
  let lineWidth: CGFloat

  func makeNSView(context: Context) -> BlitzRingArcView { BlitzRingArcView() }

  func updateNSView(_ view: BlitzRingArcView, context: Context) {
    view.show(self, animated: !context.transaction.disablesAnimations)
  }
}

final class BlitzRingArcView: NSView {
  /// Carries the glow, which follows the masked gradient inside it.
  private let glow = CALayer()
  private let gradient = CAGradientLayer()
  private let arc = CAShapeLayer()
  private var fraction: Double?

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = false
    glow.shadowOpacity = 0.45
    glow.shadowRadius = 6
    glow.shadowOffset = .zero
    gradient.type = .conic
    gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
    gradient.endPoint = CGPoint(x: 0.5, y: 0)
    gradient.locations = Self.stops(0)
    arc.fillColor = nil
    arc.strokeColor = .black
    arc.lineCap = .round
    arc.strokeEnd = 0
    gradient.mask = arc
    glow.addSublayer(gradient)
    layer?.addSublayer(glow)
  }

  @available(*, unavailable) required init?(coder: NSCoder) {
    fatalError("init(coder:) is unavailable")
  }

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(_ style: BlitzRingArc, animated: Bool) {
    let previous = fraction
    fraction = style.fraction
    CATransaction.withoutActions {
      let color = NSColor(style.color)
      let dim = color.withAlphaComponent(color.alphaComponent * 0.35).cgColor
      gradient.colors = [dim, color.cgColor, color.cgColor, dim]
      glow.shadowColor = color.cgColor
      arc.lineWidth = style.lineWidth
      needsLayout = true
      let spring =
        previous == nil
        ? CASpringAnimation(perceptualDuration: 0.9, bounce: 0.15)
        : CASpringAnimation(perceptualDuration: 0.6, bounce: 0.1)
      if previous != style.fraction {
        arc.ease("strokeEnd", to: style.fraction, animated ? spring : nil)
        gradient.ease("locations", to: Self.stops(style.fraction), animated ? spring : nil)
      }
    }
  }

  override func layout() {
    super.layout()
    CATransaction.withoutActions {
      // The stroke is centered on the view's edge, so the gradient reaches half a line beyond it.
      glow.frame = bounds
      gradient.frame = bounds.insetBy(dx: -arc.lineWidth / 2, dy: -arc.lineWidth / 2)
      arc.frame = gradient.bounds
      let path = CGMutablePath()
      path.addArc(
        center: CGPoint(x: arc.bounds.midX, y: arc.bounds.midY),
        radius: min(bounds.width, bounds.height) / 2,
        startAngle: -.pi / 2, endAngle: .pi * 3 / 2, clockwise: false)
      arc.path = path
    }
  }

  /// Dim at the start of the arc and full at its end; the gap is split so each round cap keeps its color.
  private static func stops(_ fraction: Double) -> [NSNumber] {
    let gap = (1 + fraction) / 2
    return [0, fraction, gap, gap] as [NSNumber]
  }
}

/// The filled part of a capsule meter; starts at its share and eases from there.
struct BlitzMeterFill: NSViewRepresentable {
  let fraction: Double
  let color: Color

  func makeNSView(context: Context) -> BlitzMeterFillView { BlitzMeterFillView() }

  func updateNSView(_ view: BlitzMeterFillView, context: Context) {
    view.show(self, animated: !context.transaction.disablesAnimations)
  }
}

final class BlitzMeterFillView: NSView {
  private let fill = CAGradientLayer()
  private var fraction: Double?

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    fill.startPoint = CGPoint(x: 0, y: 0.5)
    fill.endPoint = CGPoint(x: 1, y: 0.5)
    fill.anchorPoint = .zero
    layer?.addSublayer(fill)
  }

  @available(*, unavailable) required init?(coder: NSCoder) {
    fatalError("init(coder:) is unavailable")
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(_ style: BlitzMeterFill, animated: Bool) {
    let previous = fraction
    fraction = style.fraction
    CATransaction.withoutActions {
      let color = NSColor(style.color)
      fill.colors = [
        color.withAlphaComponent(color.alphaComponent * 0.55).cgColor, color.cgColor,
      ]
      guard previous != style.fraction else { return }
      let spring =
        animated && previous != nil
        ? CASpringAnimation(perceptualDuration: 0.5, bounce: 0.1) : nil
      fill.ease("bounds.size.width", to: width, spring)
      fill.ease("opacity", to: style.fraction > 0 ? 1 : 0, spring)
    }
  }

  override func layout() {
    super.layout()
    CATransaction.withoutActions {
      fill.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
      fill.cornerRadius = bounds.height / 2
    }
  }

  /// A small share still shows as a dot.
  private var width: CGFloat { max(bounds.height, bounds.width * (fraction ?? 0)) }
}

extension CALayer {
  /// Moves from what is on screen to the new value, or jumps there without a spring.
  fileprivate func ease(_ key: String, to value: Any, _ spring: CASpringAnimation?) {
    let shown = (presentation() ?? self).value(forKeyPath: key)
    setValue(value, forKeyPath: key)
    removeAnimation(forKey: key)
    guard let spring = spring?.copy() as? CASpringAnimation else { return }
    spring.keyPath = key
    spring.fromValue = shown
    spring.duration = spring.settlingDuration
    add(spring, forKey: key)
  }
}

extension CATransaction {
  fileprivate static func withoutActions(_ change: () -> Void) {
    begin()
    setDisableActions(true)
    change()
    commit()
  }
}
