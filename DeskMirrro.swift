import AppKit
import Network
import WebKit
import Darwin

@main
struct DeskMirrroMain {
    static func main() {
        let application = NSApplication.shared
        let delegate = DeskMirrroAppDelegate()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        application.run()
        _ = delegate
    }
}

final class DeskMirrroAppDelegate: NSObject, NSApplicationDelegate, WKUIDelegate, NSWindowDelegate {
    private let networkQueue = DispatchQueue(label: "app.mirrordesk.lan-server")
    private var listener: NWListener?
    private var mainWindow: NSWindow?
    private var mainWebView: WKWebView?
    private var childWindows: [ObjectIdentifier: NSWindow] = [:]
    private var rooms: [String: Room] = [:]
    private var serverPort: UInt16 = 0

    private struct Signal {
        let id: Int
        let target: String
        let type: String
        let payload: Any
    }
    private struct Room {
        let expires: Date
        var nextID = 1
        var signals: [Signal] = []
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installApplicationMenu()
        let window = makeWindow(title: "Desk Mirrro", size: NSSize(width: 1120, height: 790))
        mainWindow = window
        let webView = makeWebView(configuration: WKWebViewConfiguration())
        mainWebView = webView
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        do { try startLANServer() } catch { showStartupError(error.localizedDescription) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        listener?.cancel()
        childWindows.values.forEach { $0.close() }
        childWindows.removeAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        let child = makeWebView(configuration: configuration)
        let childWindow = makeWindow(title: "Desk Mirrro Receiver", size: NSSize(width: 980, height: 740))
        childWindow.contentView = child
        childWindow.center()
        childWindows[ObjectIdentifier(child)] = childWindow
        childWindow.makeKeyAndOrderFront(nil)
        child.load(navigationAction.request)
        return child
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let window = childWindows.removeValue(forKey: ObjectIdentifier(webView)) else { return }
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let key = childWindows.first(where: { $0.value === window })?.key { childWindows.removeValue(forKey: key) }
    }

    private func makeWebView(configuration: WKWebViewConfiguration) -> WKWebView {
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.uiDelegate = self
        view.setValue(false, forKey: "drawsBackground")
        return view
    }

    private func makeWindow(title: String, size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.minSize = NSSize(width: 760, height: 620)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.backgroundColor = NSColor(calibratedRed: 0.965, green: 0.973, blue: 0.992, alpha: 1)
        return window
    }

    private func installApplicationMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "About Desk Mirrro", action: #selector(showAbout), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Desk Mirrro", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
    }

