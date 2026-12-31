import AppKit
import Foundation
import UniformTypeIdentifiers

private let appBundleID = "io.github.aling-lab.codex-glass-theme"
private let watcherLabel = "\(appBundleID).watcher"
private let targetBundleID = "com.openai.codex"
private let bootAnimBundleID = "community.dragoncodexboot.macos"
private let cdpPort = 9341
private let styleID = "codex-white-dragon-theme-style"
private let bgID = "codex-wd-bg"
private let bgImgID = "codex-wd-bg-img"
private let hasInitializedWatcherKey = "hasInitializedWatcherV1"

private let appSupportDir: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/CodexGlassTheme", isDirectory: true)
private let customImageURL: URL = appSupportDir.appendingPathComponent("custom-background.jpg")
private let watcherPlistURL: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/LaunchAgents/\(watcherLabel).plist")
private let logURL: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/CodexGlassTheme.log")

private func log(_ message: String) {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let line = "[\(formatter.string(from: Date()))] \(message)\n"
    let data = Data(line.utf8)
    if let handle = try? FileHandle(forWritingTo: logURL) {
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        try? handle.close()
    } else {
        try? FileManager.default.createDirectory(
            at: logURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: logURL)
    }
}

private func jsStringLiteral(_ value: String) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: [value]),
          let jsonArray = String(data: data, encoding: .utf8),
          jsonArray.count >= 2 else {
        return "\"\""
    }
    return String(jsonArray.dropFirst().dropLast())
}

private struct CDPTarget: Decodable {
    let id: String
    let type: String
    let url: String
    let webSocketDebuggerUrl: String?
}

private final class OneShotCDPClient: @unchecked Sendable {
    private let wsURL: URL
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private let lock = NSLock()
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var nextID = 1
    private var closed = false

    init(wsURL: URL) {
        self.wsURL = wsURL
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        self.session = URLSession(configuration: config)
    }

    private func allocateRequestID() -> Int {
        lock.withLock {
            let id = nextID
            nextID += 1
            return id
        }
    }

    private func isClosed() -> Bool {
        lock.withLock { closed }
    }

    private func storeContinuation(_ continuation: CheckedContinuation<[String: Any], Error>, for id: Int) -> Bool {
        lock.withLock {
            if closed { return false }
            pending[id] = continuation
            return true
        }
    }

    private func takeContinuation(for id: Int) -> CheckedContinuation<[String: Any], Error>? {
        lock.withLock { pending.removeValue(forKey: id) }
    }

    private func failAll(with error: Error) {
        let waiters = lock.withLock { () -> [CheckedContinuation<[String: Any], Error>] in
            closed = true
            let list = Array(pending.values)
            pending.removeAll()
            return list
        }
        for waiter in waiters {
            waiter.resume(throwing: error)
        }
    }

    func connect() {
        let ws = session.webSocketTask(with: wsURL)
        ws.maximumMessageSize = 16 * 1024 * 1024
        self.task = ws
        ws.resume()
        receiveLoop()
    }

