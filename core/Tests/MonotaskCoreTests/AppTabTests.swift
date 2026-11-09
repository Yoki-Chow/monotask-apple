import XCTest
@testable import MonotaskCore

final class AppTabTests: XCTestCase {
    func test_allCasesFollowPinnedTabOrder() {
        XCTAssertEqual(AppTab.allCases, [.actions, .projects, .collect, .boxes, .settings])
    }

    func test_defaultSelectionIsCollectAtThirdPosition() {
        XCTAssertEqual(AppTab.defaultSelection, .collect)
        XCTAssertEqual(AppTab.allCases.firstIndex(of: AppTab.defaultSelection), 2)
    }
}
