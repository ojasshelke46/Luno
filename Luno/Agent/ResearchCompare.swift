//
//  ResearchCompare.swift
//  Luno
//
//  Prompt 12J phase 2, the pure half of one general research-and-compare
//  skill: any "cheapest / compare / best … under ₹… / where can I buy / which
//  is better" request, for any product or topic. It parses the request,
//  reads offers from a page (schema.org JSON-LD first, then meta tags, page
//  text, and the cards on a results page), normalises them into records,
//  compares like with like (variants flagged), and writes the ranked table
//  and the one line Luno says. No product, site or app name appears here.
//

import Foundation

// MARK: - The request

nonisolated struct ResearchRequest: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable { case lookup, compare, research }

    var kind: Kind
    /// What to look for: a product, a route ("flights to <city>"), a category.
    var subject: String
    var region: RegionDefaults
    /// "in Bengaluru".
    var city: String?
    var maxPrice: Decimal?
    /// Sources to check: 5 by default, more for "everywhere".
    var minimumSources: Int
    /// Used, renewed or refurbished only when the user says so.
    var allowsUsed: Bool
    /// The words ask to compare or find the cheapest, even when it's research (bookings, features side by side).
    var asksToCompare = false

    static let compareCues: [String] = ["cheapest", "cheaper", "lowest price", "lowest", "compare", "comparison", "best price", "best deal", "best deals",
                                        "where can i buy", "where to buy", "where can i get", "price of", "prices of", "prices for", "price for", "how much is",
                                        "how much does", "kitne ka", "kitne ki", "kitna hai", "sabse sasta", "sabse sasti", "sasta", "sasti", "kahan milega",
                                        "kahan milegi", "kahan se lu", "deal on", "deals on", "which is better", "better deal", "सबसे सस्ता", "सस्ता", "कहाँ मिलेगा", "कीमत"]
    /// "best laptop under ₹60,000": "best" with a budget is a comparison too.
    static let everywhereCues: [String] = ["everywhere", "every site", "all sites", "all the sites", "all websites", "all stores", "every store", "as many", "har jagah",
                                           "sab jagah", "sabhi", "across all", "across every", "all over", "हर जगह"]
    static let subjectStopWords: Set<String> = [
        "show", "me", "the", "a", "an", "cheapest", "cheaper", "lowest", "price", "prices", "of", "for", "i", "can", "buy", "online", "compare", "comparison",
        "everywhere", "across", "all", "sites", "site", "websites", "website", "stores", "store", "shops", "find", "best", "deal", "deals", "where", "to", "get",
        "check", "sabse", "sasta", "sasti", "kahan", "milega", "milegi", "kitne", "ka", "ki", "ke", "please", "available", "right", "now", "today", "new", "it",
        "is", "what", "how", "much", "does", "cost", "costs", "tell", "give", "look", "up", "search", "on", "from", "which", "better", "with", "every", "many",
        "as", "possible", "sell", "sells", "selling", "that", "they", "and", "their", "list", "rate", "rates", "current", "in", "india", "under", "below",
        "within", "less", "than", "max", "maximum", "budget", "har", "jagah", "sab", "sabhi", "pe", "par", "mein", "me", "hai", "batao", "dikhao", "do", "you",
        "my", "options", "option", "who", "has", "lu", "se", "dekho", "dekh", "karo", "kar", "chahiye", "जगह", "सबसे", "सस्ता", "कीमत", "कहाँ", "मिलेगा",
    ]

    static let priceWords: Set<String> = ["price", "prices", "pricing", "cheapest", "cheaper", "cheap", "lowest", "cost", "costs", "deal", "deals",
                                          "buy", "₹", "rs", "inr", "kitne", "kitna", "kitni", "rate", "rates", "offer", "offers"]
    /// Things priced by date and booked, not bought from a shelf.
    static let bookingWords: Set<String> = ["flight", "flights", "hotel", "hotels", "train", "trains", "bus", "buses", "stay", "stays", "resort", "resorts",
                                            "hostel", "hostels", "homestay", "room", "rooms", "ticket", "tickets", "cab", "cabs", "trip", "holiday", "fare", "fares"]

    static func parse(_ transcript: String, region: RegionDefaults = .current) -> ResearchRequest? {
        let words = IntentRouter.content(transcript)
        guard words.count >= 2 else { return nil }
        let sentence = " " + words.joined(separator: " ") + " "
        let lower = " " + transcript.lowercased() + " "
        let budget = maxPrice(in: transcript)
        let compares = compareCues.contains { sentence.contains(" \($0) ") || lower.contains($0) && $0.unicodeScalars.contains { $0.value > 0x0900 } }
        let bestWithBudget = (sentence.contains(" best ") || sentence.contains(" top ")) && budget != nil
        let research = !Set(words).isDisjoint(with: ["research", "investigate", "report", "plan", "itinerary"])
        // Two named things side by side ("the X and the Y cameras", "X vs Y") is a comparison of features, not prices,
        // unless prices are asked for. Bookings priced by date (flights, hotels, trains) need dates and a booking site: research.
        let all = Set(words)
        let asksPrice = !all.isDisjoint(with: priceWords) || ["सस्ता", "कीमत", "sasta", "sasti"].contains { lower.contains($0) }
        let sideBySide = sentence.contains(" vs ") || sentence.contains(" versus ") || sentence.contains(" between ") || sentence.contains(" or ")
            || (sentence.contains(" and ") && !all.isDisjoint(with: ["compare", "comparison", "better"]))
        let booking = !all.isDisjoint(with: bookingWords)
        let kind: Kind
        if (compares || bestWithBudget), !booking, asksPrice || !sideBySide { kind = .compare }
        else if research || compares || bestWithBudget { kind = .research } else { return nil }
        // The subject: what's left after the request words, with any city.
        var city: String?
        var subjectWords: [String] = []
        var skipNext = false
        for (index, word) in words.enumerated() {
            if skipNext { skipNext = false; continue }
            if ["in", "near"].contains(word), index + 1 < words.count, words[index + 1] != region.regionName.lowercased(),
               !words[index + 1].contains(where: \.isNumber), index + 1 == words.count - 1 || ["for", "under", "below"].contains(words[min(index + 2, words.count - 1)]) {
                city = words[index + 1].prefix(1).uppercased() + words[index + 1].dropFirst()
                skipNext = true
                continue
            }
            // The budget's own number ("under ₹60,000" reads as "under 60 000").
            if word.contains(where: \.isNumber), budget != nil, index > 0,
               ["under", "below", "within", "than", "max", "budget", "upto", "up", "rs", "inr"].contains(words[index - 1]) || words[index - 1].allSatisfy(\.isNumber) && word.allSatisfy(\.isNumber) {
                continue
            }
            if word.hasPrefix("₹") || word == "rs" || word == "inr" || word == "rupees" || word == "k" || word == "lakh" || word == "lakhs" { continue }
            // "flights to Delhi" keeps its "to"; "where to buy" doesn't.
            if word == "to", index + 1 < words.count, !subjectStopWords.contains(words[index + 1]), !subjectWords.isEmpty {
                subjectWords.append(word)
                continue
            }
            if subjectStopWords.contains(word) { continue }
            subjectWords.append(word)
        }
        let subject = subjectWords.joined(separator: " ")
        guard !subject.isEmpty else { return nil }
        let everywhere = everywhereCues.contains { sentence.contains(" \($0) ") || lower.contains($0) }
        let used = !Set(words).isDisjoint(with: ["used", "refurbished", "renewed", "second", "secondhand", "pre-owned", "preowned", "purana"])
        return ResearchRequest(kind: kind, subject: subject, region: region, city: city, maxPrice: budget,
                               minimumSources: everywhere ? 8 : 5, allowsUsed: used, asksToCompare: compares || bestWithBudget)
    }

    /// "under ₹60,000", "below 60k", "under 1 lakh", "60000 ke andar".
    static func maxPrice(in transcript: String) -> Decimal? {
        let lowered = transcript.lowercased().replacingOccurrences(of: ",", with: "")
        let pattern = #"(?:under|below|within|less than|upto|up to|max|budget(?: of)?)\s*(?:₹|rs\.?|inr)?\s*(\d+(?:\.\d+)?)\s*(k|thousand|lakh|lakhs|l)?\b|(?:₹|rs\.?\s?)?(\d+(?:\.\d+)?)\s*(k|lakh)?\s*(?:ke andar|tak|से कम)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)) else { return nil }
        func group(_ index: Int) -> String? { Range(match.range(at: index), in: lowered).map { String(lowered[$0]) } }
        guard let digits = group(1) ?? group(3), var value = Decimal(string: digits) else { return nil }
        switch group(2) ?? group(4) {
        case "k", "thousand": value *= 1000
        case "lakh", "lakhs", "l": value *= 100_000
        default: break
        }
        return value
    }

    /// The query a web search or a site's own search box gets.
    var searchQuery: String { subject }
    var webSearchQuery: String { "\(subject) price buy online \(city ?? region.regionName)" }
}

