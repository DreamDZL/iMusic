import UIKit
import XCTest
@testable import KumoneCore

final class NativeTabReselectionTests: XCTestCase {
    private final class Delegate: NSObject, UITabBarControllerDelegate {
        var allowed = false

        func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
            allowed
        }
    }

    @MainActor
    func testOverlappingObserversForwardOnlyToOriginalDelegate() {
        let tabs = UITabBarController()
        let radio = UIViewController()
        tabs.viewControllers = [radio]
        tabs.selectedViewController = radio
        let original = Delegate()
        tabs.delegate = original
        var count = 0
        let first = NativeTabReselectionObserver.Observer { count += 1 }
        let second = NativeTabReselectionObserver.Observer { XCTFail("Inactive observer received selection") }
        first.install(on: tabs)
        second.install(on: tabs)
        first.install(on: tabs)
        XCTAssertFalse(first.responds(to: NSSelectorFromString("imusicUnknownSelector")))
        XCTAssertFalse(first.tabBarController(tabs, shouldSelect: radio))
        XCTAssertEqual(count, 0)
        original.allowed = true
        XCTAssertTrue(first.tabBarController(tabs, shouldSelect: radio))
        XCTAssertEqual(count, 1)
        second.dismantle()
        second.install(on: tabs)
        XCTAssertTrue(tabs.delegate === first)
        first.dismantle()
        XCTAssertTrue(tabs.delegate === original)
    }
}
