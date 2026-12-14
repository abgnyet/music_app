import UIKit
import WebKit
import AVFoundation
import MediaPlayer

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        true
    }

    func application(_ application: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: "Default", sessionRole: s.role)
        c.delegateClass = SceneDelegate.self
        return c
    }

    /// musicapp://play starts the music, same as the Shortcuts action.
    static func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "musicapp" else { return }
        let what = (url.host ?? url.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        if what == "play" || what.isEmpty { AutoPlay.shared.request() }
    }
}

/// The app runs as a scene (the current iOS way). Older non-scene apps may not be opened
/// by iOS from the lock-screen or Dynamic Island player.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = WebViewController()
        w.makeKeyAndVisible()
        window = w
        for c in options.urlContexts { AppDelegate.handle(c.url) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        for c in contexts { AppDelegate.handle(c.url) }
    }
}

final class WebViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    private var web: WKWebView!
    private let player = AVPlayer()
    private var timeObs: Any?
    private var itemObs: NSKeyValueObservation?
    private var waitObs: NSKeyValueObservation?
    private var wantPlay = false
    /// True while a new song is being prepared (cookies + new AVPlayerItem). The old item may be
    /// sitting at its end, so "play" must not restart it, and ticks must not tell the page it paused.
    private var loading = false
    private var loadGen = 0
    private var pendingSeek: Double?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var metaTitle = "", metaArtist = "", metaAlbum = ""
    private var artwork: MPMediaItemArtwork?
    private var artURL = ""
    private var server: URL = URL(string: "https://example.invalid")!
    private let key = "serverURL"
    private var pageLoaded = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 10/255, green: 10/255, blue: 15/255, alpha: 1)
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        // Keep the page's JavaScript running while the screen is locked, so it can pick and send
        // the next song when one ends. Without this iOS suspends the web content in the background.
        if cfg.responds(to: Selector(("_setAlwaysRunsAtForegroundPriority:"))) {
            cfg.setValue(true, forKey: "alwaysRunsAtForegroundPriority")
        }
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        if let path = Bundle.main.path(forResource: "shim", ofType: "js"), let js = try? String(contentsOfFile: path) {
            cfg.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        cfg.userContentController.add(self, name: "native")
        web = WKWebView(frame: view.bounds, configuration: cfg)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.isOpaque = false
        web.backgroundColor = view.backgroundColor
        web.navigationDelegate = self
        view.addSubview(web)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdTwo(_:)))
        hold.numberOfTouchesRequired = 2; hold.minimumPressDuration = 1.2; hold.cancelsTouchesInView = false
        view.addGestureRecognizer(hold)
        setupAudioSession()
        UIApplication.shared.beginReceivingRemoteControlEvents()
        setupRemote()
        AutoPlay.shared.controller = self
        if let saved = UserDefaults.standard.string(forKey: key), let u = URL(string: saved) { server = u; web.load(URLRequest(url: u)) }
        timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] _ in self?.tick() }
        NotificationCenter.default.addObserver(self, selector: #selector(itemEnded), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if UserDefaults.standard.string(forKey: key) == nil { askServer(message: "Enter your server address, for example https://name.ts.net") }
    }

    @objc private func holdTwo(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { askServer(message: "Change server address") }
    }

    private func askServer(message: String) {
        guard presentedViewController == nil else { return }
        let a = UIAlertController(title: "Server", message: message + "\n(To change it later, hold two fingers on the screen.)\n" + Self.diagnostics(), preferredStyle: .alert)
        a.addTextField { f in
            f.placeholder = "https://..."; f.keyboardType = .URL; f.autocapitalizationType = .none; f.autocorrectionType = .no
            f.text = UserDefaults.standard.string(forKey: self.key)
        }
        a.addAction(UIAlertAction(title: "Save", style: .default) { [weak self] _ in
            guard let self = self else { return }
            var t = (a.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && !t.contains("://") { t = "https://" + t }
            guard let u = URL(string: t), u.host != nil else { self.askServer(message: "That address does not look right. Try again."); return }
            UserDefaults.standard.set(t, forKey: self.key)
            self.server = u
            self.pageLoaded = false
            self.web.load(URLRequest(url: u))
        })
        if UserDefaults.standard.string(forKey: key) != nil { a.addAction(UIAlertAction(title: "Cancel", style: .cancel)) }
        present(a, animated: true)
    }

    /// Facts that show how the signing app installed this app, for checking why the
    /// lock-screen player cannot open it: the app's ID, the ID the signing profile allows,
    /// and the audio session settings.
    static func diagnostics() -> String {
        var profileID = "none"
        if let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
           let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let text = String(data: data, encoding: .isoLatin1),
           let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>"),
           let pd = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
           let pl = try? PropertyListSerialization.propertyList(from: pd, format: nil) as? [String: Any],
           let ent = pl["Entitlements"] as? [String: Any] {
            profileID = (ent["application-identifier"] as? String) ?? "?"
        }
        let s = AVAudioSession.sharedInstance()
        let mix = s.categoryOptions.contains(.mixWithOthers) ? "mix" : "solo"
        let cat = s.category.rawValue.replacingOccurrences(of: "AVAudioSessionCategory", with: "")
        return "App ID: \(Bundle.main.bundleIdentifier ?? "?")\nProfile: \(profileID)\nAudio: \(cat) \(mix)"
    }

    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { pageLoaded = false }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        pageLoaded = true
        runAutoplayIfReady()
    }

    /// Called when Shortcuts or musicapp://play asks for music. Waits for the page's own
    /// window.__autoplay (resume last queue, else Made for you); if the page never defines it,
    /// presses play on whatever is loaded.
    func runAutoplayIfReady() {
        guard pageLoaded, AutoPlay.shared.take() else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        js("""
        (function(){var n=0;(function go(){
          if(typeof window.__autoplay==='function'){try{window.__autoplay();}catch(e){}return;}
          if(++n>=40){if(window.__nat){window.__nat.action('play');}return;}
          setTimeout(go,250);
        })();})();
        """)
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        askServer(message: "Could not open the server. Check the address or your connection.")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: audio session
    private func setupAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    @objc private func interrupted(_ n: Notification) {
        guard let v = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let t = AVAudioSession.InterruptionType(rawValue: v) else { return }
        if t == .ended, wantPlay { try? AVAudioSession.sharedInstance().setActive(true); player.play() }
    }

    // MARK: bridge from the page
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let cmd = m["cmd"] as? String else { return }
        switch cmd {
        case "load":
            let u = (m["url"] as? String) ?? ""
            load(u)
        case "play":
            wantPlay = true; try? AVAudioSession.sharedInstance().setActive(true)
            if !loading { player.play() }   // while loading, the new item starts itself once ready
            updateNowPlaying()
        case "pause":
            wantPlay = false; player.pause(); updateNowPlaying()
        case "stop":
            wantPlay = false; loading = false; loadGen += 1; pendingSeek = nil
            player.pause(); player.replaceCurrentItem(with: nil); endBgTask()
        case "seek":
            let t = (m["t"] as? Double) ?? 0
            if loading { pendingSeek = t; break }
            player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        case "volume":
            player.volume = Float((m["v"] as? Double) ?? 1)
        case "rate":
            let r = Float((m["v"] as? Double) ?? 1)
            if wantPlay { player.rate = r }
        case "meta":
            metaTitle = (m["title"] as? String) ?? ""
            metaArtist = (m["artist"] as? String) ?? ""
            metaAlbum = (m["album"] as? String) ?? ""
            loadArtwork((m["art"] as? String) ?? "")
            updateNowPlaying()
        default: break
        }
    }

    private func load(_ s: String) {
        itemObs = nil; waitObs = nil
        guard !s.isEmpty, let url = URL(string: s) else { loading = false; player.replaceCurrentItem(with: nil); return }
        wantPlay = false
        loading = true; pendingSeek = nil
        loadGen += 1
        let gen = loadGen
        // AVPlayer does not share the web view's cookies, so pass the session cookie along.
        web.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            DispatchQueue.main.async {
                guard let self = self, gen == self.loadGen else { return }
                let opts: [String: Any] = [AVURLAssetHTTPCookiesKey: cookies.filter { url.host == $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) || (url.host ?? "").hasSuffix($0.domain) }]
                let asset = AVURLAsset(url: url, options: opts)
                let item = AVPlayerItem(asset: asset)
                item.preferredForwardBufferDuration = 0
                self.itemObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        if it.status == .readyToPlay {
                            let d = it.duration.seconds
                            self.js("__nat.meta(\(d.isFinite ? d : 0))")
                            self.updateNowPlaying()
                        } else if it.status == .failed { self.js("__nat.error()") }
                    }
                }
                self.waitObs = self.player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        switch p.timeControlStatus {
                        case .playing: self.js("__nat.playing()"); self.endBgTask()
                        case .waitingToPlayAtSpecifiedRate: if self.wantPlay { self.js("__nat.waiting()") }
                        default: break
                        }
                    }
                }
                self.player.replaceCurrentItem(with: item)
                self.loading = false
                if let t = self.pendingSeek, t > 0 { self.player.seek(to: CMTime(seconds: t, preferredTimescale: 600)) }
                self.pendingSeek = nil
                if self.wantPlay { self.player.play() }
            }
        }
    }

    private func tick() {
        guard !loading, let item = player.currentItem else { return }
        let t = player.currentTime().seconds
        let d = item.duration.seconds
        let playing = player.timeControlStatus != .paused
        js("__nat.tick(\(t.isFinite ? t : 0),\(d.isFinite ? d : 0),\(playing))")
        updateNowPlaying()
    }

    @objc private func itemEnded(_ n: Notification) {
        guard !loading, (n.object as? AVPlayerItem) === player.currentItem else { return }
        // Give the page time to choose and send the next song, even with the screen locked.
        endBgTask()
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "next-song") { [weak self] in self?.endBgTask() }
        js("__nat.ended()")
    }

    private func endBgTask() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }

    private func js(_ s: String) { web.evaluateJavaScript(s, completionHandler: nil) }

    // MARK: lock screen
    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.js("__nat.action('play')"); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.js("__nat.action('pause')"); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            self.js(self.player.timeControlStatus == .paused ? "__nat.action('play')" : "__nat.action('pause')"); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.js("__nat.action('nexttrack')"); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.js("__nat.action('previoustrack')"); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.js("__nat.action('seekto',\(e.positionTime))"); return .success }
    }

    private func updateNowPlaying() {
        guard player.currentItem != nil else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var i: [String: Any] = [
            MPMediaItemPropertyTitle: metaTitle, MPMediaItemPropertyArtist: metaArtist, MPMediaItemPropertyAlbumTitle: metaAlbum,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0,
            MPNowPlayingInfoPropertyPlaybackRate: player.timeControlStatus == .paused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { i[MPMediaItemPropertyPlaybackDuration] = d }
        if let a = artwork { i[MPMediaItemPropertyArtwork] = a }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = i
    }

    private func loadArtwork(_ s: String) {
        if s == artURL { return }
        artURL = s; artwork = nil
        guard !s.isEmpty, let u = URL(string: s, relativeTo: server)?.absoluteURL else { return }
        URLSession.shared.dataTask(with: u) { [weak self] data, _, _ in
            guard let self = self, let data = data, let img = UIImage(data: data), self.artURL == s else { return }
            DispatchQueue.main.async { self.artwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img }; self.updateNowPlaying() }
        }.resume()
    }

    // keep navigation inside the server; open anything else in Safari
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let u = a.request.url, a.navigationType == .linkActivated, u.host != server.host { UIApplication.shared.open(u); decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
}
