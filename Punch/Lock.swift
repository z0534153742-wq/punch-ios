import Foundation
import LocalAuthentication

/// Face ID / Touch ID / device passcode in front of the app (Lock.java).
/// Fail-open like the Android version: if the phone has no passcode set, the
/// app opens normally rather than locking the owner out of their own hours.
enum Lock {
    static func available() -> Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    static func reason() -> String {
        var err: NSError?
        if LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) { return "" }
        switch (err as? LAError)?.code {
        case .passcodeNotSet?: return "צריך להגדיר קוד לאייפון קודם"
        case .biometryNotEnrolled?: return "Face ID לא מוגדר בטלפון"
        default: return "נעילה לא זמינה במכשיר הזה"
        }
    }

    /// True when the user can fix it in Settings.
    static func fixable() -> Bool {
        var err: NSError?
        if LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) { return false }
        let c = (err as? LAError)?.code
        return c == .passcodeNotSet || c == .biometryNotEnrolled
    }

    static func ask(_ done: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "ביטול"
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "פתיחת פאנץ׳") { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }

    static func infoJSON() -> [String: Any] {
        return ["on": Store.locked, "can": available(), "why": reason(), "fix": fixable()]
    }
}
