import AppKit
import SwiftUI
import Testing

@testable import BlitzClean

@MainActor
struct BlitzGaugeFillTests {
  private func arc(in view: NSView) throws -> CAShapeLayer {
    let glow = try #require(view.layer?.sublayers?.first)
    return try #require(glow.sublayers?.first?.mask as? CAShapeLayer)
  }

  private func ring(_ fraction: Double) -> BlitzRingArc {
    .init(fraction: fraction, color: .white, lineWidth: 6)
  }

  @Test func ringEasesOnlyWhenTheShareChanges() throws {
    let view = BlitzRingArcView()
    let arc = try arc(in: view)
    view.show(ring(0.4), animated: true)
    #expect(arc.strokeEnd == 0.4)
    #expect(arc.animation(forKey: "strokeEnd") != nil)

    arc.removeAllAnimations()
    view.show(ring(0.4), animated: true)
    #expect(arc.animation(forKey: "strokeEnd") == nil)
  }

  @Test func ringJumpsWhenAnimationsAreDisabled() throws {
    let view = BlitzRingArcView()
    let arc = try arc(in: view)
    view.show(ring(0.4), animated: true)
    view.show(ring(0.7), animated: false)
    #expect(arc.strokeEnd == 0.7)
    #expect(arc.animation(forKey: "strokeEnd") == nil)
  }

  @Test func meterEasesFromItsLastShare() throws {
    let view = BlitzMeterFillView()
    view.frame = CGRect(x: 0, y: 0, width: 100, height: 4)
    let fill = try #require(view.layer?.sublayers?.first)
    view.show(.init(fraction: 0.5, color: .white), animated: true)
    #expect(fill.bounds.width == 50)
    #expect(fill.animation(forKey: "bounds.size.width") == nil)

    view.show(.init(fraction: 0.8, color: .white), animated: true)
    #expect(fill.bounds.width == 80)
    #expect(fill.animation(forKey: "bounds.size.width") != nil)

    view.show(.init(fraction: 0, color: .white), animated: false)
    #expect(fill.opacity == 0)
    #expect(fill.animation(forKey: "bounds.size.width") == nil)
  }
}
