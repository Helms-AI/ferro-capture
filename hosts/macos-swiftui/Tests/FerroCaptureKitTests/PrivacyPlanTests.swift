@testable import FerroCaptureKit
import XCTest

final class PrivacyPlanTests: XCTestCase {
    private let notifications = ShownApp(processID: 1, name: "Mitteilungszentrale", bundleID: "com.apple.notificationcenterui")
    private let slack = ShownApp(processID: 2, name: "Slack", bundleID: "com.tinyspeck.slackmacgap")
    private let editor = ShownApp(processID: 3, name: "Editor", bundleID: "com.example.env.editor")
    private var rules: [LivePrivacyRule] { LivePrivacyEngine.defaultRules }
    private func off(_ id: String) -> [LivePrivacyRule] {
        rules.map { LivePrivacyRule(id: $0.id, label: $0.label, matchPattern: $0.matchPattern, enabled: $0.id != id) }
    }

    func testNotificationsStayOutBeforeTheyAppearAndInEveryLanguage() {
        let widget = ShownWindow(id: 10, processID: 1, title: "", layer: -2_147_483_601)
        let plan = PrivacyPlan(apps: [notifications, editor], windows: [widget], rules: rules)
        XCTAssertEqual(plan.hiddenApps, [1])
        XCTAssertEqual(plan.exceptions, [10], "Widgets are part of the desktop")
        XCTAssertEqual(PrivacyPlan(apps: [notifications], windows: [widget], rules: off("os-toasts")).hiddenApps, [])
    }

    func testAWindowThatSlackOpensLaterChangesNothing() {
        let first = ShownWindow(id: 20, processID: 2, title: "general"), later = ShownWindow(id: 21, processID: 2, title: "DM")
        let before = PrivacyPlan(apps: [slack], windows: [first], rules: rules)
        XCTAssertEqual(before.hiddenApps, [2])
        XCTAssertEqual(before, PrivacyPlan(apps: [slack], windows: [first, later], rules: rules))
        XCTAssertEqual(PrivacyPlan(apps: [slack], windows: [first], rules: off("slack-dms")).hiddenApps, [])
    }

    func testOnlyTheWindowWithAnEnvFileIsLeftOut() {
        let windows = [ShownWindow(id: 30, processID: 3, title: ".env.local"), ShownWindow(id: 31, processID: 3, title: "main.swift")]
        let plan = PrivacyPlan(apps: [editor], windows: windows, rules: rules)
        XCTAssertEqual(plan.hiddenApps, [])
        XCTAssertEqual(plan.exceptions, [30])
    }

    func testAPageAboutNotificationsIsShown() {
        let page = ShownWindow(id: 32, processID: 3, title: "Notifications · GitHub")
        XCTAssertEqual(PrivacyPlan(apps: [editor], windows: [page], rules: rules).exceptions, [])
    }

    func testOwnControlsAreLeftOutWithoutShowingAHiddenWindow() {
        let windows = [ShownWindow(id: 20, processID: 2, title: "DM"), ShownWindow(id: 33, processID: 3, title: "Controls")]
        XCTAssertEqual(PrivacyPlan(apps: [slack, editor], windows: windows, rules: rules, alsoHidden: [20, 33]).exceptions, [33])
    }
}
