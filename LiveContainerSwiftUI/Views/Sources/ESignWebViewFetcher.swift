//
//  ESignWebViewFetcher.swift
//  LiveContainerSwiftUI
//
//  Fallback fetch through a real WKWebView for sources that only render their
//  catalog with JavaScript. Reference: `SourceWebViewRetryFetcher` and its
//  `loadBootstrapPage(for:timeout:)` bootstrap step.
//

import Foundation
import WebKit

final class ESignWebViewFetcher: NSObject, WKNavigationDelegate {

    static let shared = ESignWebViewFetcher()

    private var webView: WKWebView?
    private var targetURL: URL?
    private var loadedBootstrap = false
    private var completion: ((Result<String, Error>) -> Void)?

    /// Loads `url` in a web view and returns `document.documentElement.outerHTML`.
    /// A blank bootstrap document is loaded first (same trick as the reference): some
    /// catalogs only answer a request that carries a real navigation context.
    @MainActor
    func fetchHTML(from url: URL, timeout: TimeInterval = 20) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let webView = WKWebView(frame: .zero, configuration: configuration)
            webView.navigationDelegate = self
            self.webView = webView
            self.targetURL = url
            self.loadedBootstrap = false
            self.completion = { result in
                continuation.resume(with: result)
            }
            webView.loadHTMLString("<!doctype html><meta charset=\"utf-8\">", baseURL: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finish(.failure(URLError(.timedOut)))
            }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let completion else { return }
        self.completion = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        targetURL = nil
        completion(result)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard loadedBootstrap else {
            // The bootstrap document finished loading: now ask for the real page.
            loadedBootstrap = true
            guard let targetURL else {
                finish(.failure(URLError(.badURL)))
                return
            }
            webView.load(URLRequest(url: targetURL, timeoutInterval: 20))
            return
        }
        webView.evaluateJavaScript("document.documentElement.outerHTML") { [weak self] value, error in
            if let html = value as? String, !html.isEmpty {
                self?.finish(.success(html))
            } else {
                self?.finish(.failure(error ?? URLError(.cannotParseResponse)))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        finish(.failure(error))
    }
}
