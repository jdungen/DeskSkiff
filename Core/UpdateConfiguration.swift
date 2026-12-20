import Foundation

enum UpdateConfiguration {
    /// Only launch Sparkle when both native Info.plist entries are populated.
    static func isConfigured(_ info: [String: Any]?) -> Bool {
        guard let feed = info?["SUFeedURL"] as? String,
              let parts = URLComponents(string: feed, encodingInvalidCharacters: false),
              parts.scheme?.lowercased() == "https", parts.url != nil,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 443),
              let host = parts.host?.lowercased(), isFeedHost(host),
              let decoded = feed.removingPercentEncoding?.lowercased(),
              !["$(", "${", "placeholder", "replace_me", "replace-me", "changeme", "your-domain"]
                .contains(where: decoded.contains),
              let encoded = info?["SUPublicEDKey"] as? String,
              let bytes = Data(base64Encoded: encoded), bytes.count == 32,
              bytes.base64EncodedString() == encoded,
              Set(bytes).count > 1 else { return false }
        return true
    }

    private static func isFeedHost(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, host.count <= 253,
              labels.allSatisfy({ label in
                  (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                  label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return false }
        let reserved = ["localhost", "invalid", "test", "example", "example.com", "example.org", "example.net"]
        return !reserved.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
