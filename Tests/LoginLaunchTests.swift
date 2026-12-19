import Carbon
import XCTest
@testable import GlossPop

final class LoginLaunchTests: XCTestCase {
    private func launch(_ data: NSAppleEventDescriptor? = nil, id: AEEventID = AEEventID(kAEOpenApplication)) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: id, targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
        if let data { event.setParam(data, forKeyword: AEKeyword(keyAEPropData)) }
        return event
    }

    func testOnlyTheSystemOpeningTheAppAtLoginCounts() {
        let atLogin = NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem))
        XCTAssertTrue(LoginItem.isLoginLaunch(launch(atLogin)))
        XCTAssertFalse(LoginItem.isLoginLaunch(launch()), "opened by the user")
        XCTAssertFalse(LoginItem.isLoginLaunch(launch(atLogin, id: AEEventID(kAEReopenApplication))))
        XCTAssertFalse(LoginItem.isLoginLaunch(launch(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsServiceItem)))))
        XCTAssertFalse(LoginItem.isLoginLaunch(nil), "started from a terminal")
    }
}
