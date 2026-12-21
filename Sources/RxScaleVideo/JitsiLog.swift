import Foundation
import ObjectiveC

/// The loggers of the logging library the video SDK bundles (CocoaLumberjack) that write to the
/// device: the unified log, the console, the system log and log files.
let deviceLoggerClassNames: Set<String> = ["DDOSLogger", "DDTTYLogger", "DDASLLogger", "DDFileLogger"]

private let silenceLock = NSLock()

/// Removes from the log hub `hub` (a class object with the class methods `allLoggers` and
/// `removeLogger:`, as the library's `DDLog`) every logger whose class is named in `names`. Other
/// loggers, such as a handler an app added to the video SDK's logger, stay.
///
/// It can be called any number of times, from any thread. Returns `false`, and changes nothing,
/// when there is no hub or it lacks those methods.
func silenceDeviceLoggers(of hub: AnyObject?, named names: Set<String> = deviceLoggerClassNames) -> Bool {
    silenceLock.lock()
    defer { silenceLock.unlock() }
    guard let hub = hub, let present = loggers(of: hub), let remove = removeLoggerMethod(of: hub) else {
        return false
    }
    for logger in present where names.contains(NSStringFromClass(type(of: logger))) {
        remove(logger)
    }
    return true
}

/// The class names of the loggers in `hub`; `nil` when it lacks `allLoggers`.
func loggerClassNames(of hub: AnyObject) -> [String]? {
    loggers(of: hub)?.map { NSStringFromClass(type(of: $0)) }
}

private typealias AllLoggersMethod = @convention(c) (AnyObject, Selector) -> NSArray?
private typealias RemoveLoggerMethod = @convention(c) (AnyObject, Selector, AnyObject) -> Void

/// The implementation of the class method `selector` of the class object `hub`: an instance method
/// of its metaclass.
private func classMethod(_ selector: Selector, of hub: AnyObject) -> IMP? {
    guard let metaclass = object_getClass(hub), let method = class_getInstanceMethod(metaclass, selector) else {
        return nil
    }
    return method_getImplementation(method)
}

private func loggers(of hub: AnyObject) -> [AnyObject]? {
    let selector = NSSelectorFromString("allLoggers")
    guard let implementation = classMethod(selector, of: hub) else {
        return nil
    }
    let allLoggers = unsafeBitCast(implementation, to: AllLoggersMethod.self)
    guard let list = allLoggers(hub, selector) else {
        return []
    }
    return list.map { $0 as AnyObject }
}

private func removeLoggerMethod(of hub: AnyObject) -> ((AnyObject) -> Void)? {
    let selector = NSSelectorFromString("removeLogger:")
    guard let implementation = classMethod(selector, of: hub) else {
        return nil
    }
    let removeLogger = unsafeBitCast(implementation, to: RemoveLoggerMethod.self)
    return { logger in removeLogger(hub, selector, logger) }
}
