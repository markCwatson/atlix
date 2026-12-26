import Flutter
@testable import Runner
import UIKit
import XCTest

class RunnerTests: XCTestCase {

  /// Old phone-directions path: always called popToRootTemplate, even when the
  /// map (root) template was already on top (template count 1).
  private func oldCodeWouldPopToRoot(templateCount: Int) -> Bool { true }

  func testPhoneDirectionsWithMapAlreadyOnTopDoesNotPopToRoot() {
    // CarPlay showing only the root map template.
    XCTAssertTrue(oldCodeWouldPopToRoot(templateCount: 1), "old code popped with nothing to pop")
    XCTAssertFalse(CarPlayTemplateStack.shouldPopToRoot(templateCount: 1))
    XCTAssertFalse(CarPlayTemplateStack.shouldPopToRoot(templateCount: 0))
  }

  func testPhoneDirectionsWithPushedTemplateStillPopsToRoot() {
    // e.g. the Waypoints list is pushed above the map: pop back so the route shows.
    XCTAssertTrue(CarPlayTemplateStack.shouldPopToRoot(templateCount: 2))
    XCTAssertTrue(CarPlayTemplateStack.shouldPopToRoot(templateCount: 3))
  }

}
