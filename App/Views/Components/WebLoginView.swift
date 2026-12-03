import SwiftUI
import WebKit

/// Встроенный браузер для входа на сайт источника. Cookie сохраняются и дальше
/// подставляются в запросы расширения (общий HTTPCookieStorage).
struct WebLoginView: View {
    let title: String
    let url: URL

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            WebView(url: url, isLoading: $isLoading)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            Task {
                                await CookieSync.copyFromWebView()
                                dismiss()
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        if isLoading { ProgressView() }
                    }
                }
        }
    }
}

enum CookieSync {
    /// Переносит cookie из WKWebView в хранилище, которым пользуется URLSession.
    @MainActor
    static func copyFromWebView() async {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
    }

    /// Выход: удаляет cookie сайта отовсюду.
    @MainActor
    static func clear(for url: URL) async {
        guard let host = url.host else { return }
        let base = host.split(separator: ".").suffix(2).joined(separator: ".")
        func matches(_ cookie: HTTPCookie) -> Bool {
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return domain == base || domain.hasSuffix("." + base)
        }
        for cookie in HTTPCookieStorage.shared.cookies ?? [] where matches(cookie) {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() where matches(cookie) {
            await store.deleteCookie(cookie)
        }
    }

    static func hasCookies(for url: URL) -> Bool {
        !(HTTPCookieStorage.shared.cookies(for: url) ?? []).isEmpty
    }
}

private struct WebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator { Coordinator(isLoading: $isLoading) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        var isLoading: Binding<Bool>

        init(isLoading: Binding<Bool>) { self.isLoading = isLoading }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading.wrappedValue = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading.wrappedValue = false
            // сохраняем cookie по ходу, а не только по «Готово»
            Task { await CookieSync.copyFromWebView() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading.wrappedValue = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading.wrappedValue = false
        }
    }
}
