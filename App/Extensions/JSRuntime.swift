import Foundation
import JavaScriptCore
import SwiftSoup

/// Транспорт для сетевых запросов расширений (в тестах подменяется фейком).
protocol HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    var session: URLSession = HTTPClient.shared.session

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

enum ScriptError: LocalizedError {
    case evaluation(String)
    case call(String)

    var errorDescription: String? {
        switch self {
        case .evaluation(let message): return "Ошибка загрузки расширения: \(message)"
        case .call(let message): return message
        }
    }
}

/// Изолированная JS-среда одного расширения.
/// Скрипт не имеет доступа к файлам и системе — только к `http`, `console`, `env` и хелперам из прелюдии.
/// JSContext не потокобезопасен, поэтому все обращения к нему идут через последовательную очередь.
final class JSRuntime {
    let name: String
    private let queue: DispatchQueue
    private let context: JSContext
    private let transport: HTTPTransport
    private var lastException: String?
    /// Последний разобранный HTML — чтобы не парсить одну страницу заново на каждый select.
    private var cachedHTMLSource: String?
    private var cachedHTMLDocument: SwiftSoup.Document?

    init(name: String, script: String, transport: HTTPTransport) throws {
        self.name = name
        self.transport = transport
        self.queue = DispatchQueue(label: "app.soulnaga.js.\(name)")
        self.context = JSContext(virtualMachine: JSVirtualMachine())
        context.name = name

        var setupError: Error?
        queue.sync {
            do { try self.setup(script: script) } catch { setupError = error }
        }
        if let setupError { throw setupError }
    }

    // MARK: - Setup

    private func setup(script: String) throws {
        context.exceptionHandler = { [weak self] _, exception in
            guard let exception else { return }
            var message = exception.toString() ?? "unknown error"
            if let line = exception.objectForKeyedSubscript("line"), line.isNumber {
                message += " (строка \(line.toInt32()))"
            }
            self?.lastException = message
        }

        let log: @convention(block) (String) -> Void = { [name] message in
            print("[ext:\(name)] \(message)")
        }
        let request: @convention(block) (String) -> JSValue? = { [weak self] optionsJSON in
            self?.nativeRequest(optionsJSON)
        }

        guard let native = JSValue(newObjectIn: context) else {
            throw ScriptError.evaluation("не удалось создать JS-окружение")
        }
        native.setObject(unsafeBitCast(log, to: AnyObject.self), forKeyedSubscript: "log" as NSString)
        native.setObject(unsafeBitCast(request, to: AnyObject.self), forKeyedSubscript: "request" as NSString)

        let sleep: @convention(block) (Double) -> JSValue? = { [weak self] milliseconds in
            self?.nativeSleep(milliseconds)
        }
        let htmlSelect: @convention(block) (String, String, Bool) -> String = { [weak self] source, selector, firstOnly in
            self?.htmlSelect(source: source, selector: selector, firstOnly: firstOnly) ?? "[]"
        }
        native.setObject(unsafeBitCast(sleep, to: AnyObject.self), forKeyedSubscript: "sleep" as NSString)
        native.setObject(unsafeBitCast(htmlSelect, to: AnyObject.self), forKeyedSubscript: "htmlSelect" as NSString)
        context.setObject(native, forKeyedSubscript: "__native" as NSString)

        try evaluate(Self.prelude, file: "prelude.js")
        try evaluate(script, file: "\(name).js")

        guard context.evaluateScript("typeof source")?.toString() == "object" else {
            throw ScriptError.evaluation("скрипт не объявил объект source")
        }
    }

    private func evaluate(_ script: String, file: String) throws {
        lastException = nil
        context.evaluateScript(script, withSourceURL: URL(string: "soulnaga://\(file)"))
        if let lastException { throw ScriptError.evaluation(lastException) }
    }

    // MARK: - Вызов методов source

