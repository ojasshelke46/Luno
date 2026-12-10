//
//  SourceDirectory.swift
//  Luno
//
//  Config, not logic (Prompt 12J rule "fix classes, not examples"): the
//  regional stores the compare skill adds when a web search finds too few,
//  and the site names the router counts as "the web". Agent code never names
//  a site or product; it reads these lists. scripts/check-hardcoded-names.sh
//  allows names only here and in tests.
//

import Foundation

nonisolated enum SourceDirectory {
    nonisolated struct Source: Equatable, Sendable {
        let name: String
        let host: String
        /// "{q}" is replaced by the URL-encoded query.
        let searchTemplate: String

        func searchURL(for query: String) -> String {
            let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?"))) ?? query
            return searchTemplate.replacingOccurrences(of: "{q}", with: encoded)
        }
    }

    /// General retailers that sell and deliver in each region (ISO region code).
    static let retail: [String: [Source]] = [
        "IN": [
            Source(name: "Amazon India", host: "amazon.in", searchTemplate: "https://www.amazon.in/s?k={q}"),
            Source(name: "Flipkart", host: "flipkart.com", searchTemplate: "https://www.flipkart.com/search?q={q}"),
            Source(name: "Croma", host: "croma.com", searchTemplate: "https://www.croma.com/searchB?q={q}%3Arelevance&text={q}"),
            Source(name: "Reliance Digital", host: "reliancedigital.in", searchTemplate: "https://www.reliancedigital.in/products?q={q}"),
            Source(name: "Vijay Sales", host: "vijaysales.com", searchTemplate: "https://www.vijaysales.com/search-listing?q={q}"),
            Source(name: "Tata CLiQ", host: "tatacliq.com", searchTemplate: "https://www.tatacliq.com/search/?searchCategory=all&text={q}"),
            Source(name: "JioMart", host: "jiomart.com", searchTemplate: "https://www.jiomart.com/search/{q}"),
            Source(name: "Poorvika", host: "poorvika.com", searchTemplate: "https://www.poorvika.com/search?q={q}"),
            Source(name: "Snapdeal", host: "snapdeal.com", searchTemplate: "https://www.snapdeal.com/search?keyword={q}"),
        ],
        "US": [
            Source(name: "Amazon", host: "amazon.com", searchTemplate: "https://www.amazon.com/s?k={q}"),
            Source(name: "Best Buy", host: "bestbuy.com", searchTemplate: "https://www.bestbuy.com/site/searchpage.jsp?st={q}"),
            Source(name: "Walmart", host: "walmart.com", searchTemplate: "https://www.walmart.com/search?q={q}"),
            Source(name: "Target", host: "target.com", searchTemplate: "https://www.target.com/s?searchTerm={q}"),
            Source(name: "eBay", host: "ebay.com", searchTemplate: "https://www.ebay.com/sch/i.html?_nkw={q}"),
        ],
    ]

    /// Tests point the skill at local mock stores instead.
    nonisolated(unsafe) static var override: [Source]?

    static func sources(for region: RegionDefaults) -> [Source] {
        override ?? retail[region.regionCode] ?? retail["IN"] ?? []
    }

    /// A friendly name for a host the directory doesn't list ("shop.example.in" → "Shop Example").
    static func name(forHost host: String) -> String {
        let all = (override ?? []) + retail.values.flatMap { $0 }
        if let known = all.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) { return known.name }
        let bare = host.replacingOccurrences(of: "www.", with: "")
        // An address ("10.0.0.5:8080") has no name to borrow; show it whole.
        let hostOnly = bare.split(separator: ":").first.map(String.init) ?? bare
        if hostOnly.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) || hostOnly.contains(":") || hostOnly == "localhost" { return bare }
        let parts = hostOnly.split(separator: ".")
        let main = parts.count >= 2 ? parts[parts.count - 2] : parts.first ?? Substring(host)
        return main.prefix(1).uppercased() + main.dropFirst()
    }

    /// Search engines whose own pages aren't sources.
    static let searchEngines: Set<String> = ["google.com", "google.co.in", "bing.com", "duckduckgo.com", "html.duckduckgo.com", "search.yahoo.com", "yandex.com"]
    /// Pages that talk about products without selling them: skipped as sources.
    static let notStores: Set<String> = ["youtube.com", "wikipedia.org", "reddit.com", "quora.com", "facebook.com", "instagram.com", "x.com", "twitter.com", "linkedin.com", "pinterest.com"]
}

/// Sites the router treats as "the web" when named ("open … on Wikipedia").
nonisolated enum KnownSites {
    static let browserWords: Set<String> = ["amazon", "flipkart", "wikipedia"]
    /// Payment and banking apps Luno never operates (ComputerSafety reads this).
    static let paymentAppPhrases = ["google pay", "angel one", "amazon pay", "cred app", "wise money"]
}