// MARK: - A page, as read

nonisolated struct PageData: Sendable {
    nonisolated struct Link: Sendable, Equatable {
        var href: String
        var text: String
        /// The card around the link (its price, rating, stock), when it's a result.
        var context: String
    }

    var url: String
    var title: String
    var heading: String
    /// Parsed JSON-LD blocks. `Any` from JSONSerialization; only read, never mutated.
    nonisolated(unsafe) var jsonld: [Any]
    /// og:, product:, twitter:, itemprop and name meta tags, lowercased keys.
    var meta: [String: String]
    var text: String
    var links: [Link]

    init(url: String, title: String = "", heading: String = "", jsonld: [Any] = [], meta: [String: String] = [:], text: String = "", links: [Link] = []) {
        self.url = url
        self.title = title
        self.heading = heading
        self.jsonld = jsonld
        self.meta = meta
        self.text = text
        self.links = links
    }

    /// From the extension's agent.extract reply.
    init(extracted object: [String: Any]) {
        url = object["url"] as? String ?? ""
        title = object["title"] as? String ?? ""
        heading = object["heading"] as? String ?? ""
        jsonld = object["jsonld"] as? [Any] ?? []
        meta = (object["meta"] as? [String: Any] ?? [:]).reduce(into: [:]) { result, pair in
            if let value = pair.value as? String { result[pair.key.lowercased()] = value }
        }
        text = object["text"] as? String ?? ""
        links = (object["links"] as? [[String: Any]] ?? []).compactMap { item in
            guard let href = item["href"] as? String else { return nil }
            return Link(href: href, text: item["text"] as? String ?? "", context: item["context"] as? String ?? "")
        }
    }

    var host: String { URL(string: url)?.host?.lowercased().replacingOccurrences(of: "www.", with: "") ?? "" }

    /// Signs that the page is a wall, not the page: captcha, robot check, access denied.
    var isBlocked: Bool {
        let sample = (title + "\n" + text.prefix(1500)).lowercased()
        let walls = ["captcha", "are you a robot", "not a robot", "verify you are human", "verify you're human", "access denied", "403 forbidden",
                     "unusual traffic", "request blocked", "bot detection", "please enable cookies", "attention required"]
        return walls.contains { sample.contains($0) }
    }
}

