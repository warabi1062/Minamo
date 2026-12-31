import Foundation
import MinamoShared
import Testing

struct ExtensionRetirementTests {
    private let name = "com.warabi1062.minamo.test.\(UUID().uuidString)"

    private func waiter(_ version: String, _ retired: DispatchSemaphore) -> ExtensionRetirement {
        ExtensionRetirement(waitingAs: version, name: name) { retired.signal() }
    }

    @Test func onlyTheRequestedVersionRetires() {
        let app = ExtensionRetirement(name: name), old = DispatchSemaphore(value: 0), new = DispatchSemaphore(value: 0)
        let waiters = [waiter("20261230.114330", old), waiter("20261231.090000", new)]
        app.request(version: "20261230.114330")
        #expect(old.wait(timeout: .now() + 2) == .success && new.wait(timeout: .now() + 0.2) == .timedOut)
        _ = waiters
    }

    @Test func relaunchedExtensionRetiresUntilCanceled() {
        let app = ExtensionRetirement(name: name), retired = DispatchSemaphore(value: 0)
        app.request(version: "20261230.114330")
        _ = waiter("20261230.114330", retired)
        #expect(retired.wait(timeout: .now()) == .success)
        app.cancel()
        let restarted = DispatchSemaphore(value: 0)
        let running = waiter("20261230.114330", restarted)
        #expect(restarted.wait(timeout: .now() + 0.2) == .timedOut)
        _ = running
    }
}