    /// Вызывает `source[method](args)`; результат декодируется из JSON.
    func call<T: Decodable>(_ method: String, args: [String: Any], env: [String: Any]) async throws -> T {
        let argsJSON = try Self.jsonString(args)
        let envJSON = try Self.jsonString(env)

        let resultJSON: String = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var finished = false
                let finish: (Result<String, Error>) -> Void = { result in
                    guard !finished else { return }
                    finished = true
                    continuation.resume(with: result)
                }

                self.lastException = nil
                guard let entry = self.context.objectForKeyedSubscript("__call"),
                      let promise = entry.call(withArguments: [method, argsJSON, envJSON]),
                      self.lastException == nil
                else {
                    finish(.failure(ScriptError.call(self.lastException ?? "не удалось вызвать \(method)")))
                    return
                }

                let onSuccess: @convention(block) (JSValue) -> Void = { value in
                    finish(.success(value.toString() ?? "null"))
                }
                let onFailure: @convention(block) (JSValue) -> Void = { error in
                    finish(.failure(ScriptError.call(Self.describe(error))))
                }
                promise.invokeMethod("then", withArguments: [
                    unsafeBitCast(onSuccess, to: AnyObject.self),
                    unsafeBitCast(onFailure, to: AnyObject.self),
                ])
            }
        }

        do {
            return try JSONDecoder().decode(T.self, from: Data(resultJSON.utf8))
        } catch {
            throw ScriptError.call("Расширение \(name) вернуло данные в неверном формате (\(method)): \(error)")
        }
    }

    private static func describe(_ error: JSValue) -> String {
        if error.isObject, let message = error.objectForKeyedSubscript("message"), !message.isUndefined {
            return message.toString() ?? "unknown error"
        }
        return error.toString() ?? "unknown error"
    }

    // MARK: - Сеть

    private struct RequestOptions: Decodable {
        let url: String
        let method: String?
        let headers: [String: String]?
        let body: String?
    }

    static func makeRequest(_ optionsJSON: String) throws -> URLRequest {
        let options = try JSONDecoder().decode(RequestOptions.self, from: Data(optionsJSON.utf8))
        guard let url = URL(string: options.url), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else { throw HTTPError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = options.method?.uppercased() ?? "GET"
        for (key, value) in options.headers ?? [:] {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body = options.body {
            request.httpBody = Data(body.utf8)
        }
        return request
    }

    /// Вызывается из JS на очереди runtime. Возвращает Promise со строкой JSON-ответа.
    private func nativeRequest(_ optionsJSON: String) -> JSValue? {
        JSValue(newPromiseIn: context) { [weak self] resolve, reject in
            guard let self, let resolve, let reject else { return }
            let request: URLRequest
            do {
                request = try Self.makeRequest(optionsJSON)
            } catch {
                reject.call(withArguments: ["Некорректный запрос: \(error.localizedDescription)"])
                return
            }

            let transport = self.transport
            let queue = self.queue
            Task {
                do {
                    let (data, response) = try await transport.send(request)
                    var headers: [String: String] = [:]
                    for (key, value) in response.allHeaderFields {
                        headers[String(describing: key).lowercased()] = String(describing: value)
                    }
                    let payload: [String: Any] = [
                        "status": response.statusCode,
                        "url": response.url?.absoluteString ?? request.url?.absoluteString ?? "",
                        "headers": headers,
                        "body": String(decoding: data, as: UTF8.self),
                    ]
                    let json = try Self.jsonString(payload)
                    queue.async { resolve.call(withArguments: [json]) }
                } catch {
                    let message = error.localizedDescription
                    queue.async { reject.call(withArguments: [message]) }
                }
            }
        }
    }

    private func nativeSleep(_ milliseconds: Double) -> JSValue? {
        let queue = self.queue
        return JSValue(newPromiseIn: context) { resolve, _ in
            let delay = max(0, min(milliseconds, 60_000)) / 1000
            queue.asyncAfter(deadline: .now() + delay) { resolve?.call(withArguments: []) }
        }
    }

    // MARK: - HTML

    /// CSS-селектор по HTML. Возвращает JSON-массив элементов: text, ownText, html (outer), inner, attrs.
    private func htmlSelect(source: String, selector: String, firstOnly: Bool) -> String {
        do {
            let document: SwiftSoup.Document
            if let cached = cachedHTMLDocument, cachedHTMLSource == source {
                document = cached
            } else {
                document = try SwiftSoup.parse(source)
                cachedHTMLSource = source
                cachedHTMLDocument = document
            }

            var result: [[String: Any]] = []
            for element in try document.select(selector).array() {
                var attrs: [String: String] = [:]
                for attribute in element.getAttributes()?.asList() ?? [] {
                    attrs[attribute.getKey()] = attribute.getValue()
                }
                result.append([
                    "text": try element.text(),
                    "ownText": element.ownText(),
                    "html": try element.outerHtml(),
                    "inner": try element.html(),
                    "attrs": attrs,
                ])
                if firstOnly { break }
            }
            return try Self.jsonString(result)
        } catch {
            return (try? Self.jsonString(["error": "Ошибка разбора HTML (\(selector)): \(error)"])) ?? "[]"
        }
    }

    static func jsonString(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Прелюдия: API, доступный расширениям

    static let prelude = #"""
    globalThis.console = {
      log: function () {
        __native.log(Array.prototype.map.call(arguments, function (a) {
          return typeof a === 'string' ? a : JSON.stringify(a);
        }).join(' '));
      }
    };
    console.warn = console.log;
    console.error = console.log;

    class HttpError extends Error {
      constructor(status, url) {
        super('Ошибка сервера HTTP ' + status + ' (' + url + ')');
        this.status = status;
      }
    }

    const http = {
      async request(options) {
        let raw;
        try {
          raw = await __native.request(JSON.stringify(options));
        } catch (e) {
          throw new Error(String(e));
        }
        const res = JSON.parse(raw);
        res.ok = res.status >= 200 && res.status < 300;
        res.json = function () { return JSON.parse(this.body); };
        return res;
      },
      get(url, headers) {
        return http.request({ url: url, method: 'GET', headers: headers || {} });
      },
      async getJSON(url, headers) {
        const res = await http.get(url, headers);
        if (!res.ok) throw new HttpError(res.status, url);
        return res.json();
      },
      async postForm(url, fields, headers) {
        return http.request({
          url: url,
          method: 'POST',
          headers: Object.assign({ 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8' }, headers || {}),
          body: buildQuery(fields)
        });
      },
      async postJSON(url, body, headers) {
        const res = await http.request({
          url: url,
          method: 'POST',
          headers: Object.assign({ 'Content-Type': 'application/json' }, headers || {}),
          body: JSON.stringify(body)
        });
        if (!res.ok) throw new HttpError(res.status, url);
        return res.json();
      }
    };

    /// { a: 1, 'b[]': ['x', 'y'] } → "a=1&b%5B%5D=x&b%5B%5D=y"
    function buildQuery(params) {
      const parts = [];
      for (const key of Object.keys(params)) {
        const value = params[key];
        if (value === undefined || value === null) continue;
        const values = Array.isArray(value) ? value : [value];
        for (const v of values) {
          parts.push(encodeURIComponent(key) + '=' + encodeURIComponent(String(v)));
        }
      }
      return parts.join('&');
    }

    function sleep(ms) {
      return __native.sleep(ms);
    }

    function __wrapElement(raw) {
      if (!raw) return null;
      return {
        text: raw.text,
        ownText: raw.ownText,
        html: raw.html,
        innerHtml: raw.inner,
        attrs: raw.attrs,
        attr(name) {
          const v = raw.attrs[name];
          return v === undefined ? (raw.attrs[String(name).toLowerCase()] ?? null) : v;
        },
        select(selector) { return html.select(raw.html, selector); },
        selectFirst(selector) { return html.selectFirst(raw.html, selector); },
      };
    }

    function __htmlQuery(source, selector, firstOnly) {
      const parsed = JSON.parse(__native.htmlSelect(String(source || ''), selector, firstOnly));
      if (!Array.isArray(parsed)) throw new Error(parsed.error || 'Ошибка разбора HTML');
      return parsed.map(__wrapElement);
    }

    /// html.select(htmlString, 'css') → [element]; element: text, attr(name), html, select(), selectFirst()
    const html = {
      select(source, selector) { return __htmlQuery(source, selector, false); },
      selectFirst(source, selector) { return __htmlQuery(source, selector, true)[0] || null; },
      parse(source) {
        return {
          select(selector) { return html.select(source, selector); },
          selectFirst(selector) { return html.selectFirst(source, selector); },
        };
      },
    };

    var env = {};

    async function __call(method, argsJSON, envJSON) {
      env = JSON.parse(envJSON);
      const fn = source[method];
      if (typeof fn !== 'function') throw new Error('Расширение не поддерживает метод ' + method);
      const result = await fn.call(source, JSON.parse(argsJSON));
      return JSON.stringify(result === undefined ? null : result);
    }
    """#
}
