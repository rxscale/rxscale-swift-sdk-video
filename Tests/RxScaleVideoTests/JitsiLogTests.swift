import Foundation
import XCTest
@testable import RxScaleVideo

/// A log hub with the class methods of the logging library the video SDK bundles: `allLoggers`
/// and `removeLogger:`. Each removal is recorded, so a logger removed twice shows.
@objc(RxTestLogHub)
final class TestLogHub: NSObject {
    private static let lock = NSLock()
    private static var loggers: [NSObject] = []
    private static var removals: [String] = []

    @objc class var allLoggers: [Any] {
        lock.lock()
        defer { lock.unlock() }
        return loggers
    }

    @objc(removeLogger:)
    class func removeLogger(_ logger: Any) {
        guard let logger = logger as? NSObject else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        removals.append(NSStringFromClass(type(of: logger)))
        loggers.removeAll { $0 === logger }
    }

    static func reset(_ fresh: [NSObject]) {
        lock.lock()
        defer { lock.unlock() }
        loggers = fresh
        removals = []
    }

    static var loggerNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return loggers.map { NSStringFromClass(type(of: $0)) }
    }

    static var removedNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return removals
    }
}

/// Writes to the unified log, like the library's `DDOSLogger`.
@objc(RxTestOSLogger)
final class TestOSLogger: NSObject {}

/// Writes to a file, like the library's `DDFileLogger`.
@objc(RxTestFileLogger)
final class TestFileLogger: NSObject {}

/// Hands lines to the app, like the handlers an app adds to the video SDK's logger.
@objc(RxTestHandlerLogger)
final class TestHandlerLogger: NSObject {}

/// A class without the hub's methods.
@objc(RxTestNotAHub)
final class TestNotAHub: NSObject {}

/// The video SDK logs through a logging library it bundles, and adds a logger that writes its lines,
/// which can include details of the call, to the unified log in release builds too. Before each
/// call the SDK removes the loggers that write to the device from that library's hub.
final class JitsiLogTests: XCTestCase {
    private let deviceLoggers: Set<String> = ["RxTestOSLogger", "RxTestFileLogger"]

    func testTheDeviceLoggersAreTheLoggingLibrarysOwn() {
        XCTAssertEqual(deviceLoggerClassNames, ["DDOSLogger", "DDTTYLogger", "DDASLLogger", "DDFileLogger"])
    }

    func testRemovesTheLoggersThatWriteToTheDeviceAndKeepsTheOthers() {
        TestLogHub.reset([TestOSLogger(), TestHandlerLogger(), TestFileLogger()])

        XCTAssertTrue(silenceDeviceLoggers(of: TestLogHub.self as AnyObject, named: deviceLoggers))

        XCTAssertEqual(TestLogHub.loggerNames, ["RxTestHandlerLogger"], "an app's own handler keeps its lines")
        XCTAssertEqual(TestLogHub.removedNames, ["RxTestOSLogger", "RxTestFileLogger"])
        XCTAssertEqual(loggerClassNames(of: TestLogHub.self as AnyObject), ["RxTestHandlerLogger"])
    }

    func testSilencingAgainFromManyThreadsRemovesEachLoggerOnce() {
        TestLogHub.reset([TestOSLogger(), TestHandlerLogger(), TestFileLogger()])
        let results = ResultList()

        DispatchQueue.concurrentPerform(iterations: 400) { _ in
            results.append(silenceDeviceLoggers(of: TestLogHub.self as AnyObject, named: deviceLoggers))
        }

        XCTAssertEqual(results.values.count, 400)
        XCTAssertTrue(results.values.allSatisfy { $0 })
        XCTAssertEqual(TestLogHub.removedNames.sorted(), ["RxTestFileLogger", "RxTestOSLogger"])
        XCTAssertEqual(TestLogHub.loggerNames, ["RxTestHandlerLogger"])
    }

    func testAHubWithoutTheLoggingMethodsIsReportedAndLeftAlone() {
        XCTAssertFalse(silenceDeviceLoggers(of: TestNotAHub.self as AnyObject, named: deviceLoggers))
        XCTAssertFalse(silenceDeviceLoggers(of: nil, named: deviceLoggers))
        XCTAssertNil(loggerClassNames(of: TestNotAHub.self as AnyObject))
    }
}

private final class ResultList: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bool] = []

    func append(_ value: Bool) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }

    var values: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
