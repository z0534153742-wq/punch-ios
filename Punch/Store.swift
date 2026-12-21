import Foundation

/// Same job as Store.java on Android. The hours themselves live in the web
/// page's localStorage; native code only remembers whether a shift is running,
/// the workplace, the lock, and the start/stop taps made on notifications
/// while the app was closed (each with the moment it was tapped).
enum Store {
    private static let d = UserDefaults.standard

    static func queue(_ type: String) {
        var a = pendingList()
        a.append(["t": type, "at": Date().timeIntervalSince1970 * 1000])
        d.set(a, forKey: "pending")
    }

    static func pendingList() -> [[String: Any]] {
        return (d.array(forKey: "pending") as? [[String: Any]]) ?? []
    }

    /// Removes only what the page has already taken, so a tap that lands
    /// between the read and the clear is not lost.
    static func clearPending(upTo at: Double) {
        let left = pendingList().filter { (($0["at"] as? Double) ?? 0) > at }
        d.set(left, forKey: "pending")
    }

    static var running: Bool { d.bool(forKey: "running") }
    static var place: String { d.string(forKey: "place") ?? "" }
    static var startedAt: Double { d.double(forKey: "startedAt") }

    static func setRunning(_ r: Bool, place: String, startedAt: Double) {
        d.set(r, forKey: "running")
        d.set(place, forKey: "place")
        d.set(startedAt, forKey: "startedAt")
    }

    static var hasHome: Bool { d.bool(forKey: "hasHome") }
    static var lat: Double { d.double(forKey: "lat") }
    static var lng: Double { d.double(forKey: "lng") }
    static var radius: Double { let r = d.double(forKey: "radius"); return r > 0 ? r : 250 }

    static func setHome(lat: Double, lng: Double, radius: Double) {
        d.set(lat, forKey: "lat")
        d.set(lng, forKey: "lng")
        d.set(radius, forKey: "radius")
        d.set(true, forKey: "hasHome")
    }

    static func clearHome() { d.set(false, forKey: "hasHome") }

    static var locked: Bool {
        get { d.bool(forKey: "lock") }
        set { d.set(newValue, forKey: "lock") }
    }

    /// Cached notification permission, refreshed whenever the app comes forward.
    static var notifAllowed: Bool {
        get { d.bool(forKey: "notifAllowed") }
        set { d.set(newValue, forKey: "notifAllowed") }
    }
}
