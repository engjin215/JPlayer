import Foundation
import Network
import Observation
#if canImport(UIKit)
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
#endif

@MainActor
@Observable
final class LANRemoteSearchServer {
    static let shared = LANRemoteSearchServer()

    static let preferredPort: UInt16 = 18080

    private(set) var isRunning = false
    private(set) var serverURL: String?
    private(set) var lastReceivedQuery: String?
    private(set) var errorMessage: String?

    var onReceiveQuery: ((_ query: String, _ isAI: Bool) -> Void)?

    private var listenerBox: HTTPListenerBox?

    private init() {}

    func start() {
        if let listenerBox, listenerBox.isActive {
            refreshServerURL(port: listenerBox.boundPort)
            return
        }

        errorMessage = nil
        let box = HTTPListenerBox(
            preferredPort: Self.preferredPort,
            onReady: { [weak self] port in
                Task { @MainActor in
                    guard let self else { return }
                    self.isRunning = true
                    self.errorMessage = nil
                    self.refreshServerURL(port: port)
                }
            },
            onFail: { [weak self] message in
                Task { @MainActor in
                    guard let self else { return }
                    self.isRunning = false
                    self.serverURL = nil
                    self.errorMessage = message
                }
            },
            onQuery: { [weak self] query, isAI in
                Task { @MainActor in
                    guard let self else { return }
                    self.lastReceivedQuery = query
                    self.onReceiveQuery?(query, isAI)
                }
            }
        )
        listenerBox = box
        box.start()
    }

    func stop() {
        listenerBox?.stop()
        listenerBox = nil
        isRunning = false
        serverURL = nil
    }

    func restart() {
        stop()
        start()
    }

    private func refreshServerURL(port: UInt16?) {
        guard let port, port > 0 else {
            serverURL = nil
            return
        }
        guard let ip = Self.localIPv4Address() else {
            serverURL = nil
            errorMessage = "未检测到可用的局域网 IPv4 地址，请确认 Apple TV 已连接 Wi-Fi 或以太网。"
            return
        }
        serverURL = "http://\(ip):\(port)"
    }

    nonisolated static func localIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return nil
        }
        defer { freeifaddrs(ifaddr) }

        var preferredAddress: String?
        var fallbackAddress: String?

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            let interface = current.pointee
            defer { cursor = interface.ifa_next }

            guard let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let flags = Int32(interface.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else {
                continue
            }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }

            let ip = String(cString: hostname)
            guard !ip.isEmpty, !ip.hasPrefix("169.254.") else { continue }

            let name = String(cString: interface.ifa_name)
            if name == "en0" {
                return ip
            }
            if name == "en1" && preferredAddress == nil {
                preferredAddress = ip
            } else if fallbackAddress == nil {
                fallbackAddress = ip
            }
        }

        return preferredAddress ?? fallbackAddress
    }
}

private final class HTTPListenerBox: @unchecked Sendable {
    private static let maxRequestBytes = 64 * 1024

    private let queue = DispatchQueue(label: "com.xptvplayer.lansearch")
    private let preferredPort: UInt16
    private let onReady: @Sendable (UInt16) -> Void
    private let onFail: @Sendable (String) -> Void
    private let onQuery: @Sendable (String, Bool) -> Void

    private var listener: NWListener?
    private var didFallBackToEphemeral = false
    private var isStopped = false
    private var _isActive = false
    private var _boundPort: UInt16?
    private let lock = NSLock()

    var isActive: Bool {
        lock.withLock { _isActive }
    }

    var boundPort: UInt16? {
        lock.withLock { _boundPort }
    }

    init(
        preferredPort: UInt16,
        onReady: @escaping @Sendable (UInt16) -> Void,
        onFail: @escaping @Sendable (String) -> Void,
        onQuery: @escaping @Sendable (String, Bool) -> Void
    ) {
        self.preferredPort = preferredPort
        self.onReady = onReady
        self.onFail = onFail
        self.onQuery = onQuery
    }

    func start() {
        queue.async {
            self.isStopped = false
            self.didFallBackToEphemeral = false
            self.startListener(port: NWEndpoint.Port(rawValue: self.preferredPort))
        }
    }

    func stop() {
        queue.async {
            self.isStopped = true
            self.lock.withLock {
                self._isActive = false
                self._boundPort = nil
            }
            self.listener?.cancel()
            self.listener = nil
        }
    }