    private func receiveLoop() {
        guard let task else { return }
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                let text: String?
                switch message {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: text = nil
                }
                if let text,
                   let data = text.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let id = obj["id"] as? Int,
                   let cont = self.takeContinuation(for: id) {
                    if let err = obj["error"] as? [String: Any] {
                        let msg = (err["message"] as? String) ?? "CDP error"
                        cont.resume(throwing: NSError(domain: "CDP", code: -1, userInfo: [NSLocalizedDescriptionKey: msg]))
                    } else {
                        cont.resume(returning: (obj["result"] as? [String: Any]) ?? [:])
                    }
                }
                if !self.isClosed() {
                    self.receiveLoop()
                }
            case .failure(let error):
                self.failAll(with: error)
            }
        }
    }

    func evaluate(_ expression: String) async throws -> Any? {
        guard let task else {
            throw NSError(domain: "CDP", code: -2, userInfo: [NSLocalizedDescriptionKey: "WebSocket unavailable"])
        }
        let id = allocateRequestID()
        let payload: [String: Any] = [
            "id": id,
            "method": "Runtime.evaluate",
            "params": ["expression": expression, "returnByValue": true]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        guard let text = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "CDP", code: -3, userInfo: [NSLocalizedDescriptionKey: "UTF-8 encode failed"])
        }

        let res = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
            guard storeContinuation(continuation, for: id) else {
                continuation.resume(throwing: NSError(domain: "CDP", code: -2, userInfo: [NSLocalizedDescriptionKey: "WebSocket closed"]))
                return
            }

            task.send(.string(text)) { [weak self] error in
                if let error, let cont = self?.takeContinuation(for: id) {
                    cont.resume(throwing: error)
                }
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + 6.0) { [weak self] in
                if let cont = self?.takeContinuation(for: id) {
                    cont.resume(throwing: NSError(domain: "CDP", code: -4, userInfo: [NSLocalizedDescriptionKey: "CDP timeout"]))
                }
            }
        }
        return (res["result"] as? [String: Any])?["value"]
    }

    func close() {
        failAll(with: NSError(domain: "CDP", code: -5, userInfo: [NSLocalizedDescriptionKey: "Closed"]))
        task?.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

private enum WatcherAgent {
    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: watcherPlistURL.path)
    }

    @discardableResult
    private static func runLaunchctl(_ arguments: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    static func install() throws {
        let executablePath = Bundle.main.executablePath ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        let plist: [String: Any] = [
            "Label": watcherLabel,
            "ProgramArguments": [executablePath, "--watch"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]
        try FileManager.default.createDirectory(
            at: watcherPlistURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(watcherLabel)"])
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: watcherPlistURL, options: .atomic)
        let status = runLaunchctl(["bootstrap", "gui/\(uid)", watcherPlistURL.path])
        if status != 0 {
            throw NSError(
                domain: "WatcherAgent",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "启动后台监听失败（launchctl exit \(status)）"]
            )
        }
        log("Installed and started watcher LaunchAgent: \(watcherLabel)")
    }

    static func uninstall() {
        let uid = getuid()
        let legacyLabels = [watcherLabel, "local.codex.whitedragon-theme", appBundleID]
        for label in legacyLabels {
            let plist = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/LaunchAgents/\(label).plist")
            _ = runLaunchctl(["bootout", "gui/\(uid)/\(label)"])
            if FileManager.default.fileExists(atPath: plist.path) {
                try? FileManager.default.removeItem(at: plist)
                log("Removed LaunchAgent: \(label)")
            }
        }
    }
}

private enum ThemeEngine {
    static func currentImageURL() -> URL? {
        if FileManager.default.fileExists(atPath: customImageURL.path) {
            return customImageURL
        }
        return Bundle.main.resourceURL?.appendingPathComponent("white-dragon.jpg")
    }

    static func loadAssets() -> (css: String, imageBase64: String)? {
        guard let cssURL = Bundle.main.resourceURL?.appendingPathComponent("theme.css"),
              let css = try? String(contentsOf: cssURL, encoding: .utf8),
              let imgURL = currentImageURL(),
              let imgData = try? Data(contentsOf: imgURL) else {
            return nil
        }
        return (css, imgData.base64EncodedString())
    }