    @objc private func showAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Desk Mirrro", .applicationVersion: "1.0", .version: "Local Mac-to-Windows screen mirroring"])
    }

    private func startLANServer() throws {
        let server = try NWListener(using: .tcp, on: .any)
        server.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                guard let self, let port = server.port?.rawValue else { return }
                self.serverPort = port
                DispatchQueue.main.async {
                    let url = URL(string: "http://127.0.0.1:\(port)/")!
                    self.mainWebView?.load(URLRequest(url: url))
                }
            case .failed(let error): self?.showStartupError(error.localizedDescription)
            default: break
            }
        }
        server.newConnectionHandler = { [weak self] in self?.serve($0) }
        listener = server
        server.start(queue: networkQueue)
    }

    private func serve(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak self] state in
            guard case .ready = state else { return }
            self?.receiveRequest(on: connection, accumulated: Data())
        }
        connection.start(queue: networkQueue)
    }

    private func receiveRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            var bytes = accumulated
            if let data { bytes.append(data) }
            if error != nil || (complete && data == nil) {
                self?.sendResponse(status: "400 Bad Request", body: Data("Bad request".utf8), type: "text/plain; charset=utf-8", over: connection)
                return
            }
            let delimiter = Data([13, 10, 13, 10])
            guard let headerRange = bytes.range(of: delimiter) else {
                guard bytes.count < 1_000_000 else {
                    self?.sendResponse(status: "413 Payload Too Large", body: Data(), type: "text/plain", over: connection); return
                }
                self?.receiveRequest(on: connection, accumulated: bytes)
                return
            }
            let headerData = bytes[..<headerRange.lowerBound]
            let headers = String(data: headerData, encoding: .utf8) ?? ""
            let requestLine = headers.components(separatedBy: "\r\n").first ?? ""
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self?.sendResponse(status: "400 Bad Request", body: Data("Bad request".utf8), type: "text/plain; charset=utf-8", over: connection); return
            }
            let method = String(parts[0])
            let target = String(parts[1])
            let contentLength = headers.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "0") } ?? 0
            let bodyStart = headerRange.upperBound
            let bodyCount = bytes.count - bodyStart
            guard contentLength <= 1_000_000 else {
                self?.sendResponse(status: "413 Payload Too Large", body: Data(), type: "text/plain", over: connection); return
            }
            if bodyCount < contentLength {
                self?.receiveRequest(on: connection, accumulated: bytes)
                return
            }
            let body = Data(bytes[bodyStart..<bodyStart + contentLength])
            self?.route(method: method, target: target, body: body, over: connection)
        }
    }

    private func route(method: String, target: String, body: Data, over connection: NWConnection) {
        func sendJSON(_ value: [String: Any], status: String = "200 OK") {
            let data = (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])) ?? Data("{}".utf8)
            sendResponse(status: status, body: data, type: "application/json; charset=utf-8", over: connection)
        }
        guard let components = URLComponents(string: "http://localhost\(target)") else {
            sendResponse(status: "400 Bad Request", body: Data(), type: "text/plain", over: connection); return
        }
        let path = components.path
        if path == "/api/info" && method == "GET" {
            let addresses = lanIPv4Addresses()
            var info: [String: Any] = ["port": Int(serverPort), "addresses": addresses]
            if let address = addresses.first { info["url"] = "http://\(address):\(serverPort)/" }
            sendJSON(info)
            return
        }
        if path == "/api/room" && method == "POST" {
            reapRooms()
            var code = String(format: "%06d", Int.random(in: 0...999_999))
            while rooms[code] != nil { code = String(format: "%06d", Int.random(in: 0...999_999)) }
            rooms[code] = Room(expires: Date().addingTimeInterval(1800))
            sendJSON(["room": code, "expiresIn": 1800])
            return
        }
        if path == "/api/room" && method == "GET" {
            let code = components.queryItems?.first(where: { $0.name == "code" })?.value ?? ""
            reapRooms()
            sendJSON(["exists": rooms[code] != nil])
            return
        }
        if path == "/api/signal" && method == "POST" {
            guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
                  let room = object["room"] as? String, var state = rooms[room],
                  let from = object["from"] as? String, ["sender", "receiver"].contains(from),
                  let type = object["type"] as? String,
                  ["offer", "answer", "candidate", "receiver-ready", "stop", "receiver-leave"].contains(type) else {
                sendJSON(["error": "Invalid or expired room"], status: "400 Bad Request"); return
            }
            let payload = object["payload"] ?? NSNull()
            state.signals.append(Signal(id: state.nextID, target: from == "sender" ? "receiver" : "sender", type: type, payload: payload))
            state.nextID += 1
            if state.signals.count > 500 { state.signals.removeFirst(state.signals.count - 500) }
            rooms[room] = state
            sendJSON(["ok": true])
            return
        }
        if path == "/api/signals" && method == "GET" {
            let query = Dictionary(components.queryItems?.map { ($0.name, $0.value ?? "") } ?? [], uniquingKeysWith: { _, last in last })
            let code = query["room"] ?? ""
            let role = query["role"] ?? ""
            let after = Int(query["after"] ?? "0") ?? 0
            guard let state = rooms[code], ["sender", "receiver"].contains(role) else {
                sendJSON(["error": "Room unavailable", "messages": []], status: "404 Not Found"); return
            }
            let messages = state.signals.filter { $0.target == role && $0.id > after }.map { ["id": $0.id, "type": $0.type, "payload": $0.payload] as [String: Any] }
            sendJSON(["messages": messages])
            return
        }
        let resource: String
        switch path {
        case "/", "/index.html": resource = "index.html"
        case "/styles.css": resource = "styles.css"
        case "/app.js": resource = "app.js"
        default:
            sendResponse(status: "404 Not Found", body: Data("Not found".utf8), type: "text/plain; charset=utf-8", over: connection); return
        }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(resource), let data = try? Data(contentsOf: url) else {
            sendResponse(status: "500 Internal Server Error", body: Data("App resource unavailable".utf8), type: "text/plain; charset=utf-8", over: connection); return
        }
        let type = resource.hasSuffix(".html") ? "text/html; charset=utf-8" : resource.hasSuffix(".css") ? "text/css; charset=utf-8" : "text/javascript; charset=utf-8"
        sendResponse(status: "200 OK", body: data, type: type, over: connection)
    }

    private func reapRooms() { rooms = rooms.filter { $0.value.expires > Date() } }

    private func lanIPv4Addresses() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var results: [(String, String)] = []
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let item = current {
            let entry = item.pointee
            defer { current = entry.ifa_next }
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  (Int32(entry.ifa_flags) & IFF_UP) != 0,
                  let name = String(validatingUTF8: entry.ifa_name), name.hasPrefix("en") else { continue }
            var address = addr.pointee
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(&address, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            if result == 0, let ip = String(validatingUTF8: host), !ip.hasPrefix("127."), !ip.hasPrefix("169.254.") {
                results.append((name, ip))
            }
        }
        return Array(Set(results.map(\.1))).sorted { lhs, rhs in
            let l = results.first(where: { $0.1 == lhs })?.0 ?? ""
            let r = results.first(where: { $0.1 == rhs })?.0 ?? ""
            return l < r
        }
    }

    private func sendResponse(status: String, body: Data, type: String, over connection: NWConnection) {
        var response = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n".utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func showStartupError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            let alert = NSAlert()
            alert.messageText = "Desk Mirrro could not start"
            alert.informativeText = message
            alert.alertStyle = .critical
            alert.addButton(withTitle: "Quit")
            alert.beginSheetModal(for: self?.mainWindow ?? NSWindow()) { _ in NSApp.terminate(nil) }
        }
    }
}