/// HTML as fetched without a browser (no scripts run): the same fields the extension reads.
nonisolated enum HTMLExtract {
    static func page(html: String, url: String) -> PageData {
        var jsonld: [Any] = []
        for block in matches(#"<script[^>]*type=["']application/ld\+json["'][^>]*>([\s\S]*?)</script>"#, in: html) {
            if let data = block.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) { jsonld.append(object) }
        }
        var meta: [String: String] = [:]
        for tag in matches(#"(<meta\s[^>]*>)"#, in: html) {
            let key = attribute("property", in: tag) ?? attribute("name", in: tag) ?? attribute("itemprop", in: tag)
            if let key, let content = attribute("content", in: tag) { meta[key.lowercased()] = decode(content) }
        }
        // itemprop="price" on any element (microdata).
        if meta["price"] == nil, let tag = matches(#"(<[^>]*itemprop=["']price["'][^>]*>)"#, in: html).first, let content = attribute("content", in: tag) {
            meta["price"] = content
        }
        let title = matches(#"<title[^>]*>([\s\S]*?)</title>"#, in: html).first.map { decode(strip($0)) } ?? ""
        let heading = matches(#"<h1[^>]*>([\s\S]*?)</h1>"#, in: html).first.map { decode(strip($0)) } ?? ""
        var links: [PageData.Link] = []
        let base = URL(string: url)
        // A result card's price and stock usually follow its title link: the text up to the next link is its context.
        let source = html as NSString
        let anchors = (try? NSRegularExpression(pattern: #"<a\s[^>]*href=["']([^"'#]+)["'][^>]*>([\s\S]*?)</a>"#, options: [.caseInsensitive]))?
            .matches(in: html, range: NSRange(location: 0, length: source.length)) ?? []
        for (index, match) in anchors.prefix(400).enumerated() {
            let href = source.substring(with: match.range(at: 1)), inner = source.substring(with: match.range(at: 2))
            guard let resolved = URL(string: decode(href), relativeTo: base)?.absoluteURL.absoluteString, resolved.hasPrefix("http") else { continue }
            let text = decode(strip(inner)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let after = match.range.location + match.range.length
            let nextStart = index + 1 < anchors.count ? anchors[index + 1].range.location : source.length
            let span = source.substring(with: NSRange(location: after, length: min(max(0, nextStart - after), 1500)))
            let following = decode(strip(span)).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            let context = following.isEmpty ? "" : String((text + " " + following).prefix(500))
            links.append(PageData.Link(href: resolved, text: String(text.prefix(200)), context: context))
        }
        return PageData(url: url, title: title, heading: heading, jsonld: jsonld, meta: meta, text: text(of: html), links: links)
    }

    /// Visible text, one block per line.
    static func text(of html: String) -> String {
        var body = html.replacingOccurrences(of: #"<(script|style|noscript|svg|template)[^>]*>[\s\S]*?</\1>"#, with: " ", options: [.regularExpression, .caseInsensitive])
        body = body.replacingOccurrences(of: #"<(br|/p|/div|/li|/h[1-6]|/tr|/section|/article|/td|/th)[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        body = strip(body)
        let lines = decode(body).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func strip(_ html: String) -> String { html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression) }

    static func decode(_ text: String) -> String {
        var result = text
        for (entity, character) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&#8377;", "₹"), ("&#x20b9;", "₹"), ("&rupee;", "₹")] {
            result = result.replacingOccurrences(of: entity, with: character, options: .caseInsensitive)
        }
        return result
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        matches(#"\b"# + name + #"\s*=\s*["']([^"']*)["']"#, in: tag).first
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    private static func matchPairs(_ pattern: String, in text: String) -> [(String, String)] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let first = Range(match.range(at: 1), in: text), let second = Range(match.range(at: 2), in: text) else { return nil }
            return (String(text[first]), String(text[second]))
        }
    }
}

// MARK: - Offers

nonisolated struct OfferRecord: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case found
        case outOfStock = "out of stock"
        case noMatch = "no matching product"
        case blocked = "blocked the check (captcha or access denied)"
        case failed = "couldn't be read"
    }

    var source: String
    var title: String
    /// What sets this listing apart from the request ("Digital Edition", "bundle", "1TB", "refurbished").
    var variant: [String]
    var price: Decimal?
    var currency: String?
    var seller: String?
    var inStock: Bool?
    var delivery: String?
    var url: String
    var checkedAt: Date
    var status: Status
    /// How the price was read: "JSON-LD", "meta tags", "page text", "results card", "read by the brain".
    var method: String
    var note: String?

    var isUsed: Bool { variant.contains { ["refurbished", "renewed", "used", "pre-owned", "open box"].contains($0.lowercased()) } }
}

nonisolated enum OfferExtractor {
    // MARK: Prices

    static let currencySigns: [(String, String)] = [("₹", "INR"), ("rs.", "INR"), ("rs", "INR"), ("inr", "INR"), ("us$", "USD"), ("$", "USD"),
                                                    ("€", "EUR"), ("eur", "EUR"), ("£", "GBP"), ("gbp", "GBP"), ("usd", "USD"), ("aed", "AED"), ("¥", "JPY")]

    /// "₹49,990.00" → 49990; "49.990,00" isn't used in the user's region and reads as 49.99.
    static func decimal(_ raw: String) -> Decimal? {
        let cleaned = raw.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "0123456789.").inverted)
        guard let value = Decimal(string: cleaned), value > 0 else { return nil }
        return value
    }

    /// Every price in a line of text with its currency.
    static func prices(in line: String) -> [(Decimal, String)] {
        let pattern = #"(₹|rs\.?|inr|us\$|\$|€|eur|£|gbp|usd|aed|¥)\s?(\d{1,3}(?:[,\s]\d{2,3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let lowered = line.lowercased()
        return regex.matches(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)).compactMap { match in
            guard let signRange = Range(match.range(at: 1), in: lowered), let numberRange = Range(match.range(at: 2), in: lowered),
                  let value = decimal(String(lowered[numberRange])) else { return nil }
            let sign = String(lowered[signRange])
            let currency = currencySigns.first { $0.0 == sign }?.1 ?? "INR"
            return (value, currency)
        }
    }

    /// Lines whose price isn't what you pay: list prices, savings, instalments, cashback.
    static let notThePrice = #"\b(m\.?r\.?p|list price|was|save|saving|you save|off\b|discount|emi|per month|/mo|/month|a month|cashback|cash back|bank offer|coupon|exchange|upto|up to|starting|from\s+(₹|rs))"#

    static func price(inText text: String, near heading: String) -> (Decimal, String)? {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let start = heading.isEmpty ? 0 : (lines.firstIndex { $0.localizedCaseInsensitiveContains(String(heading.prefix(30))) } ?? 0)
        for line in lines[start...].prefix(60) + lines.prefix(start) {
            let lowered = line.lowercased()
            if lowered.range(of: notThePrice, options: .regularExpression) != nil, !lowered.contains("price:") && !lowered.contains("our price") && !lowered.contains("deal price") { continue }
            if let first = prices(in: line).first { return first }
        }
        return nil
    }

    // MARK: Stock and delivery

    static func stock(in text: String) -> Bool? {
        let lowered = text.lowercased()
        let out = ["out of stock", "sold out", "currently unavailable", "temporarily unavailable", "not available", "notify me", "coming soon", "no longer available"]
        if out.contains(where: lowered.contains) { return false }
        let inStock = ["in stock", "add to cart", "buy now", "add to bag", "available", "ships", "delivery by", "get it by"]
        return inStock.contains(where: lowered.contains) ? true : nil
    }

    static func availability(_ raw: String) -> Bool? {
        let lowered = raw.lowercased()
        if ["outofstock", "out of stock", "soldout", "sold out", "discontinued", "out_of_stock"].contains(where: lowered.contains) { return false }
        if ["instock", "in stock", "in_stock", "limitedavailability", "onlineonly", "preorder", "presale"].contains(where: lowered.contains) { return true }
        return nil
    }

    static func delivery(in text: String) -> String? {
        for line in text.components(separatedBy: "\n") {
            let lowered = line.lowercased()
            if ["delivery by", "get it by", "delivered by", "free delivery", "delivery in", "arrives", "ships in", "dispatch"].contains(where: lowered.contains) {
                return TaskContract.short(line.trimmingCharacters(in: .whitespaces), 60)
            }
        }
        return nil
    }

    // MARK: Matching

    static func tokens(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    static let fillerTokens: Set<String> = ["the", "a", "an", "and", "with", "for", "of", "in", "new", "buy", "online", "price", "best", "india", "console", "official"]

    /// How well a listing title matches what was asked (0…1). Every number asked for must be there.
    static func matchScore(title: String, subject: String) -> Double {
        let wanted = tokens(subject).filter { !fillerTokens.contains($0) }
        guard !wanted.isEmpty else { return 0 }
        let have = Set(tokens(title))
        // A model code also matches its spaced form ("ab5" and "ab 5"): compare letters and digits separately.
        let joined = tokens(title).joined()
        var hits = 0.0
        for word in wanted {
            if have.contains(word) || joined.contains(word) { hits += 1; continue }
            let letters = word.filter(\.isLetter), digits = word.filter(\.isNumber)
            if !letters.isEmpty, !digits.isEmpty, have.contains(digits), have.contains(where: { $0.hasPrefix(letters) || letters.hasPrefix($0) && $0.count >= 2 }) { hits += 0.9 }
        }
        let numbers = wanted.filter { $0.allSatisfy(\.isNumber) }
        if numbers.contains(where: { !have.contains($0) && !joined.contains($0) }) { return 0 }
        return hits / Double(wanted.count)
    }

    /// Accessory-only listings ("cover for…", "stand compatible with…") don't count as the thing itself.
    static let accessoryPatterns = #"\b(compatible with|for use with|case for|cover for|skin for|stand for|charger for|cable for|replacement|spare|accessor(y|ies)|protector|sticker|decal|mount|holder|sleeve|pouch)\b"#

    static func isAccessory(_ title: String, subject: String) -> Bool {
        let lowered = title.lowercased()
        guard lowered.range(of: accessoryPatterns, options: .regularExpression) != nil else { return false }
        // Unless the user asked for the accessory.
        return subject.lowercased().range(of: accessoryPatterns, options: .regularExpression) == nil
    }

    /// What sets a listing apart, as short tags.
    static func variantTags(title: String, subject: String) -> [String] {
        let lowered = title.lowercased()
        let wanted = Set(tokens(subject))
        var tags: [String] = []
        if let edition = firstMatch(#"\b([a-z0-9]+)\s+edition\b"#, in: lowered), !wanted.contains(edition) { tags.append(edition.capitalized + " Edition") }
        for word in ["slim", "pro", "lite", "mini", "max", "plus", "ultra", "standard", "deluxe", "digital", "disc"] where tokens(lowered).contains(word) && !wanted.contains(word) {
            if !tags.contains(where: { $0.lowercased().hasPrefix(word) }) { tags.append(word.capitalized) }
        }
        if lowered.range(of: #"\b(bundle|combo|pack of \d+|\d+\s*-?\s*pack|with\s+\d+\s+\w+|\+\s*\w+)"#, options: .regularExpression) != nil { tags.append("bundle") }
        if let storage = firstMatch(#"\b(\d+\s?(gb|tb))\b"#, in: lowered), !wanted.contains(storage.replacingOccurrences(of: " ", with: "")) { tags.append(storage.uppercased().replacingOccurrences(of: " ", with: "")) }
        for condition in ["refurbished", "renewed", "used", "pre-owned", "open box"] where lowered.contains(condition) { tags.append(condition) }
        return tags
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    // MARK: Reading a page

    /// The offer on a product page, best evidence first: JSON-LD, meta tags, page text.
    static func offer(on page: PageData, subject: String, source: String, now: Date = Date()) -> OfferRecord? {
        if let fromLD = jsonLDOffers(page.jsonld, pageURL: page.url).max(by: { matchScore(title: $0.title, subject: subject) < matchScore(title: $1.title, subject: subject) }),
           matchScore(title: fromLD.title, subject: subject) >= 0.6 {
            return record(source: source, title: fromLD.title, price: fromLD.price, currency: fromLD.currency, seller: fromLD.seller,
                          inStock: fromLD.inStock ?? stock(in: page.text), delivery: delivery(in: page.text), url: fromLD.url ?? page.url,
                          subject: subject, method: "JSON-LD", now: now)
        }
        let title = [page.meta["og:title"], page.heading, page.title].compactMap { $0 }.first { !$0.isEmpty && matchScore(title: $0, subject: subject) >= 0.6 }
        guard let title else { return nil }
        let metaPrice = page.meta["product:price:amount"] ?? page.meta["og:price:amount"] ?? page.meta["price"] ?? page.meta["twitter:data1"]
        if let metaPrice, let value = decimal(metaPrice) {
            let currency = page.meta["product:price:currency"] ?? page.meta["og:price:currency"] ?? page.meta["pricecurrency"] ?? page.meta["pricecurrency"]
            let stock = page.meta["product:availability"].flatMap(availability) ?? page.meta["og:availability"].flatMap(availability) ?? stock(in: page.text)
            return record(source: source, title: title, price: value, currency: currency?.uppercased() ?? "INR", seller: nil, inStock: stock,
                          delivery: delivery(in: page.text), url: page.url, subject: subject, method: "meta tags", now: now)
        }
        if let (value, currency) = price(inText: page.text, near: page.heading.isEmpty ? title : page.heading) {
            return record(source: source, title: title, price: value, currency: currency, seller: nil, inStock: stock(in: page.text),
                          delivery: delivery(in: page.text), url: page.url, subject: subject, method: "page text", now: now)
        }
        return nil
    }

    /// Offers straight from a results page's cards (when a product page can't be opened).
    static func cardOffers(on page: PageData, subject: String, source: String, now: Date = Date()) -> [OfferRecord] {
        page.links.compactMap { link -> OfferRecord? in
            let card = link.context.isEmpty ? link.text : link.context
            guard matchScore(title: link.text, subject: subject) >= 0.6, !isAccessory(link.text, subject: subject),
                  let (value, currency) = price(inText: card, near: "") else { return nil }
            return record(source: source, title: link.text, price: value, currency: currency, seller: nil, inStock: stock(in: card),
                          delivery: delivery(in: card), url: link.href, subject: subject, method: "results card", now: now)
        }
    }

    /// The product link on a results page that best matches what was asked.
    static func bestProductLink(on page: PageData, subject: String) -> PageData.Link? {
        let candidates = page.links.filter { link in
            guard let url = URL(string: link.href), url.host != nil else { return false }
            return matchScore(title: link.text, subject: subject) >= 0.6 && !isAccessory(link.text, subject: subject) && link.text.count >= 3
        }
        // Closest to the words asked (fewest extra words), then the one with a price on its card.
        return candidates.min { first, second in
            let firstExtra = tokens(first.text).count, secondExtra = tokens(second.text).count
            let firstPrice = price(inText: first.context, near: "") == nil ? 1 : 0, secondPrice = price(inText: second.context, near: "") == nil ? 1 : 0
            return (1 - matchScore(title: first.text, subject: subject), firstPrice, firstExtra) < (1 - matchScore(title: second.text, subject: subject), secondPrice, secondExtra)
        }
    }

    static func record(source: String, title: String, price: Decimal?, currency: String?, seller: String?, inStock: Bool?, delivery: String?,
                       url: String, subject: String, method: String, now: Date) -> OfferRecord {
        OfferRecord(source: source, title: TaskContract.short(title, 120), variant: variantTags(title: title, subject: subject), price: price,
                    currency: currency ?? "INR", seller: seller, inStock: inStock, delivery: delivery, url: url, checkedAt: now,
                    status: inStock == false ? .outOfStock : .found, method: method)
    }

    // MARK: JSON-LD

    struct LDOffer {
        var title: String
        var price: Decimal?
        var currency: String?
        var seller: String?
        var inStock: Bool?
        var url: String?
    }

    /// Product (with Offer, offers[] or AggregateOffer), a bare Offer, ItemList and @graph, at any depth.
    static func jsonLDOffers(_ blocks: [Any], pageURL: String) -> [LDOffer] {
        var found: [LDOffer] = []
        func types(_ object: [String: Any]) -> [String] {
            if let type = object["@type"] as? String { return [type.lowercased()] }
            return (object["@type"] as? [String] ?? []).map { $0.lowercased() }
        }
        func string(_ value: Any?) -> String? {
            if let text = value as? String { return text }
            if let number = value as? NSNumber { return number.stringValue }
            if let object = value as? [String: Any] { return string(object["name"] ?? object["@id"]) }
            return nil
        }
        func offerFields(_ offer: [String: Any]) -> (Decimal?, String?, String?, Bool?, String?) {
            var price = string(offer["price"] ?? offer["lowPrice"]).flatMap(decimal)
            var currency = string(offer["priceCurrency"])
            if price == nil, let specification = (offer["priceSpecification"] as? [String: Any]) ?? (offer["priceSpecification"] as? [[String: Any]])?.first {
                price = string(specification["price"]).flatMap(decimal)
                currency = currency ?? string(specification["priceCurrency"])
            }
            return (price, currency, string(offer["seller"]), string(offer["availability"]).flatMap(availability), string(offer["url"]))
        }
        func visit(_ value: Any, depth: Int) {
            guard depth < 8 else { return }
            if let list = value as? [Any] { list.forEach { visit($0, depth: depth + 1) }; return }
            guard let object = value as? [String: Any] else { return }
            let kinds = types(object)
            if kinds.contains(where: { $0.hasSuffix("product") || $0 == "productgroup" || $0 == "vehicle" || $0 == "individualproduct" }) {
                let name = string(object["name"]) ?? ""
                var offers: [[String: Any]] = []
                if let single = object["offers"] as? [String: Any] {
                    if let nested = single["offers"] as? [[String: Any]], !nested.isEmpty { offers = nested } else { offers = [single] }
                } else if let many = object["offers"] as? [[String: Any]] { offers = many }
                if offers.isEmpty { found.append(LDOffer(title: name, url: string(object["url"]))) }
                for offer in offers {
                    let (price, currency, seller, inStock, url) = offerFields(offer)
                    found.append(LDOffer(title: name, price: price, currency: currency, seller: seller, inStock: inStock, url: url ?? string(object["url"])))
                }
                if let variants = object["hasVariant"] { visit(variants, depth: depth + 1) }
            } else if kinds.contains("offer") || kinds.contains("aggregateoffer") {
                let (price, currency, seller, inStock, url) = offerFields(object)
                let name = string((object["itemOffered"] as? [String: Any])?["name"]) ?? string(object["name"]) ?? ""
                found.append(LDOffer(title: name, price: price, currency: currency, seller: seller, inStock: inStock, url: url))
            }
            for key in ["@graph", "itemListElement", "item", "mainEntity"] { if let inner = object[key] { visit(inner, depth: depth + 1) } }
        }
        blocks.forEach { visit($0, depth: 0) }
        return found.filter { $0.price != nil || !$0.title.isEmpty }
    }
}

// MARK: - The result

nonisolated struct CompareResult: Equatable, Sendable {
    var request: ResearchRequest
    /// Every source checked, one record each (the best offer there, or why there's none).
    var records: [OfferRecord]
    var ranked: [OfferRecord]
    var unavailable: [OfferRecord]
    var failed: [OfferRecord]
    var checkedAt: Date

    var sourcesChecked: Int { Set(records.map(\.source)).count }
    var cheapest: OfferRecord? { ranked.first }

    static func make(request: ResearchRequest, records: [OfferRecord], now: Date = Date()) -> CompareResult {
        let usable = records.filter { record in
            record.status == .found && record.price != nil && record.inStock != false
                && (request.allowsUsed || !record.isUsed)
                && (request.maxPrice.map { limit in (record.price ?? 0) <= limit } ?? true)
        }
        let currency = request.region.currencyCode
        // Same currency first, by price; then any other currency (can't be compared directly).
        let ranked = usable.sorted { first, second in
            let firstHome = first.currency == currency, secondHome = second.currency == currency
            if firstHome != secondHome { return firstHome }
            return (first.price ?? 0) < (second.price ?? 0)
        }
        let unavailable = records.filter { $0.status == .outOfStock || ($0.status == .found && $0.inStock == false)
            || ($0.status == .found && !request.allowsUsed && $0.isUsed)
            || ($0.status == .found && request.maxPrice != nil && ($0.price ?? 0) > (request.maxPrice ?? 0)) }
        let failed = records.filter { [.blocked, .failed, .noMatch].contains($0.status) }
        return CompareResult(request: request, records: records, ranked: ranked, unavailable: unavailable, failed: failed, checkedAt: now)
    }

    /// Tags most listings share: the "like" in like-with-like.
    var commonVariant: [String] {
        var counts: [String: Int] = [:]
        for record in ranked { counts[record.variant.sorted().joined(separator: "+"), default: 0] += 1 }
        return counts.max { $0.value < $1.value || $0.value == $1.value && $0.key.count > $1.key.count }?.key.split(separator: "+").map(String.init) ?? []
    }

    static func money(_ value: Decimal?, _ currency: String?) -> String {
        guard let value else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency ?? "INR"
        formatter.locale = Locale(identifier: (currency ?? "INR") == "INR" ? "en_IN" : "en_US")
        var whole = Decimal()
        var copy = value
        NSDecimalRound(&whole, &copy, 0, .plain)
        formatter.maximumFractionDigits = value == whole ? 0 : 2
        return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    /// The one line Luno says.
    var spokenLine: String {
        guard let cheapest else {
            return sourcesChecked == 0 ? "I couldn't check any sources for \(request.subject)."
                : "I checked \(sourcesChecked) sources for \(request.subject), but none had it in stock at a price I could read."
        }
        var line = "Cheapest: \(Self.money(cheapest.price, cheapest.currency)) at \(cheapest.source)"
        if !cheapest.variant.isEmpty { line += " (\(cheapest.variant.joined(separator: ", ")))" }
        line += ", out of \(sourcesChecked) sources I checked."
        // The cheapest of the usual version, when the cheapest is a different one.
        let common = Set(commonVariant)
        if Set(cheapest.variant) != common, let usual = ranked.first(where: { Set($0.variant) == common }) {
            let label = common.isEmpty ? "the standard version" : "the \(common.sorted().joined(separator: ", ")) version"
            line += " For \(label), it's \(Self.money(usual.price, usual.currency)) at \(usual.source)."
        }
        return line
    }

    /// The card: a ranked table with links, then what was out of stock and what couldn't be checked.
    var markdown: String {
        let time = DateFormatter.localizedString(from: checkedAt, dateStyle: .none, timeStyle: .short)
        var lines = ["## \(request.subject.capitalized): prices compared", "", spokenLine, ""]
        if !ranked.isEmpty {
            let common = Set(commonVariant)
            lines += ["| # | Where | Product | Price | Stock | Delivery |", "|---|---|---|---|---|---|"]
            for (index, record) in ranked.enumerated() {
                let differs = Set(record.variant) != common && !record.variant.isEmpty ? " ⚠︎ " + record.variant.joined(separator: ", ") : ""
                let title = record.title.replacingOccurrences(of: "|", with: "/")
                lines.append("| \(index + 1) | [\(record.source)](\(record.url)) | \(title)\(differs) | \(Self.money(record.price, record.currency)) | \(record.inStock == true ? "In stock" : "Not shown") | \(record.delivery?.replacingOccurrences(of: "|", with: "/") ?? "—") |")
            }
            lines.append("")
            if ranked.contains(where: { Set($0.variant) != common && !$0.variant.isEmpty }) {
                lines.append("⚠︎ marks a different version from most listings: compare like with like.")
                lines.append("")
            }
        }
        if !unavailable.isEmpty {
            lines += ["**Out of stock or not what you asked for**", ""]
            lines += unavailable.map { record in
                let price = record.price == nil ? "" : " — " + Self.money(record.price, record.currency)
                let why = record.status == .outOfStock || record.inStock == false ? "out of stock" : record.isUsed ? "used or refurbished" : "over your budget"
                return "- [\(record.source)](\(record.url)): \(record.title)\(price) (\(why))"
            }
            lines.append("")
        }
        if !failed.isEmpty {
            lines += ["**Couldn't check**", ""]
            lines += failed.map { "- \($0.source): \($0.status.rawValue)\($0.note.map { " (\($0))" } ?? "")" }
            lines.append("")
        }
        lines.append("Checked \(sourcesChecked) sources in \(request.city ?? request.region.regionName) at \(time). Prices change; the links go to each listing.")
        return lines.joined(separator: "\n")
    }
}