    static func resolveTargetAppURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: targetBundleID),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        for path in ["/Applications/ChatGPT.app", "/Applications/Codex.app"] {
            if FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static func runningTargetApp() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == targetBundleID && !$0.isTerminated
        }
    }

    static func isDragonBootRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == bootAnimBundleID && !$0.isTerminated
        }
    }

    static func isProcessUsingCDP(pid: pid_t) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-p", "\(pid)", "-o", "args="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let args = String(data: data, encoding: .utf8) ?? ""
            return args.contains("--remote-debugging-port=\(cdpPort)")
        } catch {
            return false
        }
    }

    static func launchTargetWithCDP(appURL: URL) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = [
            "-a", appURL.path,
            "--args",
            "--remote-debugging-address=127.0.0.1",
            "--remote-debugging-port=\(cdpPort)"
        ]
        try? task.run()
    }

    static func fetchTargets() async -> [CDPTarget]? {
        guard let url = URL(string: "http://127.0.0.1:\(cdpPort)/json") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 1.5)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try JSONDecoder().decode([CDPTarget].self, from: data)
        } catch {
            return nil
        }
    }

    static func ensureInstalledIfPresent() async {
        guard let assets = loadAssets(),
              let targets = await fetchTargets() else { return }
        let pages = targets.filter {
            $0.type == "page" && $0.url.hasPrefix("app://-/index.html") && $0.webSocketDebuggerUrl != nil
        }
        guard !pages.isEmpty else { return }
        let checkExpr = "Boolean(document.getElementById(\(jsStringLiteral(styleID))) && document.getElementById(\(jsStringLiteral(bgID))) && document.getElementById(\(jsStringLiteral(bgImgID)))?.src)"
        let script = makeInjectScript(css: assets.css, imageBase64: assets.imageBase64)

        for target in pages {
            guard let wsStr = target.webSocketDebuggerUrl, let wsURL = URL(string: wsStr) else { continue }
            let client = OneShotCDPClient(wsURL: wsURL)
            client.connect()
            defer { client.close() }
            if let present = try? await client.evaluate(checkExpr) as? Bool, present {
                continue
            }
            if let value = try? await client.evaluate(script) as? [String: Any], (value["ok"] as? Bool) == true {
                log("Watcher applied theme to target \(target.id) (\(target.url))")
            }
        }
    }

    static func apply(onStatus: @escaping @MainActor (String) -> Void) async -> Result<Int, Error> {
        guard let assets = loadAssets() else {
            return .failure(NSError(domain: "Theme", code: 1, userInfo: [NSLocalizedDescriptionKey: "找不到内置主题资源"]))
        }

        if await fetchTargets() == nil {
            guard let appURL = resolveTargetAppURL() else {
                return .failure(NSError(domain: "Theme", code: 2, userInfo: [NSLocalizedDescriptionKey: "未找到 ChatGPT / Codex 应用"]))
            }

            if let running = runningTargetApp() {
                if !isProcessUsingCDP(pid: running.processIdentifier) {
                    if isDragonBootRunning() {
                        await onStatus("等待启动动画衔接…")
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                    }
                    if await fetchTargets() == nil {
                        await onStatus("正在启用主题模式重启 ChatGPT…")
                        log("Restarting ChatGPT with loopback CDP port \(cdpPort)")
                        running.terminate()
                        for _ in 0..<20 {
                            if running.isTerminated { break }
                            try? await Task.sleep(nanoseconds: 250_000_000)
                        }
                        if !running.isTerminated {
                            running.forceTerminate()
                            try? await Task.sleep(nanoseconds: 300_000_000)
                        }
                        launchTargetWithCDP(appURL: appURL)
                    }
                }
            } else {
                await onStatus("正在启动 ChatGPT…")
                log("Launching ChatGPT with loopback CDP port \(cdpPort)")
                launchTargetWithCDP(appURL: appURL)
            }
        }

        var pageTargets: [CDPTarget] = []
        for _ in 0..<45 {
            if let targets = await fetchTargets() {
                pageTargets = targets.filter {
                    $0.type == "page" && $0.url.hasPrefix("app://-/index.html") && $0.webSocketDebuggerUrl != nil
                }
                if !pageTargets.isEmpty { break }
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
        }

        guard !pageTargets.isEmpty else {
            return .failure(NSError(domain: "Theme", code: 3, userInfo: [NSLocalizedDescriptionKey: "连接 ChatGPT 超时，请重试"]))
        }

        let script = makeInjectScript(css: assets.css, imageBase64: assets.imageBase64)
        var appliedCount = 0
        var lastError: Error?

        for target in pageTargets {
            guard let wsStr = target.webSocketDebuggerUrl, let wsURL = URL(string: wsStr) else { continue }
            let client = OneShotCDPClient(wsURL: wsURL)
            client.connect()
            defer { client.close() }
            do {
                let value = try await client.evaluate(script)
                if let dict = value as? [String: Any], (dict["ok"] as? Bool) == true {
                    appliedCount += 1
                    log("Applied theme to target \(target.id) (\(target.url))")
                }
            } catch {
                lastError = error
                log("Apply error on \(target.id): \(error.localizedDescription)")
            }
        }

        if appliedCount > 0 {
            return .success(appliedCount)
        }
        return .failure(lastError ?? NSError(domain: "Theme", code: 4, userInfo: [NSLocalizedDescriptionKey: "主题注入失败"]))
    }

    static func uninstall() async -> Result<Int, Error> {
        WatcherAgent.uninstall()

        var removedCount = 0
        if let targets = await fetchTargets() {
            let pages = targets.filter {
                $0.type == "page" && $0.url.hasPrefix("app://-/index.html") && $0.webSocketDebuggerUrl != nil
            }
            let script = """
            (() => {
              if (typeof window.__codexGlassThemeUninstall === "function") {
                try { window.__codexGlassThemeUninstall(); } catch {}
              }
              const s = document.getElementById(\(jsStringLiteral(styleID)));
              if (s) s.remove();
              const b = document.getElementById(\(jsStringLiteral(bgID)));
              if (b) b.remove();
              if (window.__codexWdBgBlobUrl) {
                try { URL.revokeObjectURL(window.__codexWdBgBlobUrl); } catch {}
                window.__codexWdBgBlobUrl = null;
              }
              return true;
            })()
            """
            for target in pages {
                guard let wsStr = target.webSocketDebuggerUrl, let wsURL = URL(string: wsStr) else { continue }
                let client = OneShotCDPClient(wsURL: wsURL)
                client.connect()
                defer { client.close() }
                if (try? await client.evaluate(script)) != nil {
                    removedCount += 1
                    log("Uninstalled theme from target \(target.id)")
                }
            }
        }
        return .success(removedCount)
    }

    private static func makeInjectScript(css: String, imageBase64: String) -> String {
        """
        (() => {
          const styleId = \(jsStringLiteral(styleID));
          const bgId = \(jsStringLiteral(bgID));
          const imgId = \(jsStringLiteral(bgImgID));
          const css = \(jsStringLiteral(css));
          const b64 = \(jsStringLiteral(imageBase64));

          if (window.__codexGlassThemeObserver) {
            try { window.__codexGlassThemeObserver.disconnect(); } catch {}
            window.__codexGlassThemeObserver = null;
          }

          const makeBlobUrl = () => {
            const bin = atob(b64);
            const len = bin.length;
            const bytes = new Uint8Array(len);
            for (let i = 0; i < len; i++) bytes[i] = bin.charCodeAt(i);
            const blob = new Blob([bytes], { type: "image/jpeg" });
            return URL.createObjectURL(blob);
          };

          const ensureInstalled = (forceNewImage) => {
            const headParent = document.head || document.documentElement;
            if (!headParent) return false;
            let styleEl = document.getElementById(styleId);
            if (!styleEl) {
              styleEl = document.createElement("style");
              styleEl.id = styleId;
              headParent.appendChild(styleEl);
            }
            if (styleEl.textContent !== css) styleEl.textContent = css;

            if (!document.body) return false;
            let bgEl = document.getElementById(bgId);
            let imgEl = document.getElementById(imgId);
            const needBlob = forceNewImage || !imgEl || !imgEl.src || !window.__codexWdBgBlobUrl;
            if (!bgEl) {
              bgEl = document.createElement("div");
              bgEl.id = bgId;
              bgEl.setAttribute("aria-hidden", "true");
              document.body.prepend(bgEl);
            }
            if (!imgEl) {
              imgEl = document.createElement("img");
              imgEl.id = imgId;
              imgEl.alt = "";
              imgEl.decoding = "sync";
              bgEl.appendChild(imgEl);
            }
            if (needBlob) {
              const nextUrl = makeBlobUrl();
              const prevUrl = window.__codexWdBgBlobUrl;
              imgEl.src = nextUrl;
              window.__codexWdBgBlobUrl = nextUrl;
              if (prevUrl && prevUrl !== nextUrl) {
                try { URL.revokeObjectURL(prevUrl); } catch {}
              }
            }
            return true;
          };

          ensureInstalled(true);

          const observer = new MutationObserver(() => {
            if (!document.getElementById(styleId) || !document.getElementById(bgId) || !document.getElementById(imgId)?.src) {
              ensureInstalled(false);
            }
          });
          if (document.documentElement) {
            observer.observe(document.documentElement, { childList: true, subtree: true });
          }
          window.__codexGlassThemeObserver = observer;

          window.__codexGlassThemeUninstall = () => {
            if (window.__codexGlassThemeObserver) {
              try { window.__codexGlassThemeObserver.disconnect(); } catch {}
              window.__codexGlassThemeObserver = null;
            }
            const s = document.getElementById(styleId);
            if (s) s.remove();
            const b = document.getElementById(bgId);
            if (b) b.remove();
            if (window.__codexWdBgBlobUrl) {
              try { URL.revokeObjectURL(window.__codexWdBgBlobUrl); } catch {}
              window.__codexWdBgBlobUrl = null;
            }
          };

          return {
            ok: true,
            hasStyle: !!document.getElementById(styleId),
            hasBg: !!document.getElementById(bgId)
          };
        })();
        """
    }
}

