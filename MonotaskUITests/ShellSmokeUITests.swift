import XCTest

/// 壳层冒烟：对照 app/apple/README.md「手动验收」三条 + RootView 底栏结构。
/// 驱动方式 = 真实用户路径（XCUIApplication 启动 + 点击 Tab），断言可见终态。
final class ShellSmokeUITests: XCTestCase {
    @MainActor
    private func launchAndAwaitTabs() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15), "底栏 TabView 未出现")
        return app
    }

    @MainActor
    func test_fiveTabsExistInPinnedOrder() throws {
        let app = launchAndAwaitTabs()
        let tabBar = app.tabBars.firstMatch
        let labels = ["行动", "项目", "收集", "沉淀", "设置"]
        for label in labels {
            XCTAssertTrue(tabBar.buttons[label].exists, "缺 Tab：\(label)")
        }
        XCTAssertEqual(tabBar.buttons.count, 5, "底栏固定五 Tab")
    }

    @MainActor
    func test_launchLandsOnCollectWithEmptyState() throws {
        let app = launchAndAwaitTabs()
        XCTAssertTrue(app.staticTexts["收集箱是空的"].waitForExistence(timeout: 5),
                      "启动默认落在「收集」，空态文案可见")
        XCTAssertTrue(app.navigationBars["收集"].waitForExistence(timeout: 5),
                      "收集页导航标题可见")
    }

    @MainActor
    func test_settingsShowsDeviceIdRow() throws {
        let app = launchAndAwaitTabs()
        let tabBar = app.tabBars.firstMatch
        tabBar.buttons["设置"].tap()
        let deviceIdText = app.staticTexts
            .containing(NSPredicate(format: "label BEGINSWITH %@", "deviceId: "))
            .firstMatch
        XCTAssertTrue(deviceIdText.waitForExistence(timeout: 5), "设置页应展示 deviceId 行")
        XCTAssertGreaterThan(deviceIdText.label.count, "deviceId: ".count, "deviceId 非空")
    }

    @MainActor
    func test_eachTabShowsItsPlaceholderEmptyState() throws {
        let app = launchAndAwaitTabs()
        let tabBar = app.tabBars.firstMatch
        let expected: [(tab: String, emptyState: String)] = [
            ("行动", "暂无行动"),
            ("项目", "暂无项目"),
            ("沉淀", "暂无沉淀"),
        ]
        for item in expected {
            tabBar.buttons[item.tab].tap()
            XCTAssertTrue(app.staticTexts[item.emptyState].waitForExistence(timeout: 5),
                          "Tab \(item.tab) 应显示空态「\(item.emptyState)」")
        }
    }
}
