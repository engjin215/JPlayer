import Foundation
@preconcurrency import JavaScriptCore

enum XPTVRuntimeError: LocalizedError {
    case vendorScriptNotFound
    case scriptLoadFailed(String)
    case jsException(String)
    case invalidResponse(String)
    case functionNotFound(String)

    var errorDescription: String? {
        switch self {
        case .vendorScriptNotFound:
            return "未找到内置 JS 依赖库 (xptv_vendor.js)"
        case .scriptLoadFailed(let msg):
            return "站点脚本加载失败: \(msg)"
        case .jsException(let msg):
            return "JS 执行错误: \(msg)"
        case .invalidResponse(let msg):
            return "数据解析失败: \(msg)"
        case .functionNotFound(let name):
            return "站点脚本缺少必要方法: \(name)"
        }
    }
}

/// Executes an XPTV JavaScript extension inside an isolated `JavaScriptCore` context.
final class XPTVJSRuntime: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.xptvplayer.jsruntime", qos: .userInitiated)
    private let context: JSContext
    private let urlSession: URLSession
    private var cacheStorage: [String: String] = [:]
    private var timers: [Int: DispatchWorkItem] = [:]
    private var nextTimerId = 1

    /// Creates a runtime and evaluates the given site JS source code.
    init(scriptSource: String, bundle: Bundle = .main) throws {
        guard let ctx = JSContext() else {
            throw XPTVRuntimeError.scriptLoadFailed("无法创建 JSContext")
        }
        self.context = ctx

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpCookieAcceptPolicy = .always
        self.urlSession = URLSession(configuration: config)

        try queue.sync {
            try setupEnvironment(bundle: bundle)
            ctx.evaluateScript(scriptSource)
            if let exc = ctx.exception {
                let message = exc.toString() ?? "Unknown JS error"
                ctx.exception = nil
                throw XPTVRuntimeError.scriptLoadFailed(message)
            }
        }
    }

    // MARK: - Public XPTV API

    func getConfig() async throws -> AppConfig {
        let jsonString = try await callAsyncFunction("getConfig", argument: nil)
        return try decode(AppConfig.self, from: jsonString)
    }

    func getCards(ext: [String: JSONValue]) async throws -> CardsResponse {
        let argString = try encodeJSON(ext)
        let jsonString = try await callAsyncFunction("getCards", argument: argString)
        return try decode(CardsResponse.self, from: jsonString)
    }

    func getTracks(ext: JSONValue?) async throws -> TracksResponse {
        let argString = try encodeJSON(ext ?? .object([:]))
        let jsonString = try await callAsyncFunction("getTracks", argument: argString)
        return try decode(TracksResponse.self, from: jsonString)
    }

    func getPlayinfo(ext: JSONValue?) async throws -> PlayInfo {
        let argString = try encodeJSON(ext ?? .object([:]))
        let jsonString = try await callAsyncFunction("getPlayinfo", argument: argString)
        return try decode(PlayInfo.self, from: jsonString)
    }

    func search(text: String, page: Int = 1) async throws -> CardsResponse {
        let payload: [String: JSONValue] = [
            "text": .string(text),
            "page": .int(page)
        ]
        let argString = try encodeJSON(payload)
        let jsonString = try await callAsyncFunction("search", argument: argString)
        return try decode(CardsResponse.self, from: jsonString)
    }

    // MARK: - Environment Setup

    private func setupEnvironment(bundle: Bundle) throws {
        context.exceptionHandler = { _, exception in
            if let msg = exception?.toString() {
                print("[XPTV JS Exception] \(msg)")
            }
        }

        // 1. Load vendor bundle (cheerio + CryptoJS)
        guard let vendorURL = Self.locateVendorURL(preferredBundle: bundle),
              let vendorSource = try? String(contentsOf: vendorURL, encoding: .utf8) else {
            throw XPTVRuntimeError.vendorScriptNotFound
        }
        context.evaluateScript(vendorSource)
        if let exc = context.exception {
            let msg = exc.toString() ?? "Vendor script error"
            context.exception = nil
            throw XPTVRuntimeError.scriptLoadFailed(msg)
        }

        // 2. Native $print / console
        let printBlock: @convention(block) (JSValue) -> Void = { val in
            print("[XPTV JS]", val.toString() ?? "")
        }
        context.setObject(printBlock, forKeyedSubscript: "__nativePrint" as NSString)

        // 3. Native atob / btoa
        let atobBlock: @convention(block) (String) -> String = { input in
            let padded = input.padding(
                toLength: ((input.count + 3) / 4) * 4,
                withPad: "=",
                startingAt: 0
            )
            guard let data = Data(base64Encoded: padded, options: .ignoreUnknownCharacters) else {
                return ""
            }
            return String(decoding: data, as: UTF8.self)
        }
        let btoaBlock: @convention(block) (String) -> String = { input in
            Data(input.utf8).base64EncodedString()
        }
        context.setObject(atobBlock, forKeyedSubscript: "atob" as NSString)
        context.setObject(btoaBlock, forKeyedSubscript: "btoa" as NSString)

        // 4. Native $cache
        let cacheGet: @convention(block) (String) -> String? = { [weak self] key in
            self?.cacheStorage[key]
        }
        let cacheSet: @convention(block) (String, String) -> Void = { [weak self] key, value in
            self?.cacheStorage[key] = value
        }
        context.setObject(cacheGet, forKeyedSubscript: "__nativeCacheGet" as NSString)
        context.setObject(cacheSet, forKeyedSubscript: "__nativeCacheSet" as NSString)

        // 5. Native setTimeout / clearTimeout
        let setTimeoutBlock: @convention(block) (JSValue, Double) -> Int = { [weak self] callback, delayMs in
            guard let self else { return 0 }
            let id = self.nextTimerId
            self.nextTimerId += 1
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.timers.removeValue(forKey: id)
                _ = callback.call(withArguments: [])
            }
            self.timers[id] = item
            let delay = max(0, delayMs) / 1000.0
            self.queue.asyncAfter(deadline: .now() + delay, execute: item)
            return id
        }
        let clearTimeoutBlock: @convention(block) (Int) -> Void = { [weak self] id in
            self?.timers.removeValue(forKey: id)?.cancel()
        }
        context.setObject(setTimeoutBlock, forKeyedSubscript: "setTimeout" as NSString)
        context.setObject(clearTimeoutBlock, forKeyedSubscript: "clearTimeout" as NSString)

        // 6. Native $fetch bridge
        let fetchBlock: @convention(block) (String, String, JSValue, JSValue, JSValue, JSValue) -> Void = {
            [weak self] method, urlString, bodyVal, optionsVal, resolve, reject in
            guard let self else { return }
            self.performFetch(
                method: method,
                urlString: urlString,
                bodyVal: bodyVal,
                optionsVal: optionsVal,
                resolve: resolve,
                reject: reject
            )
        }
        context.setObject(fetchBlock, forKeyedSubscript: "__nativeFetch" as NSString)

        // 7. JS Bootstrap Helpers
        let bootstrap = """
        if (typeof window === 'undefined') { var window = globalThis; }
        var $config_str = '{}';
        var console = {
          log: function() { __nativePrint(Array.prototype.slice.call(arguments).map(String).join(' ')); },
          warn: function() { __nativePrint('[WARN] ' + Array.prototype.slice.call(arguments).map(String).join(' ')); },
          error: function() { __nativePrint('[ERROR] ' + Array.prototype.slice.call(arguments).map(String).join(' ')); }
        };
        function $print() {
          __nativePrint(Array.prototype.slice.call(arguments).map(function(x) {
            return typeof x === 'object' ? JSON.stringify(x) : String(x);
          }).join(' '));
        }
        function argsify(val) {
          if (typeof val === 'string') {
            try { return JSON.parse(val); } catch (e) { return {}; }
          }
          return val || {};
        }
        function jsonify(val) {
          return typeof val === 'string' ? val : JSON.stringify(val);
        }
        var $cache = {
          get: function(k) { return __nativeCacheGet(String(k)); },
          set: function(k, v) { __nativeCacheSet(String(k), typeof v === 'string' ? v : JSON.stringify(v)); }
        };
        var $html = {
          elements: function(html, selector) {
            try {
              var $ = globalThis.__XPTV_CHEERIO__.load(String(html || ''));
              var out = [];
              $(selector).each(function(_, el) {
                out.push($.html(el));
              });
              return out;
            } catch (e) {
              return [];
            }
          },
          text: function(html, selector) {
            try {
              var $ = globalThis.__XPTV_CHEERIO__.load(String(html || ''));
              if (!selector) return $.root().text() || '';
              return $(selector).first().text() || '';
            } catch (e) {
              return '';
            }
          },
          attr: function(html, selector, attrName) {
            try {
              var $ = globalThis.__XPTV_CHEERIO__.load(String(html || ''));
              if (!selector) return $.root().children().first().attr(attrName) || '';
              return $(selector).first().attr(attrName) || '';
            } catch (e) {
              return '';
            }
          }
        };
        var $utils = {
          openSafari: function(url, ua) {
            __nativePrint('[XPTV openSafari] ' + String(url || ''));
          },
          toastError: function(msg) {
            __nativePrint('[XPTV toastError] ' + String(msg || ''));
          },
          toastInfo: function(msg) {
            __nativePrint('[XPTV toastInfo] ' + String(msg || ''));
          }
        };
        var $fetch = {
          get: function(url, options) {
            return new Promise(function(resolve, reject) {
              __nativeFetch('GET', String(url), null, options || {}, resolve, reject);
            });
          },
          post: function(url, data, options) {
            return new Promise(function(resolve, reject) {
              __nativeFetch('POST', String(url), data === undefined ? null : data, options || {}, resolve, reject);
            });
          }
        };
        function __xptvFormatError(err) {
          if (!err) return 'Unknown error';
          if (typeof err === 'string') return err;
          var msg = err.message ? String(err.message) : String(err);
          var stk = err.stack ? String(err.stack) : '';
          return stk ? (msg + '\\n' + stk) : msg;
        }
        function __xptvInvoke(fnName, argStr, resolveCb, rejectCb) {
          try {
            var fn = globalThis[fnName];
            if (typeof fn !== 'function') {
              rejectCb('Function not found: ' + fnName);
              return;
            }
            var result = argStr !== null && argStr !== undefined ? fn(argStr) : fn();
            Promise.resolve(result).then(function(res) {
              if (res === undefined || res === null) {
                resolveCb('{}');
              } else {
                resolveCb(typeof res === 'string' ? res : JSON.stringify(res));
              }
            }).catch(function(err) {
              rejectCb(__xptvFormatError(err));
            });
          } catch (err) {
            rejectCb(__xptvFormatError(err));
          }
        }
        """
        context.evaluateScript(bootstrap)
    }

    private static func locateVendorURL(preferredBundle: Bundle) -> URL? {
        if let url = preferredBundle.url(forResource: "xptv_vendor", withExtension: "js") {
            return url
        }
        if let url = Bundle.main.url(forResource: "xptv_vendor", withExtension: "js") {
            return url
        }
        for bundle in Bundle.allBundles {
            if let url = bundle.url(forResource: "xptv_vendor", withExtension: "js") {
                return url
            }
        }
        return nil
    }

    // MARK: - Network Bridge

    private func performFetch(
        method: String,
        urlString: String,
        bodyVal: JSValue,
        optionsVal: JSValue,
        resolve: JSValue,
        reject: JSValue
    ) {
        guard let url = URL(string: urlString) else {
            queue.async {
                _ = reject.call(withArguments: ["Invalid URL: \(urlString)"])
            }
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = method

        let options = optionsVal.toDictionary() as? [String: Any] ?? [:]
        if let headers = options["headers"] as? [String: Any] {
            for (k, v) in headers {
                request.setValue(String(describing: v), forHTTPHeaderField: k)
            }
        }

        if method == "POST", !bodyVal.isNull, !bodyVal.isUndefined {
            if bodyVal.isString, let str = bodyVal.toString() {
                request.httpBody = str.data(using: .utf8)
            } else if let dict = bodyVal.toDictionary() as? [String: Any] {
                let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
                if contentType.lowercased().contains("application/json") {
                    request.httpBody = try? JSONSerialization.data(withJSONObject: dict)
                } else {
                    let encoded = dict.map { key, value in
                        let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
                        let v = String(describing: value).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                        return "\(k)=\(v)"
                    }.joined(separator: "&")
                    request.httpBody = encoded.data(using: .utf8)
                    if contentType.isEmpty {
                        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
                    }
                }
            }
        }

        let task = urlSession.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                if let error {
                    _ = reject.call(withArguments: [error.localizedDescription])
                    return
                }
                let httpResp = response as? HTTPURLResponse
                let statusCode = httpResp?.statusCode ?? 0
                let bodyString = data.flatMap { String(data: $0, encoding: .utf8) }
                    ?? data.map { String(decoding: $0, as: UTF8.self) }
                    ?? ""

                var respHeaders: [String: Any] = [:]
                if let allHeaders = httpResp?.allHeaderFields {
                    for (k, v) in allHeaders {
                        let key = String(describing: k)
                        let val = String(describing: v)
                        respHeaders[key] = val
                        respHeaders[key.lowercased()] = val
                        if key.lowercased() == "set-cookie" {
                            respHeaders["Set-Cookie"] = val
                            respHeaders["set-cookie"] = [val]
                        }
                    }
                }

                let payload: [String: Any] = [
                    "data": bodyString,
                    "statusCode": statusCode,
                    "headers": respHeaders,
                    "respHeaders": respHeaders
                ]
                _ = resolve.call(withArguments: [payload])
            }
        }
        task.resume()
    }

    // MARK: - Async Invocation

    private func callAsyncFunction(_ name: String, argument: String?) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let invoker = self.context.objectForKeyedSubscript("__xptvInvoke"),
                      !invoker.isUndefined else {
                    continuation.resume(throwing: XPTVRuntimeError.functionNotFound(name))
                    return
                }

                var resumed = false
                let lock = NSLock()
                let finish: (Result<String, Error>) -> Void = { result in
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(with: result)
                }

                let resolveBlock: @convention(block) (String) -> Void = { output in
                    finish(.success(output))
                }
                let rejectBlock: @convention(block) (String) -> Void = { errorMsg in
                    finish(.failure(XPTVRuntimeError.jsException(errorMsg)))
                }

                let resolveVal = JSValue(object: resolveBlock, in: self.context) as Any
                let rejectVal = JSValue(object: rejectBlock, in: self.context) as Any
                let argVal: Any = argument ?? NSNull()

                _ = invoker.call(withArguments: [name, argVal, resolveVal, rejectVal])
            }
        }
    }

    // MARK: - JSON Helpers

    private func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        guard let str = String(data: data, encoding: .utf8) else {
            throw XPTVRuntimeError.invalidResponse("UTF-8 编码失败")
        }
        return str
    }

    private func decode<T: Decodable>(_ type: T.Type, from jsonString: String) throws -> T {
        guard let data = jsonString.data(using: .utf8) else {
            throw XPTVRuntimeError.invalidResponse("空响应")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw XPTVRuntimeError.invalidResponse("\(error.localizedDescription)\nRaw: \(jsonString.prefix(300))")
        }
    }
}