@MainActor
private final class WatchController {
    private var launchObserver: NSObjectProtocol?
    private var activateObserver: NSObjectProtocol?
    private var handlingLaunch = false
    private var lastActivateCheck = Date.distantPast

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        launchObserver = ws.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: NSWorkspace.shared,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == targetBundleID else { return }
            Task { @MainActor [weak self] in self?.handleChatGPTLaunch(app) }
        }
        activateObserver = ws.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: NSWorkspace.shared,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == targetBundleID else { return }
            Task { @MainActor [weak self] in self?.handleChatGPTActivate() }
        }
        log("Watcher started (--watch mode)")
        Task.detached(priority: .utility) {
            await ThemeEngine.ensureInstalledIfPresent()
        }
    }

    private func handleChatGPTLaunch(_ app: NSRunningApplication) {
        guard !handlingLaunch else { return }
        handlingLaunch = true
        let dragonRunning = ThemeEngine.isDragonBootRunning()
        log("Watcher detected ChatGPT launch pid=\(app.processIdentifier) dragonRunning=\(dragonRunning)")
        Task.detached(priority: .utility) { [weak self] in
            defer {
                DispatchQueue.main.async {
                    self?.handlingLaunch = false
                }
            }
            if dragonRunning {
                // Let DragonCodexBoot finish its anti-flash CDP relaunch on port 9341.
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                if await ThemeEngine.fetchTargets() == nil {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            } else {
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
            _ = await ThemeEngine.apply { _ in }
        }
    }

    private func handleChatGPTActivate() {
        let now = Date()
        guard now.timeIntervalSince(lastActivateCheck) >= 10 else { return }
        lastActivateCheck = now
        Task.detached(priority: .utility) {
            await ThemeEngine.ensureInstalledIfPresent()
        }
    }
}

private final class PreviewImageView: NSView {
    private let imageLayer = CALayer()
    private var imageSize: CGSize = .zero
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(calibratedRed: 0.59, green: 0.46, blue: 0.79, alpha: 0.22).cgColor
        layer?.backgroundColor = NSColor.white.cgColor
        imageLayer.contentsGravity = .resize
        layer?.addSublayer(imageLayer)
        toolTip = "点击可更换自定义背景图片（PNG / JPG / WebP / HEIC）"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setImage(_ image: NSImage?) {
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        imageSize = CGSize(width: cg.width, height: cg.height)
        imageLayer.contents = cg
        layoutImage()
    }

    override func layout() {
        super.layout()
        layoutImage()
    }

    private func layoutImage() {
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let scale = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = CGRect(x: bounds.width - w, y: (bounds.height - h) * 0.5, width: w, height: h)
        CATransaction.commit()
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick?()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let watchMode = CommandLine.arguments.contains("--watch")
    private var watchController: WatchController?
    private var window: NSWindow!
    private var previewView: PreviewImageView!
    private var statusLabel: NSTextField!
    private var watcherSwitch: NSSwitch!
    private var applyButton: NSButton!
    private var uninstallButton: NSButton!
    private var isBusy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if watchMode {
            NSApp.setActivationPolicy(.accessory)
            watchController = WatchController()
            watchController?.start()
            return
        }

        NSApp.setActivationPolicy(.regular)
        log("CodexGlassTheme v1.1.0 GUI launched")
        buildWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: hasInitializedWatcherKey) {
            defaults.set(true, forKey: hasInitializedWatcherKey)
            do {
                try WatcherAgent.install()
                watcherSwitch.state = .on
            } catch {
                watcherSwitch.state = .off
                log("First-run watcher install failed: \(error.localizedDescription)")
            }
        } else {
            watcherSwitch.state = WatcherAgent.isInstalled ? .on : .off
        }

        applyTheme()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !watchMode
    }

    private func buildWindow() {
        let rect = NSRect(x: 0, y: 0, width: 380, height: 328)
        window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "CodexGlassTheme"
        window.isReleasedWhenClosed = false
        window.center()

        let content = NSView(frame: rect)
        content.wantsLayer = true
        window.contentView = content

        previewView = PreviewImageView(frame: NSRect(x: 20, y: 176, width: 340, height: 132))
        if let imgURL = ThemeEngine.currentImageURL() {
            previewView.setImage(NSImage(contentsOf: imgURL))
        }
        previewView.onClick = { [weak self] in
            self?.chooseCustomImage()
        }
        content.addSubview(previewView)

        let titleLabel = NSTextField(labelWithString: "CodexGlassTheme · 白龙柔光")
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.frame = NSRect(x: 20, y: 140, width: 340, height: 24)
        content.addSubview(titleLabel)

        statusLabel = NSTextField(labelWithString: "正在自动应用主题…")
        statusLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.frame = NSRect(x: 20, y: 114, width: 340, height: 20)
        content.addSubview(statusLabel)

        let switchRow = NSView(frame: NSRect(x: 28, y: 66, width: 324, height: 38))
        switchRow.wantsLayer = true
        switchRow.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        switchRow.layer?.cornerRadius = 10
        switchRow.layer?.borderWidth = 1
        switchRow.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        content.addSubview(switchRow)

        let switchTitle = NSTextField(labelWithString: "后台监听")
        switchTitle.font = .systemFont(ofSize: 13, weight: .medium)
        switchTitle.frame = NSRect(x: 12, y: 15, width: 120, height: 17)
        switchRow.addSubview(switchTitle)

        let switchSubtitle = NSTextField(labelWithString: "重开 ChatGPT 自动应用（登录项）")
        switchSubtitle.font = .systemFont(ofSize: 11, weight: .regular)
        switchSubtitle.textColor = .secondaryLabelColor
        switchSubtitle.frame = NSRect(x: 12, y: 3, width: 240, height: 14)
        switchRow.addSubview(switchSubtitle)

        watcherSwitch = NSSwitch(frame: NSRect(x: 274, y: 8, width: 38, height: 22))
        watcherSwitch.target = self
        watcherSwitch.action = #selector(watcherSwitchToggled)
        watcherSwitch.state = WatcherAgent.isInstalled ? .on : .off
        switchRow.addSubview(watcherSwitch)

        applyButton = NSButton(title: "应用主题", target: self, action: #selector(applyButtonTapped))
        applyButton.bezelStyle = .rounded
        applyButton.keyEquivalent = "\r"
        applyButton.controlSize = .large
        applyButton.frame = NSRect(x: 42, y: 18, width: 140, height: 34)
        content.addSubview(applyButton)

        uninstallButton = NSButton(title: "卸载主题", target: self, action: #selector(uninstallButtonTapped))
        uninstallButton.bezelStyle = .rounded
        uninstallButton.controlSize = .large
        uninstallButton.frame = NSRect(x: 198, y: 18, width: 140, height: 34)
        content.addSubview(uninstallButton)
    }

    private func setBusy(_ busy: Bool, status: String? = nil) {
        isBusy = busy
        applyButton.isEnabled = !busy
        uninstallButton.isEnabled = !busy
        watcherSwitch.isEnabled = !busy
        if let status {
            statusLabel.stringValue = status
        }
    }

    @objc private func watcherSwitchToggled() {
        if watcherSwitch.state == .on {
            do {
                try WatcherAgent.install()
                statusLabel.textColor = .systemGreen
                statusLabel.stringValue = "✓ 已开启后台监听（重开 ChatGPT 自动应用）"
            } catch {
                watcherSwitch.state = .off
                statusLabel.textColor = .systemRed
                statusLabel.stringValue = error.localizedDescription
            }
        } else {
            WatcherAgent.uninstall()
            statusLabel.textColor = .secondaryLabelColor
            statusLabel.stringValue = "已关闭并卸载后台监听进程"
        }
    }

    @objc private func applyButtonTapped() {
        applyTheme()
    }

    @objc private func uninstallButtonTapped() {
        uninstallTheme()
    }

    private func applyTheme() {
        guard !isBusy else { return }
        setBusy(true, status: "正在应用主题…")
        Task { @MainActor in
            let result = await ThemeEngine.apply { [weak self] msg in
                self?.statusLabel.stringValue = msg
            }
            switch result {
            case .success:
                self.statusLabel.textColor = NSColor.systemGreen
                let suffix = self.watcherSwitch.state == .on ? "（后台监听已开启）" : ""
                self.setBusy(false, status: "✓ 已应用，可直接关闭窗口\(suffix)")
            case .failure(let error):
                self.statusLabel.textColor = NSColor.systemRed
                self.setBusy(false, status: error.localizedDescription)
            }
        }
    }

    private func uninstallTheme() {
        guard !isBusy else { return }
        setBusy(true, status: "正在卸载主题与后台监听…")
        Task { @MainActor in
            _ = await ThemeEngine.uninstall()
            self.watcherSwitch.state = .off
            try? FileManager.default.removeItem(at: customImageURL)
            if let defaultURL = Bundle.main.resourceURL?.appendingPathComponent("white-dragon.jpg") {
                self.previewView.setImage(NSImage(contentsOf: defaultURL))
            }
            self.statusLabel.textColor = .secondaryLabelColor
            self.setBusy(false, status: "✓ 已卸载主题与后台监听，ChatGPT 已恢复原生外观")
        }
    }

    private func chooseCustomImage() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择自定义背景图片"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
            proc.arguments = ["-s", "format", "jpeg", "-s", "formatOptions", "90", "-Z", "2560", url.path, "--out", customImageURL.path]
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0, let preview = NSImage(contentsOf: customImageURL) else {
                statusLabel.textColor = .systemRed
                statusLabel.stringValue = "无法读取所选图片，请使用 PNG / JPG"
                return
            }
            previewView.setImage(preview)
            applyTheme()
        } catch {
            statusLabel.textColor = .systemRed
            statusLabel.stringValue = "更换背景失败：\(error.localizedDescription)"
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
