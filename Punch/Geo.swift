import Foundation
import CoreLocation
import UIKit

/// The workplace geofence (Geo.java + GeofenceReceiver.java on Android).
/// Region monitoring keeps working when the app is closed: iOS relaunches the
/// app in the background on enter/exit, which is why this object is created in
/// application(_:didFinishLaunchingWithOptions:).
final class Geo: NSObject, CLLocationManagerDelegate {
    static let shared = Geo()
    private let lm = CLLocationManager()
    private let regionId = "tc.work"

    private var captureRadius: Double?
    private var onCapture: ((CLLocation?) -> Void)?
    private var onAuth: (() -> Void)?
    var permsChanged: (() -> Void)?

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBest
    }

    private var status: CLAuthorizationStatus {
        if #available(iOS 14.0, *) { return lm.authorizationStatus }
        return CLLocationManager.authorizationStatus()
    }

    var fine: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }
    var always: Bool { status == .authorizedAlways }
    var denied: Bool { status == .denied || status == .restricted }

    /// Asks in the order iOS allows: "while using" first, then "always".
    func askPerms(_ done: @escaping () -> Void) {
        switch status {
        case .notDetermined:
            onAuth = { [weak self] in
                if self?.status == .authorizedWhenInUse { self?.askAlways(done) } else { done() }
            }
            lm.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            askAlways(done)
        case .denied, .restricted:
            Geo.openSettings()
            done()
        default:
            done()
        }
    }

    private func askAlways(_ done: @escaping () -> Void) {
        onAuth = { done() }
        lm.requestAlwaysAuthorization()
        // iOS may answer "always" silently later, or not at all; don't hang.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if let cb = self?.onAuth { self?.onAuth = nil; cb() }
        }
    }

    static func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    /// Registers the saved workplace. Returns false when location access is missing.
    @discardableResult
    func register() -> Bool {
        for r in lm.monitoredRegions where r.identifier == regionId { lm.stopMonitoring(for: r) }
        guard Store.hasHome, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return false }
        let radius = min(max(Store.radius, 100), lm.maximumRegionMonitoringDistance)
        let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: Store.lat, longitude: Store.lng),
                                      radius: radius, identifier: regionId)
        region.notifyOnEntry = true
        region.notifyOnExit = true
        lm.startMonitoring(for: region)
        return always
    }

    func clear() {
        for r in lm.monitoredRegions where r.identifier == regionId { lm.stopMonitoring(for: r) }
    }

    /// One fresh fix, used by "save the current location".
    func capture(radius: Double, _ done: @escaping (CLLocation?) -> Void) {
        captureRadius = radius
        onCapture = done
        if status == .notDetermined {
            onAuth = { [weak self] in self?.lm.requestLocation() }
            lm.requestWhenInUseAuthorization()
        } else if fine {
            lm.requestLocation()
        } else {
            finishCapture(nil)
        }
    }

    private func finishCapture(_ loc: CLLocation?) {
        let cb = onCapture
        onCapture = nil
        cb?(loc)
    }

    // MARK: CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        authChanged()
    }

    @available(iOS 14.0, *)
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authChanged()
    }

    private func authChanged() {
        if status == .notDetermined { return }
        if let cb = onAuth { onAuth = nil; cb() }
        if Store.hasHome { register() }
        permsChanged?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finishCapture(locations.last)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finishCapture(nil)
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        guard region.identifier == regionId else { return }
        if !Store.running { Notifier.askArrive() }
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard region.identifier == regionId else { return }
        if Store.running { Notifier.askLeave() }
    }
}
