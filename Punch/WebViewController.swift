import UIKit
import WebKit

/// Hosts the same index.html as the Android app and gives it the same
/// window.TC bridge. The Android bridge answers synchronously; WKWebView can't,
/// so native keeps a snapshot of its state in window.__tcState and refreshes it
/// before every callback. Calls from the page go out as messages.
final class WebViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    static weak var current: WebViewController?

    private var web: WKWebView!
    private var lockView: UIView?
    private var unlocked = false
    private var prompting = false
    private var pageReady = false
    private var afterLoad: [() -> Void] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        WebViewController.current = self
        view.backgroundColor = .systemBackground

        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(LocalFiles(), forURLScheme: "punch")
        let ucc = WKUserContentController()
        ucc.add(WeakHandler(self), name: "tc")
        ucc.addUserScript(WKUserScript(source: bridgeJS(), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc
        cfg.websiteDataStore = .default()

        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.bounces = false
        web.allowsLinkPreview = false
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        web.load(URLRequest(url: URL(string: "punch://app/index.html")!))

        Geo.shared.permsChanged = { [weak self] in self?.refresh(then: "__tcPerms") }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(wentBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)

        if Store.locked && Lock.available() { showLock() }
    }

    // MARK: state snapshot

    private func state() -> [String: Any] {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return [
            "pending": Store.pendingList(),
            "perms": ["notif": Store.notifAllowed, "fine": Geo.shared.fine,
                      "background": Geo.shared.always, "home": Store.hasHome],
            "lock": Lock.infoJSON(),
            "version": v + " (iOS)",
        ]
    }

    private func json(_ o: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    /// Pushes a fresh snapshot, then calls window[fn](arg) if given.
    func refresh(then fn: String? = nil, arg: String = "") {
        let run = { [weak self] in
            guard let self = self else { return }
            var js = "window.__tcState=" + self.json(self.state()) + ";"
            if let fn = fn { js += "window.\(fn)&&window.\(fn)(\(arg));" }
            self.web.evaluateJavaScript(js, completionHandler: nil)
        }
        if pageReady { run() } else { afterLoad.append(run) }
    }

    @objc private func becameActive() {
        Notifier.refreshPermission { [weak self] in self?.refresh(then: "__tcSync") }
        if lockView != nil && !unlocked { promptUnlock() }
    }

    @objc private func wentBackground() {
        if Store.locked && Lock.available() { unlocked = false; showLock() }
    }

    /// A notification button that should land in the page right away.
    func handleAction(_ id: String) {
        let early = Notifier.handle(action: id)
        refresh(then: early ? "__tcEarly" : "__tcSync")
    }

    // MARK: messages from the page

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let cmd = m["cmd"] as? String else { return }
        switch cmd {
        case "clearPending":
            Store.clearPending(upTo: (m["at"] as? Double) ?? 0)
        case "setRunning":
            let r = (m["r"] as? Bool) ?? false
            let was = Store.running
            let place = (m["place"] as? String) ?? ""
            Store.setRunning(r, place: place, startedAt: (m["start"] as? Double) ?? 0)
            if r {
                if !was { Notifier.running(place: place) }
                Notifier.scheduleEvening(m["remind"] as? String)
            } else {
                Notifier.stopped()
            }
        case "setHome":
            Store.setHome(lat: (m["lat"] as? Double) ?? 0, lng: (m["lng"] as? Double) ?? 0, radius: (m["rad"] as? Double) ?? 250)
            Geo.shared.register()
            refresh(then: "__tcPerms")
        case "captureHere":
            let rad = (m["rad"] as? Double) ?? 250
            Geo.shared.capture(radius: rad) { [weak self] loc in
                guard let self = self else { return }
                guard let loc = loc else { self.refresh(then: "__tcHome", arg: "null"); return }
                Store.setHome(lat: loc.coordinate.latitude, lng: loc.coordinate.longitude, radius: rad)
                let ok = Geo.shared.register()
                self.refresh(then: "__tcHome", arg: self.json(["lat": loc.coordinate.latitude, "lng": loc.coordinate.longitude, "ok": ok]))
            }
        case "clearHome":
            Store.clearHome()
            Geo.shared.clear()
            refresh(then: "__tcPerms")
        case "askPerms":
            Notifier.requestPermission {
                Geo.shared.askPerms { [weak self] in
                    Notifier.refreshPermission { self?.refresh(then: "__tcPerms") }
                }
            }
        case "saveFile":
            saveFile(name: (m["n"] as? String) ?? "punch.txt", content: (m["c"] as? String) ?? "")
        case "share":
            present(activity([(m["t"] as? String) ?? ""]), animated: true)
        case "shareImage":
            shareImage(base64: (m["b"] as? String) ?? "",
                       name: (m["n"] as? String) ?? "punch.png",
                       text: (m["t"] as? String) ?? "")
        case "setLock":
            setLock((m["on"] as? Bool) ?? false)
        case "openSettings":
            Geo.openSettings()
        case "haptic":
            if m["p"] is [Any] { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            else { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        default:
            break
        }
    }

    private func activity(_ items: [Any]) -> UIActivityViewController {
        let a = UIActivityViewController(activityItems: items, applicationActivities: nil)
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
        return a
    }

    /// Shares the card the page drew: a real PNG file plus a text caption, so
    /// WhatsApp shows the picture and the words travel with it.
    private func shareImage(base64: String, name: String, text: String) {
        guard let data = Data(base64Encoded: base64) else {
            refresh(then: "__tcShared", arg: "false"); return
        }
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        do {
            try data.write(to: url, options: .atomic)
            var items: [Any] = [url]
            if !text.isEmpty { items.append(text) }
            present(activity(items), animated: true)
            refresh(then: "__tcShared", arg: "true")
        } catch {
            refresh(then: "__tcShared", arg: "false")
        }
    }

    /// Writes the export to a file and opens the share sheet, which includes
    /// "Save to Files" as well as mail and WhatsApp.
    private func saveFile(name: String, content: String) {
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        do {
            try content.data(using: .utf8)?.write(to: url, options: .atomic)
            present(activity([url]), animated: true)
            refresh(then: "__tcSaved", arg: "\"share\"")
        } catch {
            refresh(then: "__tcSaved", arg: "null")
        }
    }

    private func setLock(_ on: Bool) {
        if !on { Store.locked = false; refresh(then: "__tcLock", arg: "true"); return }
        if !Lock.available() { refresh(then: "__tcLock", arg: "false"); return }
        Lock.ask { [weak self] ok in
            if ok { Store.locked = true; self?.unlocked = true }
            self?.refresh(then: "__tcLock", arg: ok ? "true" : "false")
        }
    }

    // MARK: lock screen

    private func showLock() {
        if lockView != nil { return }
        let v = UIView()
        v.backgroundColor = UIColor(red: 0.05, green: 0.42, blue: 0.40, alpha: 1)
        v.translatesAutoresizingMaskIntoConstraints = false
        let b = UIButton(type: .system)
        b.setTitle("פתח את פאנץ׳", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = .boldSystemFont(ofSize: 20)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.addTarget(self, action: #selector(promptUnlock), for: .touchUpInside)
        v.addSubview(b)
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: view.topAnchor), v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            b.centerXAnchor.constraint(equalTo: v.centerXAnchor), b.centerYAnchor.constraint(equalTo: v.centerYAnchor),
        ])
        lockView = v
    }

    @objc private func promptUnlock() {
        if prompting || UIApplication.shared.applicationState != .active { return }
        if !Lock.available() { unlocked = true; lockView?.removeFromSuperview(); lockView = nil; return }
        prompting = true
        Lock.ask { [weak self] ok in
            guard let self = self else { return }
            self.prompting = false
            if ok { self.unlocked = true; self.lockView?.removeFromSuperview(); self.lockView = nil }
        }
    }

    // MARK: navigation

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady = true
        let q = afterLoad
        afterLoad = []
        q.forEach { $0() }
        // match the area behind the status bar to the page
        webView.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") { [weak self] r, _ in
            if let s = r as? String, let c = WebViewController.color(s) { self?.view.backgroundColor = c }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let u = action.request.url, let s = u.scheme, s != "punch", s != "about", s != "blob", s != "data" {
            UIApplication.shared.open(u)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "אישור", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "ביטול", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "אישור", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    static func color(_ css: String) -> UIColor? {
        let n = css.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
            .filter { !$0.isEmpty }.compactMap { Double($0) }
        guard n.count >= 3 else { return nil }
        if n.count >= 4 && n[3] == 0 { return nil }
        return UIColor(red: CGFloat(n[0] / 255), green: CGFloat(n[1] / 255), blue: CGFloat(n[2] / 255), alpha: 1)
    }

    // MARK: the bridge the page expects (same names as Android's window.TC)

    private func bridgeJS() -> String {
        return """
        (function(){
          window.__tcState = \(json(state()));
          function post(cmd, d){ try{ var m=d||{}; m.cmd=cmd; window.webkit.messageHandlers.tc.postMessage(m); }catch(e){} }
          function st(){ return window.__tcState||{}; }
          window.TC = {
            isNative: function(){ return true; },
            pending: function(){
              var p = st().pending||[]; window.__tcState.pending = [];
              if(p.length){ var m=0; p.forEach(function(e){ if(e.at>m) m=e.at; }); post('clearPending',{at:m}); }
              return JSON.stringify(p);
            },
            perms: function(){ return JSON.stringify(st().perms||{}); },
            lockInfo: function(){ return JSON.stringify(st().lock||{}); },
            appVersion: function(){ return st().version||""; },
            setRunning: function(r, place, start){
              var rem=null; try{ if(S.settings.remindOn) rem=S.settings.remindEnd; }catch(e){}
              post('setRunning',{r:!!r, place:String(place||""), start:Number(start)||0, remind:rem});
            },
            setHome: function(lat,lng,rad){
              post('setHome',{lat:Number(lat), lng:Number(lng), rad:Number(rad)||250});
              return !!((st().perms||{}).background);
            },
            captureHere: function(rad){ post('captureHere',{rad:Number(rad)||250}); },
            clearHome: function(){ post('clearHome'); },
            askPerms: function(){ post('askPerms'); },
            saveFile: function(n,c,m){ post('saveFile',{n:String(n), c:String(c), m:String(m||"")}); },
            share: function(t){ post('share',{t:String(t)}); },
            shareImage: function(b,n,t){ post('shareImage',{b:String(b), n:String(n), t:String(t||"")}); },
            setLock: function(on){ post('setLock',{on:!!on}); },
            openSecuritySettings: function(){ post('openSettings'); },
            openSettings: function(){ post('openSettings'); },
            simulate: function(){}
          };
          try{ Object.defineProperty(navigator,'vibrate',{configurable:true, value:function(p){ post('haptic',{p:p}); return true; }}); }catch(e){}
        })();
        """
    }
}

/// WKUserContentController holds its handlers strongly; this breaks the cycle.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(u, didReceive: m)
    }
}

/// Serves the bundled www folder on punch://app/ so localStorage has a stable,
/// persistent origin (file:// URLs don't reliably keep it).
private final class LocalFiles: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url,
              let root = Bundle.main.url(forResource: "www", withExtension: nil) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst()))
        guard let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "png": "image/png",
                     "svg": "image/svg+xml", "json": "application/json", "webmanifest": "application/manifest+json"]
        let mime = types[file.pathExtension.lowercased()] ?? "application/octet-stream"
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": mime + "; charset=utf-8", "Cache-Control": "no-cache"])!
        task.didReceive(resp)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
