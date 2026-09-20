import Foundation
import WebKit

struct LocalImageAsset: Equatable {
    let data: Data
    let mimeType: String
}

struct LocalImagePreparation: Equatable {
    let markdown: String
    let assets: [String: LocalImageAsset]
}

/// Serves only the image bytes explicitly registered for the current document.
/// Tokens keep source file paths out of the WebView and avoid a broad file read grant.
final class LocalImageSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "mdreader-image"

    private let lock = NSLock()
    private var assets: [String: LocalImageAsset] = [:]

    var assetCount: Int {
        lock.withLock { assets.count }
    }

    func replaceAssets(_ assets: [String: LocalImageAsset]) {
        lock.withLock { self.assets = assets }
    }

    func asset(for url: URL) -> LocalImageAsset? {
        guard url.scheme == Self.scheme,
              url.host == "asset",
              let token = url.pathComponents.last,
              token != "/" else { return nil }
        return lock.withLock { assets[token] }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let asset = asset(for: url) else {
            urlSchemeTask.didFailWithError(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)
            )
            return
        }
        let response = URLResponse(
            url: url,
            mimeType: asset.mimeType,
            expectedContentLength: asset.data.count,
            textEncodingName: nil
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(asset.data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
