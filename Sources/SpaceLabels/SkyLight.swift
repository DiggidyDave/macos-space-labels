import AppKit

/// Thin wrapper around the private SkyLight / CoreGraphics Services (CGS) calls.
///
/// macOS has no public API for Spaces, so we use the same undocumented calls that
/// tools like yabai and WhichSpace rely on. Every symbol is looked up at runtime
/// with `dlsym`, so if Apple ever removes one the app degrades instead of crashing.
enum SkyLight {
    typealias ConnectionID = Int32

    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let ptr = dlsym(rtldDefault, name) else { return nil }
        return unsafeBitCast(ptr, to: type)
    }

    private typealias MainConnectionFn = @convention(c) () -> ConnectionID
    private typealias GetActiveSpaceFn = @convention(c) (ConnectionID) -> UInt64
    private typealias CopyDisplaySpacesFn = @convention(c) (ConnectionID) -> Unmanaged<CFArray>?
    private typealias WindowsSpacesFn = @convention(c) (ConnectionID, CFArray, CFArray) -> Void
    private typealias CopySpacesForWindowsFn = @convention(c) (ConnectionID, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let mainConnection = symbol("CGSMainConnectionID", as: MainConnectionFn.self)
    private static let getActiveSpace = symbol("CGSGetActiveSpace", as: GetActiveSpaceFn.self)
    private static let copyDisplaySpaces = symbol("CGSCopyManagedDisplaySpaces", as: CopyDisplaySpacesFn.self)
    private static let addWindowsToSpaces = symbol("CGSAddWindowsToSpaces", as: WindowsSpacesFn.self)
    private static let removeWindowsFromSpaces = symbol("CGSRemoveWindowsFromSpaces", as: WindowsSpacesFn.self)
    private static let copySpacesForWindows = symbol("CGSCopySpacesForWindows", as: CopySpacesForWindowsFn.self)

    private static let connection: ConnectionID? = mainConnection?()

    /// Whether we can place our own windows onto spaces other than the current one.
    static var canMoveWindows: Bool {
        connection != nil && addWindowsToSpaces != nil && removeWindowsFromSpaces != nil && copySpacesForWindows != nil
    }

    static func activeSpaceID() -> UInt64? {
        guard let cid = connection, let fn = getActiveSpace else { return nil }
        let id = fn(cid)
        return id == 0 ? nil : id
    }

    /// All displays and their spaces, in Mission Control order.
    static func displays() -> [DisplaySpaces]? {
        guard let cid = connection, let fn = copyDisplaySpaces,
              let raw = fn(cid)?.takeRetainedValue() as? [[String: Any]] else { return nil }

        var desktopNumber = 0
        return raw.compactMap { display in
            guard let displayID = display["Display Identifier"] as? String,
                  let spaces = display["Spaces"] as? [[String: Any]] else { return nil }
            let current = ((display["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber)?.uint64Value

            let infos: [SpaceInfo] = spaces.compactMap { space in
                guard let id = (space["ManagedSpaceID"] as? NSNumber)?.uint64Value else { return nil }
                let uuid = space["uuid"] as? String ?? ""
                let type = (space["type"] as? NSNumber)?.intValue ?? 0
                let isFullscreen = type != 0
                if !isFullscreen { desktopNumber += 1 }
                // The original desktop of a display has an empty UUID; key it by display instead.
                let key = uuid.isEmpty ? "default:\(displayID)" : uuid
                return SpaceInfo(
                    id: id,
                    key: key,
                    displayID: displayID,
                    isFullscreen: isFullscreen,
                    defaultName: isFullscreen ? "Full Screen" : "Desktop \(desktopNumber)"
                )
            }
            return DisplaySpaces(displayID: displayID, currentSpaceID: current, spaces: infos)
        }
    }

    static func spaces(forWindow windowNumber: Int) -> Set<UInt64> {
        guard let cid = connection, let fn = copySpacesForWindows else { return [] }
        let windows = [NSNumber(value: windowNumber)] as CFArray
        // mask 7 = all spaces (current | other | user)
        let result = fn(cid, 7, windows)?.takeRetainedValue() as? [NSNumber] ?? []
        return Set(result.map(\.uint64Value))
    }

    /// Makes `windowNumber` live on exactly `spaceID`. Returns true on success.
    @discardableResult
    static func pin(window windowNumber: Int, to spaceID: UInt64) -> Bool {
        guard let cid = connection, let add = addWindowsToSpaces, let remove = removeWindowsFromSpaces else {
            return false
        }
        let current = spaces(forWindow: windowNumber)
        if current == [spaceID] { return true }
        let windows = [NSNumber(value: windowNumber)] as CFArray
        if !current.contains(spaceID) {
            add(cid, windows, [NSNumber(value: spaceID)] as CFArray)
        }
        let stale = current.subtracting([spaceID])
        if !stale.isEmpty {
            remove(cid, windows, stale.map { NSNumber(value: $0) } as CFArray)
        }
        return spaces(forWindow: windowNumber) == [spaceID]
    }

    /// Finds the NSScreen for a SkyLight display identifier (a display UUID, or "Main").
    static func screen(forDisplayID displayID: String) -> NSScreen? {
        if displayID == "Main" { return NSScreen.screens.first }
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                  let string = CFUUIDCreateString(nil, uuid) as String? else { continue }
            if string.caseInsensitiveCompare(displayID) == .orderedSame { return screen }
        }
        return nil
    }
}

struct SpaceInfo: Equatable {
    /// Session-scoped ID used by the window server.
    let id: UInt64
    /// Stable key that survives restarts; used to store the name.
    let key: String
    let displayID: String
    let isFullscreen: Bool
    let defaultName: String
}

struct DisplaySpaces {
    let displayID: String
    let currentSpaceID: UInt64?
    let spaces: [SpaceInfo]
}
