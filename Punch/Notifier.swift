import Foundation
import UserNotifications

/// Notifications with buttons, the iOS counterpart of Notifier.java,
/// ActionReceiver.java and Alarms.java. A button tap made while the app is
/// closed is queued in Store with its own time, and the page applies it later.
enum Notifier {
    static let center = UNUserNotificationCenter.current()

    // categories
    static let arrive = "ARRIVE"    // הגעת לעבודה
    static let leave = "LEAVE"      // יצאת מהעבודה
    static let duration = "DUR"     // עוד כמה זמן
    static let done = "DONE"        // סיימת לעבוד?
    static let runningCat = "RUNNING"

    // ids
    static let idAsk = "tc.ask"
    static let idDur = "tc.dur"
    static let idInfo = "tc.info"
    static let idRunning = "tc.running"
    static let idAlarm = "tc.alarm"
    static let idRemind = "tc.remind"

    static func registerCategories() {
        func a(_ id: String, _ title: String, open: Bool = false) -> UNNotificationAction {
            UNNotificationAction(identifier: id, title: title, options: open ? [.foreground] : [])
        }
        center.setNotificationCategories([
            UNNotificationCategory(identifier: arrive, actions: [a("START", "הפעל"), a("NO", "לא עכשיו")], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: leave, actions: [a("STOP", "כן, סיימתי"), a("CONT", "ממשיך במקום אחר")], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: duration, actions: [a("D1", "שעה"), a("D2", "שעתיים"), a("D3", "3 שעות")], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: done, actions: [a("STOP", "כן, כבה"), a("SNOOZE", "עוד חצי שעה")], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: runningCat, actions: [a("STOP", "סיימתי"), a("EARLY", "סיימתי מוקדם", open: true)], intentIdentifiers: [], options: []),
        ])
    }

    static func refreshPermission(_ done: (() -> Void)? = nil) {
        center.getNotificationSettings { s in
            Store.notifAllowed = (s.authorizationStatus == .authorized || s.authorizationStatus == .provisional)
            DispatchQueue.main.async { done?() }
        }
    }

    static func requestPermission(_ done: @escaping () -> Void) {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            refreshPermission(done)
        }
    }

    private static func post(_ id: String, _ title: String, _ body: String, category: String? = nil,
                             after seconds: TimeInterval? = nil, quiet: Bool = false) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        if let category = category { c.categoryIdentifier = category }
        if quiet {
            if #available(iOS 15.0, *) { c.interruptionLevel = .passive }
        } else {
            c.sound = .default
        }
        let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0), repeats: false) }
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }

    static func cancel(_ ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    // MARK: geofence questions

    static func askArrive() { post(idAsk, "הגעת לעבודה", "להפעיל את השעון?", category: arrive) }
    static func askLeave() { post(idAsk, "יצאת מהעבודה", "לכבות את השעון?", category: leave) }

    // MARK: the running clock

    /// iOS has no pinned notification, so the "clock is running" note is
    /// posted once, quietly, when the shift starts. Its buttons still work.
    static func running(place: String) {
        post(idRunning, "השעון רץ", place.isEmpty ? "מתעד נוכחות" : "מתעד נוכחות · " + place,
             category: runningCat, quiet: true)
    }

    static func stopped() { cancel([idRunning, idAlarm, idRemind, idDur]) }

    /// "Remind me if I forgot to stop": the next time the clock reaches the
    /// page's reminder hour while the shift is still running.
    static func scheduleEvening(_ hhmm: String?) {
        cancel([idRemind])
        guard let hhmm = hhmm else { return }
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return }
        let cal = Calendar.current
        guard var at = cal.date(bySettingHour: p[0], minute: p[1], second: 0, of: Date()) else { return }
        if at.timeIntervalSinceNow <= 1 { at = cal.date(byAdding: .day, value: 1, to: at) ?? at }
        post(idRemind, "עדיין בעבודה?", "השעון עדיין רץ. לכבות?", category: done, after: at.timeIntervalSinceNow)
    }

    // MARK: button taps

    /// Returns true when the page should open the "finished earlier" sheet.
    @discardableResult
    static func handle(action: String) -> Bool {
        switch action {
        case "START":
            Store.queue("start")
            if !Store.running { Store.setRunning(true, place: "", startedAt: Date().timeIntervalSince1970 * 1000) }
            cancel([idAsk])
        case "STOP":
            Store.queue("stop")
            Store.setRunning(false, place: "", startedAt: 0)
            stopped()
            cancel([idAsk])
            post(idInfo, "השעון כובה", "נרשמה יציאה. פתח את האפליקציה לפירוט.", quiet: true)
        case "CONT":
            post(idDur, "ממשיך לעבוד", "בערך עוד כמה זמן?", category: duration)
        case "D1", "D2", "D3":
            let h = action == "D1" ? 1 : (action == "D2" ? 2 : 3)
            post(idAlarm, "סיימת לעבוד?", "לכבות את השעון?", category: done, after: Double(h) * 3600)
            post(idInfo, "ממשיכים", "נזכיר לך בעוד " + (h == 1 ? "שעה" : (h == 2 ? "שעתיים" : "3 שעות")) + " לכבות את השעון.", quiet: true)
        case "SNOOZE":
            post(idAlarm, "סיימת לעבוד?", "לכבות את השעון?", category: done, after: 30 * 60)
        case "EARLY":
            return true
        default:
            break
        }
        return false
    }
}