    private func startListener(port: NWEndpoint.Port?) {
        guard !isStopped else { return }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true

        let newListener: NWListener
        do {
            if let port {
                newListener = try NWListener(using: parameters, on: port)
            } else {
                newListener = try NWListener(using: parameters)
            }
        } catch {
            if port != nil && !didFallBackToEphemeral {
                didFallBackToEphemeral = true
                startListener(port: nil)
                return
            }
            lock.withLock {
                _isActive = false
                _boundPort = nil
            }
            onFail("无法启动本地搜片服务：\(error.localizedDescription)")
            return
        }

        listener?.cancel()
        listener = newListener

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            guard let self, let newListener, self.listener === newListener else { return }
            switch state {
            case .ready:
                let actualPort = newListener.port?.rawValue ?? self.preferredPort
                self.lock.withLock {
                    self._isActive = true
                    self._boundPort = actualPort
                }
                self.onReady(actualPort)
            case .failed(let error):
                if port != nil && !self.didFallBackToEphemeral && !self.isStopped {
                    self.didFallBackToEphemeral = true
                    newListener.cancel()
                    self.startListener(port: nil)
                    return
                }
                self.lock.withLock {
                    self._isActive = false
                    self._boundPort = nil
                }
                if !self.isStopped {
                    self.onFail("本地搜片服务启动失败：\(error.localizedDescription)")
                }
            case .cancelled:
                self.lock.withLock {
                    self._isActive = false
                    self._boundPort = nil
                }
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        newListener.start(queue: queue)
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(connection: connection, buffer: Data())
    }

    private func receiveHTTPRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }

            if accumulated.count > Self.maxRequestBytes {
                self.sendResponse(
                    connection: connection,
                    status: "413 Payload Too Large",
                    contentType: "application/json; charset=utf-8",
                    body: Data(#"{"ok":false,"error":"请求体过大"}"#.utf8)
                )
                return
            }

            if let parsed = Self.parseHTTPRequestIfComplete(accumulated) {
                self.routeRequest(parsed, connection: connection)
                return
            }

            if isComplete {
                self.sendResponse(
                    connection: connection,
                    status: "400 Bad Request",
                    contentType: "application/json; charset=utf-8",
                    body: Data(#"{"ok":false,"error":"请求不完整"}"#.utf8)
                )
                return
            }

            self.receiveHTTPRequest(connection: connection, buffer: accumulated)
        }
    }

    private struct ParsedHTTPRequest {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    private static let headerSeparator = Data("\r\n\r\n".utf8)

    private static func parseHTTPRequestIfComplete(_ buffer: Data) -> ParsedHTTPRequest? {
        guard let separatorRange = buffer.range(of: headerSeparator) else {
            return nil
        }

        let headerData = buffer[..<separatorRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return nil
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return nil
        }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return nil
        }

        let method = parts[0].uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            headers[key] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = separatorRange.upperBound
        let availableBodyBytes = buffer.count - bodyStart
        guard availableBodyBytes >= contentLength else {
            return nil
        }

