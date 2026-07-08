import SwiftUI
import WebKit

/// WKWebView 内でのリンククリックを表すナビゲーションイベント（要件 4.2）。
///
/// `decidePolicyFor` で捕捉した URL を呼び出し側（ViewModel）へ通知する。
/// Wiki 内リンク/外部リンクの判定・遷移は呼び出し側の責務とする。
struct TextileLinkNavigation: Equatable {
    let url: URL
}

/// リンククリックを受け取るクロージャ型。
typealias TextileLinkHandler = (TextileLinkNavigation) -> Void

/// `TextileRenderer` が生成した HTML を WKWebView で表示する SwiftUI ラッパー。
///
/// HTML 生成ロジック（`TextileRenderer`）とは分離し、ここでは描画とリンク捕捉のみ担う。
/// 単体テストは `TextileRenderer` のピュアなロジック側で行い、本ビューは UI 層に閉じる。
struct TextileWebView: NSViewRepresentable {
    /// 表示する完全な HTML ドキュメント（`TextileRenderer.render` の `.html` ペイロード）。
    let html: String
    /// リンククリック通知ハンドラ。
    var onLinkActivated: TextileLinkHandler?

    func makeCoordinator() -> Coordinator {
        Coordinator(onLinkActivated: onLinkActivated)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // JavaScript を無効化し XSS をさらに緩和する（CSP と二重防御）。
        let preferences = WKWebpagePreferences()
        preferences.allowsContentJavaScript = false
        configuration.defaultWebpagePreferences = preferences

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onLinkActivated = onLinkActivated
        webView.loadHTMLString(html, baseURL: nil)
    }

    /// `decidePolicyFor` でリンククリックを捕捉し、ハンドラへ転送するデリゲート。
    final class Coordinator: NSObject, WKNavigationDelegate {
        var onLinkActivated: TextileLinkHandler?

        init(onLinkActivated: TextileLinkHandler?) {
            self.onLinkActivated = onLinkActivated
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            // ユーザーのリンククリックのみハンドラへ通知し、ページ遷移自体はキャンセルする。
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                onLinkActivated?(TextileLinkNavigation(url: url))
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
