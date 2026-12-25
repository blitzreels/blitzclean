import Foundation
import SwiftUI
import Testing

@testable import BlitzClean

struct RefreshCadenceTests {
  @Test func readersSlowDownInTheBackgroundAndUnderPressure() {
    for reader in RefreshCadence.Reader.allCases {
      let front = RefreshCadence.interval(reader, .init(visibility: .foreground, pressure: .normal))
      let back = RefreshCadence.interval(reader, .init(visibility: .background, pressure: .normal))
      let hidden = RefreshCadence.interval(reader, .init(visibility: .hidden, pressure: .normal))
      let warning = RefreshCadence.interval(
        reader, .init(visibility: .foreground, pressure: .warning))
      let critical = RefreshCadence.interval(
        reader, .init(visibility: .foreground, pressure: .critical))
      #expect(back >= front)
      #expect(hidden >= back)
      #expect(warning > front)
      #expect(critical > warning)
    }
  }

  @Test func processScanUnderCriticalPressureWaitsAtLeastFifteenSeconds() {
    #expect(
      RefreshCadence.interval(.processes, .init(visibility: .foreground, pressure: .critical))
        >= 15)
  }

  @Test func scansNobodyIsReadingWaitAMinute() {
    #expect(
      RefreshCadence.interval(.processes, .init(visibility: .hidden, pressure: .normal)) == 60)
    #expect(RefreshCadence.interval(.system, .init(visibility: .hidden, pressure: .normal)) == 6)
  }
}

struct BackgroundMotionTests {
  private func settled(
    _ visibility: RefreshCadence.Visibility, ongoingWork: Bool = false
  ) -> Transaction {
    var transaction = Transaction(animation: .default)
    transaction.showsOngoingWork = ongoingWork
    BackgroundMotion.settle(&transaction, visibility)
    return transaction
  }

  @Test func readingsEaseOnlyInTheActiveApp() {
    #expect(settled(.foreground).animation != nil)
    #expect(!settled(.foreground).disablesAnimations)
    for visibility in [RefreshCadence.Visibility.background, .hidden] {
      #expect(settled(visibility).animation == nil)
      #expect(settled(visibility).disablesAnimations)
    }
  }

  @Test func progressLoopsKeepMovingInTheBackground() {
    #expect(settled(.background, ongoingWork: true).animation != nil)
    #expect(!settled(.background, ongoingWork: true).disablesAnimations)
  }
}

struct MeasuredResultTests {
  private static let gigabyte: UInt64 = 1_000_000_000

  private func change(before: UInt64, after: UInt64) -> MeasuredResult.Change {
    .init(
      before: .init(diskFree: before * Self.gigabyte, memoryFree: before * Self.gigabyte),
      after: .init(diskFree: after * Self.gigabyte, memoryFree: after * Self.gigabyte))
  }

  @Test func reportsTheMeasuredRise() {
    #expect(
      MeasuredResult.disk(change(before: 12, after: 26))
        == "Free disk space went from 12 GB to 26 GB.")
  }

  @Test func saysPlainlyWhenNothingCameBack() {
    #expect(
      MeasuredResult.memory(change(before: 7, after: 7)).hasPrefix("Free memory is still 7 GB"))
  }
}
