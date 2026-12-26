import XCTest
@testable import NinebotDebug

final class ThemeActionsTests: XCTestCase {
    func testThemeServiceUsesDedicatedPort() {
        XCTAssertEqual(MTHSocket.themePort, 16869)
    }

    func testSlotActionsDescribeTheirTargets() {
        XCTAssertEqual(ThemeAction.refresh.label, "刷新主题槽位")
        let catalog = MTHCatalog(slots: [], active: 255, sequence: 1, transport: .udp, limit: 1048576)
        XCTAssertEqual(ThemeAction.select(255, catalog).label, "恢复内置主题")
        XCTAssertEqual(ThemeAction.select(7, catalog).label, "启用槽位 8")
    }
}