        let bodyEnd = bodyStart + max(0, contentLength)
        let body = Data(buffer[bodyStart..<bodyEnd])
        return ParsedHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func routeRequest(_ request: ParsedHTTPRequest, connection: NWConnection) {
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            sendResponse(
                connection: connection,
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: Data(Self.remoteSearchHTML.utf8)
            )
        case ("GET", "/api/ping"):
            sendResponse(
                connection: connection,
                status: "200 OK",
                contentType: "application/json; charset=utf-8",
                body: Data(#"{"ok":true,"app":"JPlayer"}"#.utf8)
            )
        case ("OPTIONS", "/api/search"):
            sendResponse(
                connection: connection,
                status: "204 No Content",
                contentType: "text/plain; charset=utf-8",
                body: Data()
            )
        case ("POST", "/api/search"):
            let (rawQuery, mode) = Self.extractSearchPayload(from: request.body)
            let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                sendResponse(
                    connection: connection,
                    status: "400 Bad Request",
                    contentType: "application/json; charset=utf-8",
                    body: Data(#"{"ok":false,"error":"请输入片名或关键词"}"#.utf8)
                )
                return
            }

            let normalizedMode = (mode == "ai") ? "ai" : "search"
            onQuery(trimmed, normalizedMode == "ai")

            let payload: [String: Any] = [
                "ok": true,
                "query": trimmed,
                "mode": normalizedMode
            ]
            let responseData = (try? JSONSerialization.data(withJSONObject: payload))
                ?? Data(#"{"ok":true}"#.utf8)
            sendResponse(
                connection: connection,
                status: "200 OK",
                contentType: "application/json; charset=utf-8",
                body: responseData
            )
        default:
            sendResponse(
                connection: connection,
                status: "404 Not Found",
                contentType: "application/json; charset=utf-8",
                body: Data(#"{"ok":false,"error":"Not Found"}"#.utf8)
            )
        }
    }

    private static func extractSearchPayload(from body: Data) -> (query: String, mode: String) {
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            let query = (json["query"] as? String) ?? ""
            let mode = ((json["mode"] as? String) ?? "search").lowercased()
            return (query, mode)
        }

        if let text = String(data: body, encoding: .utf8),
           var components = URLComponents(string: "http://localhost/?\(text)") {
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
            let items = components.queryItems ?? []
            let query = items.first(where: { $0.name == "query" })?.value ?? ""
            let mode = (items.first(where: { $0.name == "mode" })?.value ?? "search").lowercased()
            return (query, mode)
        }

        return ("", "search")
    }

    private func sendResponse(
        connection: NWConnection,
        status: String,
        contentType: String,
        body: Data
    ) {
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var packet = Data(header.utf8)
        packet.append(body)

        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static let remoteSearchHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover" />
      <meta name="theme-color" content="#0f1117" />
      <title>JPlayer 电视搜片助手</title>
      <style>
        :root {
          color-scheme: dark;
          --bg: #0d0f14;
          --card: #171a23;
          --border: rgba(255, 255, 255, 0.12);
          --text: #f5f7fa;
          --muted: #98a2b3;
          --accent: #3b82f6;
          --accent-ai: #f59e0b;
          --ok: #22c55e;
          --err: #ef4444;
        }
        * { box-sizing: border-box; }
        body {
          margin: 0;
          min-height: 100svh;
          padding: 20px 16px 36px;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif;
          background: radial-gradient(circle at top, #1b2234 0%, var(--bg) 55%);
          color: var(--text);
          display: flex;
          justify-content: center;
        }
        .wrap {
          width: 100%;
          max-width: 480px;
          display: flex;
          flex-direction: column;
          gap: 16px;
        }
        .card {
          background: var(--card);
          border: 1px solid var(--border);
          border-radius: 18px;
          padding: 18px;
        }
        .brand {
          display: flex;
          align-items: center;
          gap: 10px;
          margin-bottom: 6px;
        }
        .dot {
          width: 10px;
          height: 10px;
          border-radius: 999px;
          background: var(--ok);
          box-shadow: 0 0 10px rgba(34, 197, 94, 0.7);
        }
        h1 {
          margin: 0;
          font-size: 20px;
          font-weight: 700;
        }
        .sub {
          margin: 4px 0 0;
          font-size: 13px;
          color: var(--muted);
          line-height: 1.5;
        }
        .input-box {
          position: relative;
          margin-top: 14px;
        }
        input[type="text"] {
          width: 100%;
          padding: 14px 44px 14px 14px;
          border-radius: 12px;
          border: 1px solid var(--border);
          background: #0f1218;
          color: var(--text);
          font-size: 16px;
          outline: none;
        }
        input[type="text"]:focus {
          border-color: var(--accent);
        }
        .clear-btn {
          position: absolute;
          right: 8px;
          top: 50%;
          transform: translateY(-50%);
          width: 28px;
          height: 28px;
          border: 0;
          border-radius: 999px;
          background: rgba(255, 255, 255, 0.14);
          color: var(--text);
          font-size: 15px;
          line-height: 1;
          display: none;
          cursor: pointer;
        }
        .actions {
          display: grid;
          grid-template-columns: 1fr 1fr;
          gap: 10px;
          margin-top: 12px;
        }
        button.action {
          border: 0;
          border-radius: 12px;
          padding: 13px 12px;
          font-size: 15px;
          font-weight: 600;
          color: #fff;
          cursor: pointer;
        }
        button.action:disabled { opacity: 0.55; }
        .btn-search { background: var(--accent); }
        .btn-ai { background: var(--accent-ai); color: #111827; }
        .toast {
          display: none;
          margin-top: 12px;
          padding: 10px 12px;
          border-radius: 10px;
          font-size: 13px;
          line-height: 1.4;
        }
        .toast.ok {
          display: block;
          background: rgba(34, 197, 94, 0.16);
          border: 1px solid rgba(34, 197, 94, 0.45);
          color: #86efac;
        }
        .toast.err {
          display: block;
          background: rgba(239, 68, 68, 0.16);
          border: 1px solid rgba(239, 68, 68, 0.45);
          color: #fca5a5;
        }
        .hist-head {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-bottom: 10px;
        }
        .hist-head span {
          font-size: 14px;
          font-weight: 600;
        }
        .hist-clear {
          border: 0;
          background: transparent;
          color: var(--muted);
          font-size: 12px;
          cursor: pointer;
        }
        .chips {
          display: flex;
          flex-wrap: wrap;
          gap: 8px;
        }
        .chip {
          border: 1px solid var(--border);
          background: rgba(255, 255, 255, 0.06);
          color: var(--text);
          border-radius: 999px;
          padding: 7px 12px;
          font-size: 13px;
          cursor: pointer;
        }
        .tip {
          font-size: 12px;
          color: var(--muted);
          line-height: 1.6;
          text-align: center;
          padding: 0 6px;
        }
      </style>
    </head>
    <body>
      <main class="wrap">
        <section class="card">
          <div class="brand">
            <span class="dot"></span>
            <h1>JPlayer 电视搜片助手</h1>
          </div>
          <p class="sub">输入片名、演员或 AI 提问，直接发送到 Apple TV 触发全网聚合搜索（支持 Android / iPhone / 电脑浏览器）。</p>

          <form id="searchForm">
            <div class="input-box">
              <input id="q" type="text" placeholder="例如：庆余年、周星驰、高分悬疑美剧..." autocomplete="off" enterkeyhint="search" />
              <button id="clearBtn" type="button" class="clear-btn" aria-label="清空">×</button>
            </div>
            <div class="actions">
              <button id="sendSearch" type="submit" class="action btn-search">发送到电视搜索</button>
              <button id="sendAI" type="button" class="action btn-ai">AI 荐片</button>
            </div>
          </form>

          <div id="toast" class="toast"></div>
        </section>

        <section id="histCard" class="card" style="display:none;">
          <div class="hist-head">
            <span>最近推送（点击重发）</span>
            <button id="clearHist" type="button" class="hist-clear">清空</button>
          </div>
          <div id="chips" class="chips"></div>
        </section>

        <p class="tip">提示：可以将本页加入手机浏览器书签。下次打开 Apple TV 的 JPlayer 聚合搜索页面，即可直接点开书签推送片名。</p>
      </main>

      <script>
        (function () {
          var STORAGE_KEY = "jplayer_tv_push_history_v1";
          var input = document.getElementById("q");
          var clearBtn = document.getElementById("clearBtn");
          var sendSearch = document.getElementById("sendSearch");
          var sendAI = document.getElementById("sendAI");
          var toast = document.getElementById("toast");
          var histCard = document.getElementById("histCard");
          var chips = document.getElementById("chips");
          var clearHist = document.getElementById("clearHist");

          function loadHistory() {
            try {
              var arr = JSON.parse(localStorage.getItem(STORAGE_KEY) || "[]");
              return Array.isArray(arr) ? arr.slice(0, 12) : [];
            } catch (e) { return []; }
          }

          function saveHistory(term) {
            var next = [term].concat(loadHistory().filter(function (x) { return x !== term; })).slice(0, 12);
            try { localStorage.setItem(STORAGE_KEY, JSON.stringify(next)); } catch (e) {}
            renderHistory();
          }

          function renderHistory() {
            var list = loadHistory();
            if (!list.length) {
              histCard.style.display = "none";
              chips.innerHTML = "";
              return;
            }
            histCard.style.display = "block";
            chips.innerHTML = "";
            list.forEach(function (term) {
              var btn = document.createElement("button");
              btn.type = "button";
              btn.className = "chip";
              btn.textContent = term;
              btn.onclick = function () {
                input.value = term;
                syncClear();
                pushQuery(term, "search");
              };
              chips.appendChild(btn);
            });
          }

          function syncClear() {
            clearBtn.style.display = input.value ? "block" : "none";
          }

          function showToast(msg, ok) {
            toast.textContent = msg;
            toast.className = "toast " + (ok ? "ok" : "err");
          }

          async function pushQuery(raw, mode) {
            var q = (raw || "").trim();
            if (!q) {
              showToast("请输入要搜索的片名或关键词", false);
              input.focus();
              return;
            }
            sendSearch.disabled = true;
            sendAI.disabled = true;
            try {
              var res = await fetch("/api/search", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ query: q, mode: mode })
              });
              var data = await res.json().catch(function () { return {}; });
              if (!res.ok || !data.ok) {
                throw new Error(data.error || "发送失败，请确认电视停留在聚合搜索页面");
              }
              saveHistory(q);
              showToast(
                mode === "ai" ? ("已发送到电视进行 AI 荐片：「" + q + "」") : ("已发送到电视搜索：「" + q + "」"),
                true
              );
            } catch (err) {
              showToast(err && err.message ? err.message : "无法连接到 Apple TV，请检查是否在同一 Wi-Fi", false);
            } finally {
              sendSearch.disabled = false;
              sendAI.disabled = false;
            }
          }

          input.addEventListener("input", syncClear);
          clearBtn.addEventListener("click", function () {
            input.value = "";
            syncClear();
            input.focus();
          });
          document.getElementById("searchForm").addEventListener("submit", function (e) {
            e.preventDefault();
            pushQuery(input.value, "search");
          });
          sendAI.addEventListener("click", function () {
            pushQuery(input.value, "ai");
          });
          clearHist.addEventListener("click", function () {
            try { localStorage.removeItem(STORAGE_KEY); } catch (e) {}
            renderHistory();
          });

          renderHistory();
          syncClear();
        })();
      </script>
    </body>
    </html>
    """
}

#if canImport(UIKit)
enum QRCodeGenerator {
    private static let context = CIContext()

    static func generate(from string: String) -> UIImage? {
        guard !string.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
#endif
