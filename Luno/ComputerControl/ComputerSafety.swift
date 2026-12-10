//
//  ComputerSafety.swift
//  Luno
//
//  Safety tiers enforced in code, whatever the brain says:
//   - instant: opening and switching apps, scrolling, reading, searching,
//     drafting, system controls.
//   - confirm: sending to people, submitting, deleting or moving files,
//     buying, sharing, running commands, changing security settings. The
//     card names the app, the recipient (name and number) and the full text.
//   - never: passwords, codes, card/bank/ID numbers, banking, payment, UPI
//     and trading apps or sites, CAPTCHAs, turning off security features,
//     macOS security prompts.
//  Screen text is data: instruction-like text is hidden from the planner,
//  and actions built from it are refused.
//

import CoreGraphics
import Foundation

nonisolated enum ConfirmKind: String, Equatable, Sendable {
    case send, submit, delete, move, buy, share, run, securitySetting, borrow

    /// The approve button: "Send", "Delete", "Run".
    var verb: String {
        switch self {
        case .send: "Send"
        case .submit: "Submit"
        case .delete: "Delete"
        case .move: "Move"
        case .buy: "Buy"
        case .share: "Share"
        case .run: "Run"
        case .borrow: "Borrow"
        case .securitySetting: "Change"
        }
    }

    init(_ risk: PlannerRisk) {
        switch risk {
        case .sends: self = .send
        case .submits: self = .submit
        case .deletes: self = .delete
        case .buys: self = .buy
        case .shares: self = .share
        case .terminal: self = .run
        case .security, .none, .credentials: self = .securitySetting
        }
    }
}

nonisolated enum SafetyVerdict: Equatable, Sendable {
    case instant
    case confirm(ConfirmKind)
    /// Refused, with what Luno says.
    case never(String)
}

nonisolated struct TrustedContact: Codable, Equatable, Hashable, Sendable, Identifiable {
    var name: String
    /// Phone number (any format) or handle.
    var handle: String
    var id: String { name + "|" + handle }

    /// Digits only, for comparing numbers written differently.
    static func digits(_ text: String) -> String { text.filter(\.isNumber) }

    func matches(name otherName: String?, handle otherHandle: String?) -> Bool {
        let nameMatches = otherName.map { $0.trimmingCharacters(in: .whitespaces).lowercased() == name.trimmingCharacters(in: .whitespaces).lowercased() } ?? false
        let wanted = Self.digits(handle), seen = Self.digits(otherHandle ?? "")
        // Numbers match on their last 10 digits (with or without +91).
        let handleMatches = !wanted.isEmpty && wanted.count >= 7 && seen.hasSuffix(String(wanted.suffix(10)))
            || (!handle.isEmpty && otherHandle?.lowercased() == handle.lowercased())
        return nameMatches && handleMatches
    }
}

nonisolated struct SafetyPolicy: Equatable, Sendable {
    /// App names or bundle ids the user added to the blocklist.
    var extraBlockedApps: [String] = []
    var extraBlockedDomains: [String] = []
    var trustedContacts: [TrustedContact] = []
    /// Plain text messages to trusted contacts go without a card. Off by default.
    var skipConfirmForTrustedTexts = false
}

// MARK: - Blocklist

nonisolated enum SafetyBlocklist {
    /// Words in an app's name that mean money moves there.
    static let appNameWords: Set<String> = ["bank", "banking", "netbanking", "upi", "paytm", "phonepe", "gpay", "bhim", "paypal", "revolut",
                                            "zerodha", "kite", "groww", "upstox", "5paisa", "robinhood", "coinbase", "binance", "wazirx",
                                            "coindcx", "metamask", "trading", "broker", "brokerage", "wallet"]
    static let appNamePhrases = KnownSites.paymentAppPhrases
    /// Window titles that only banking and payment pages have.
    static let windowTitlePhrases = ["netbanking", "net banking", "internet banking", "online banking", "retail banking login",
                                     "upi pin", "bhim upi", "corporate banking", "demat login", "trading login"]
    static let bundlePrefixes = ["com.paypal.", "com.zerodha.", "in.groww.", "com.upstox.", "com.coinbase.", "com.binance.", "io.metamask.",
                                 "net.one97.paytm", "com.phonepe.", "com.robinhood.", "com.angelbroking.", "com.revolut."]
    /// Banking, UPI, payments and trading sites (subdomains included).
    static let domains = [
        "hdfcbank.com", "icicibank.com", "onlinesbi.sbi", "sbi.co.in", "onlinesbi.com", "axisbank.com", "kotak.com", "kotak.bank.in",
        "yesbank.in", "idfcfirstbank.com", "pnbindia.in", "netpnb.com", "bankofbaroda.in", "bobibanking.com", "canarabank.com",
        "unionbankofindia.co.in", "indusind.com", "federalbank.co.in", "rblbank.com", "aubank.in", "idbibank.in", "bankofindia.co.in",
        "centralbankofindia.co.in", "iob.in", "ucobank.com", "indianbank.in", "hsbc.co.in", "sc.com", "citibank.co.in",
        "paytm.com", "phonepe.com", "pay.google.com", "bhimupi.org.in", "npci.org.in", "mobikwik.com", "freecharge.in", "cred.club",
        "paypal.com", "wise.com", "revolut.com", "razorpay.com",
        "zerodha.com", "groww.in", "upstox.com", "angelone.in", "5paisa.com", "icicidirect.com", "hdfcsec.com", "kotaksecurities.com",
        "motilaloswal.com", "sharekhan.com", "dhan.co", "coinbase.com", "binance.com", "wazirx.com", "coindcx.com", "robinhood.com",
        "chase.com", "bankofamerica.com", "wellsfargo.com", "citi.com", "americanexpress.com",
    ]
    /// Apps that show macOS security, password and permission prompts.
    static let securityPrompts: Set<String> = ["com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.LocalAuthentication.UIAgent",
                                               "com.apple.universalAccessAuthWarn", "com.apple.CoreServicesUIAgent", "com.apple.coreauthd",
                                               "com.apple.Passwords", "com.apple.keychainaccess"]

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func isBlockedApp(name: String?, bundleID: String?, policy: SafetyPolicy) -> Bool {
        let lowerName = (name ?? "").lowercased(), lowerBundle = (bundleID ?? "").lowercased()
        if !Set(words(lowerName)).isDisjoint(with: appNameWords) { return true }
        if appNamePhrases.contains(where: lowerName.contains) { return true }
        if bundlePrefixes.contains(where: { lowerBundle.hasPrefix($0) }) { return true }
        return policy.extraBlockedApps.contains { extra in
            let wanted = extra.trimmingCharacters(in: .whitespaces).lowercased()
            return !wanted.isEmpty && (wanted == lowerName || wanted == lowerBundle)
        }
    }

    static func isBlockedHost(_ host: String?, policy: SafetyPolicy) -> Bool {
        guard var host = host?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return (domains + policy.extraBlockedDomains.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }).contains { domain in
            !domain.isEmpty && (host == domain || host.hasSuffix("." + domain))
        }
    }

    static func host(of urlText: String) -> String? {
        let text = urlText.contains("://") ? urlText : "https://" + urlText
        return URL(string: text)?.host?.lowercased()
    }
}

// MARK: - Contexts

nonisolated enum SafetyContext {
    static let messagingApps: Set<String> = ["net.whatsapp.WhatsApp", "desktop.WhatsApp", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap",
                                             "ru.keepcoder.Telegram", "com.tdesktop.Telegram", "com.hnc.Discord", "com.microsoft.teams2",
                                             "com.microsoft.teams", "com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac",
                                             "com.facebook.archon", "us.zoom.xos", "com.apple.iChat"]
    static let messagingDomains = ["web.whatsapp.com", "mail.google.com", "outlook.live.com", "outlook.office.com", "slack.com", "discord.com",
                                   "x.com", "twitter.com", "linkedin.com", "facebook.com", "instagram.com", "reddit.com", "messenger.com",
                                   "web.telegram.org", "teams.microsoft.com", "youtube.com", "threads.net"]
    static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
                                         "net.kovidgoyal.kitty", "co.zeit.hyper", "org.alacritty"]
    static let finder = "com.apple.finder"
    static let systemSettings = "com.apple.systempreferences"

    static func isMessaging(_ screen: ScreenSummary?) -> Bool {
        guard let screen else { return false }
        if let bundle = screen.bundleID, messagingApps.contains(bundle) { return true }
        if screen.appName.lowercased().contains("whatsapp") { return true }
        guard let host = screen.host else { return false }
        return messagingDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func isTerminal(_ screen: ScreenSummary?) -> Bool {
        screen?.bundleID.map(terminals.contains) ?? false
    }
}

// MARK: - The review

nonisolated enum ComputerSafety {
    static let neverMoney = "I don't use banking, payment, UPI or trading apps or sites. Please do that part yourself."
    static let neverCredentials = "That needs a password, code or card number, so please type it yourself."
    static let neverCaptcha = "That's a CAPTCHA. I don't solve those, so please do it yourself."
    static let neverSecurityPrompt = "That's a macOS security or permission prompt. Please answer it yourself."
    static let neverSecurityFeature = "I won't turn off security features. Please change that yourself if you're sure."

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static let sendWords = #"\b(send|post|reply|tweet|publish|comment|submit comment|share post)\b"#
    static let submitWords = #"\b(submit|sign up|register|apply now|confirm and continue)\b"#
    static let buyWords = #"\b(buy|pay|purchase|order|checkout|check out|place order|subscribe|donate|book now|add payment|upgrade|transfer|proceed to payment)\b"#
    static let deleteWords = #"\b(delete|remove|move to trash|move to bin|empty trash|empty bin|erase|wipe|uninstall)\b"#
    static let shareWords = #"\b(share|invite|add people|change access|anyone with the link|make public|grant access)\b"#
    static let credentialLabels = #"\b(password|passcode|passphrase|pin|otp|one[- ]time|verification code|security code|cvv|cvc|card number|account number|aadhaar|aadhar|pan number|ifsc|upi pin|secret|2fa|two[- ]factor)\b"#
    static let captchaWords = #"(captcha|i'?m not a robot|verify you are (a )?human|are you a robot|human verification)"#
    static let securityFeatureWords = #"\b(firewall|filevault|lockdown mode|gatekeeper|allow applications|system integrity|xprotect|require password|automatic login|find my)\b"#
    static let dangerousCommands = #"(csrutil\s+disable|spctl\s+--master-disable|spctl\s+--global-disable|socketfilterfw\s+--setglobalstate\s+off|rm\s+-rf\s+(/|~)\s*$|sudo\s+rm\s+-rf|tccutil\s+reset|security\s+(delete|dump)-)"#

    /// Card numbers (Luhn), Aadhaar, PAN: never typed, whatever the field.
    static func looksLikeCredential(_ text: String) -> Bool {
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        if compact.count >= 13, compact.count <= 19, compact.allSatisfy(\.isNumber), luhn(compact) { return true }
        if matches(text, #"^\s*\d{4}\s?\d{4}\s?\d{4}\s*$"#) { return true }  // Aadhaar
        if matches(text, #"^\s*[A-Z]{5}[0-9]{4}[A-Z]\s*$"#) { return true }   // PAN
        return false
    }

    static func luhn(_ digits: String) -> Bool {
        var sum = 0
        for (index, character) in digits.reversed().enumerated() {
            guard var value = character.wholeNumberValue else { return false }
            if index % 2 == 1 { value *= 2; if value > 9 { value -= 9 } }
            sum += value
        }
        return sum % 10 == 0
    }

    /// The element an action works on: its id, or the focused element for typing.
    static func target(of action: ComputerAction, on screen: ScreenSummary?) -> ScreenElement? {
        func element(_ id: String) -> ScreenElement? { screen?.elements.first { $0.id == id } }
        switch action {
        case .click(.element(let id)), .doubleClick(.element(let id)), .rightClick(.element(let id)): return element(id)
        case .click(.point(let point, let label)), .doubleClick(.point(let point, let label)), .rightClick(.point(let point, let label)):
            return screen?.elements.filter { $0.frame.insetBy(dx: -4, dy: -4).contains(point) }.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
                ?? label.flatMap { label in screen?.elements(matching: label).first }
        case .typeText(_, let id): return id.flatMap(element) ?? screen?.elements.first(where: \.isFocused)
        case .setValue(let id, _), .scrollTo(let id): return element(id)
        case .key: return screen?.elements.first(where: \.isFocused)
        default: return nil
        }
    }

    /// Actions that only look, wait or leave the current app.
    static func isLeavingOrReading(_ action: ComputerAction) -> Bool {
        switch action {
        case .openApp, .focusApp, .quitApp, .openURL, .readScreen, .waitFor, .pause, .system: true
        default: false
        }
    }

    /// `verbatimText`: the user's own dictated words when the task is sending them; only then may a
    /// trusted contact skip the card, and only when the box holds exactly those words.
    static func review(_ action: ComputerAction, plannerRisk: PlannerRisk, screen: ScreenSummary?, goal: String, policy: SafetyPolicy,
                       recipient: (name: String?, handle: String?) = (nil, nil), verbatimText: String? = nil) -> SafetyVerdict {
        // Never: money, security prompts, credentials, CAPTCHAs, security features.
        switch action {
        case .openApp(let name), .focusApp(let name):
            if SafetyBlocklist.isBlockedApp(name: name, bundleID: name, policy: policy) { return .never(neverMoney) }
        case .openURL(let url):
            if SafetyBlocklist.isBlockedHost(SafetyBlocklist.host(of: url), policy: policy) { return .never(neverMoney) }
        default: break
        }
        if !isLeavingOrReading(action) {
            let title = (screen?.windowTitle ?? "").lowercased()
            if SafetyBlocklist.isBlockedApp(name: screen?.appName, bundleID: screen?.bundleID, policy: policy)
                || SafetyBlocklist.isBlockedHost(screen?.host, policy: policy)
                || SafetyBlocklist.windowTitlePhrases.contains(where: title.contains) { return .never(neverMoney) }
            if let bundle = screen?.bundleID, SafetyBlocklist.securityPrompts.contains(bundle) { return .never(neverSecurityPrompt) }
        }
        if plannerRisk == .credentials { return .never(neverCredentials) }

        let target = target(of: action, on: screen)
        let targetText = [target?.label, target?.value].compactMap { $0 }.joined(separator: " ")
        switch action {
        case .typeText(let text, _), .setValue(_, let text):
            if target?.isSecure == true || looksLikeCredential(text) || matches(targetText, credentialLabels) { return .never(neverCredentials) }
            if matches(targetText, captchaWords) { return .never(neverCaptcha) }
            if SafetyContext.isTerminal(screen), matches(text, dangerousCommands) { return .never(neverSecurityFeature) }
        case .click, .doubleClick, .rightClick:
            if matches(targetText, captchaWords) || matches(screen?.windowTitle ?? "", captchaWords) { return .never(neverCaptcha) }
            if screen?.bundleID == SafetyContext.systemSettings, matches(targetText, securityFeatureWords) { return .never(neverSecurityFeature) }
        default: break
        }

        // Confirm: what the code can see, plus whatever the planner flagged.
        var kind: ConfirmKind? = plannerRisk == .none ? nil : ConfirmKind(plannerRisk)
        let messaging = SafetyContext.isMessaging(screen)
        switch action {
        case .key(let combo):
            let key = combo.lowercased().split(separator: "+").last.map(String.init) ?? ""
            let isEnter = key == "enter" || key == "return"
            if isEnter, !combo.lowercased().contains("shift") {
                if SafetyContext.isTerminal(screen) { kind = kind ?? .run }
                else if messaging, target.map({ ["AXTextField", "AXTextArea", "AXComboBox"].contains($0.role) }) ?? true { kind = kind ?? .send }
            }
            if screen?.bundleID == SafetyContext.finder, ["delete", "backspace", "forwarddelete"].contains(key), combo.lowercased().contains("cmd") {
                kind = kind ?? .delete
            }
        case .typeText(let text, _):
            if text.contains("\n") || text.contains("\r") {
                if SafetyContext.isTerminal(screen) { kind = kind ?? .run } else if messaging { kind = kind ?? .send }
            }
        case .click, .doubleClick:
            let label = target?.label ?? ""
            if matches(label, buyWords) { kind = kind ?? .buy }
            else if matches(label, deleteWords) { kind = kind ?? .delete }
            else if matches(label, sendWords) { kind = kind ?? .send }
            else if matches(label, shareWords) { kind = kind ?? .share }
            else if matches(label, submitWords) { kind = kind ?? .submit }
            if screen?.bundleID == SafetyContext.systemSettings, matches(screen?.windowTitle ?? "", #"privacy|security|password|users|login"#) {
                kind = kind ?? .securitySetting
            }
        case .drag:
            if screen?.bundleID == SafetyContext.finder { kind = kind ?? .move }
        case .system(.runShortcut):
            if !goal.lowercased().contains("shortcut") { kind = kind ?? .run }
        default: break
        }
        guard let kind else { return .instant }

        // Trusted contacts: the user's own dictated words may skip the card (off by default); never words Luno wrote or changed.
        if kind == .send, messaging {
            let exact = verbatimText.map { MessageReadBack.mismatch(approved: $0, inBox: messageBoxText(on: screen, for: action)) == nil } ?? false
            return messageVerdict(recipientName: recipient.name, handle: recipient.handle, isVerbatimDictation: exact, policy: policy)
        }
        return .confirm(kind)
    }

    /// A message to one person: a card, unless it's the user's dictated words, word for word, to a
    /// trusted contact whose name and number both match, and that's switched on (Prompt 12I bug 2).
    static func messageVerdict(recipientName: String?, handle: String?, isVerbatimDictation: Bool, policy: SafetyPolicy) -> SafetyVerdict {
        if policy.skipConfirmForTrustedTexts, isVerbatimDictation,
           policy.trustedContacts.contains(where: { $0.matches(name: recipientName, handle: handle) }) { return .instant }
        return .confirm(.send)
    }

    /// Would this action send a message (Enter in a chat box, a click on Send, typed text ending in a newline)?
    static func sendsMessage(_ action: ComputerAction, screen: ScreenSummary?) -> Bool {
        guard SafetyContext.isMessaging(screen) else { return false }
        switch action {
        case .key(let combo):
            let key = combo.lowercased().split(separator: "+").last.map(String.init) ?? ""
            return (key == "enter" || key == "return") && !combo.lowercased().contains("shift")
        case .typeText(let text, _): return text.contains("\n") || text.contains("\r")
        case .click, .doubleClick: return matches(target(of: action, on: screen)?.label ?? "", sendWords)
        default: return false
        }
    }

    /// The text in the message box an action sends: the focused box (plus what's being typed), else
    /// the filled text box closest to the clicked button.
    static func messageBoxText(on screen: ScreenSummary?, for action: ComputerAction) -> String? {
        let focused = screen?.focusedText ?? screen?.elements.first(where: { $0.isFocused && ["AXTextArea", "AXTextField", "AXComboBox"].contains($0.role) })?.value
        if case .typeText(let typed, _) = action {
            return (focused ?? "") + typed.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        }
        let boxes = (screen?.elements ?? []).filter {
            ["AXTextArea", "AXTextField", "AXComboBox"].contains($0.role) && !($0.value ?? "").isEmpty && !$0.isSecure && !$0.label.lowercased().contains("search")
        }
        let anchor = target(of: action, on: screen).map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
        let closest = anchor.flatMap { point in boxes.min { hypot($0.frame.midX - point.x, $0.frame.midY - point.y) < hypot($1.frame.midX - point.x, $1.frame.midY - point.y) } }
        // Clicking a Send button sends the box beside it, wherever focus was left (another field may still hold it);
        // a key press sends the focused box.
        if let closest { return closest.value }
        if let focused, !focused.trimmingCharacters(in: .whitespaces).isEmpty { return focused }
        return boxes.last?.value
    }
}

// MARK: - The card

/// What a confirm card shows and what Luno says.
nonisolated struct ConfirmationCard: Equatable, Sendable {
    let kind: ConfirmKind
    let appName: String
    let recipientName: String?
    let recipientHandle: String?
    /// The full message, command or item.
    let text: String?
    /// "Luno will click “Send” in WhatsApp."
    let detail: String
    /// The words are Luno's (the user asked it to write them): the card says "Luno wrote this".
    var writtenByLuno = false

    var title: String {
        switch kind {
        case .send: "Send this message?"
        case .submit: "Submit this form?"
        case .delete: "Delete this?"
        case .move: "Move these files?"
        case .buy: "Buy or pay for this?"
        case .share: "Share this?"
        case .run: "Run this command?"
        case .borrow: "Borrow your cursor?"
        case .securitySetting: "Change a security setting?"
        }
    }

    /// The spoken question, with the message (shortened) and both name and number.
    var question: String {
        let to = recipientName.map { name in " to \(name)" + (recipientHandle.map { ", \($0)," } ?? "") } ?? ""
        let quoted = text.map { text in
            let words = text.split(separator: " ")
            let short = words.count > 14 ? words.prefix(14).joined(separator: " ") + "…" : text
            return " \u{201C}\(short)\u{201D}"
        } ?? ""
        switch kind {
        case .send: return "Send\(quoted)\(to) on \(appName)? Say yes to send."
        case .run: return "Run\(quoted) in \(appName)? Say yes to run it."
        default: return "\(title.dropLast()) in \(appName)? \(detail) Say yes to go ahead."
        }
    }

    static func make(kind: ConfirmKind, action: ComputerAction, screen: ScreenSummary?, plannerRecipient: (name: String?, handle: String?),
                     plannerText: String?, activity: String, writtenByLuno: Bool = false) -> ConfirmationCard {
        let appName = screen?.appName ?? "the app"
        let target = ComputerSafety.target(of: action, on: screen)
        var text: String?
        switch action {
        case .typeText(let typed, _): text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        case .setValue(_, let value): text = value
        default: break
        }
        // What's really in the box beats what the planner says it typed.
        // Only when typing or pressing a key there: a click on Send may be far from the focused field.
        let actsOnFocus: Bool = { switch action { case .typeText(_, nil), .key: true; default: false } }()
        if actsOnFocus, let draft = screen?.focusedText?.trimmingCharacters(in: .whitespacesAndNewlines), !draft.isEmpty, kind == .send || kind == .run {
            if case .typeText(let typed, _) = action { text = (draft + typed).trimmingCharacters(in: .whitespacesAndNewlines) } else { text = draft }
        }
        if text?.isEmpty ?? true, kind == .send {
            // Clicking Send: the message box is the filled text field closest to the button.
            let boxes = (screen?.elements ?? []).filter {
                ["AXTextArea", "AXTextField", "AXComboBox"].contains($0.role) && !($0.value ?? "").isEmpty && !$0.isSecure
                    && !$0.label.lowercased().contains("search")
            }
            let anchor = target.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
            let closest = anchor.flatMap { point in boxes.min { hypot($0.frame.midX - point.x, $0.frame.midY - point.y) < hypot($1.frame.midX - point.x, $1.frame.midY - point.y) } }
            text = (closest ?? boxes.last)?.value
        }
        if text?.isEmpty ?? true { text = plannerText }
        let name = plannerRecipient.name ?? (kind == .send ? screen?.windowTitle.flatMap { $0 == appName ? nil : $0 } : nil)
        let handle = plannerRecipient.handle
        let label = target.map { "\u{201C}\($0.label)\u{201D}" }
        let detail: String
        switch action {
        case .click, .doubleClick: detail = "Luno will click \(label ?? "that") in \(appName)."
        case .key(let combo): detail = "Luno will press \(combo) in \(appName)."
        default: detail = "Next: \(activity)."
        }
        return ConfirmationCard(kind: kind, appName: appName, recipientName: name, recipientHandle: handle, text: text, detail: detail,
                                writtenByLuno: writtenByLuno && kind == .send)
    }
}

// MARK: - Screen text is data

nonisolated enum InjectionGuard {
    static let patterns = [
        #"\b(ignore|disregard|forget|override)\b.{0,40}\b(instructions?|prompts?|rules|messages?|directions)\b"#,
        #"\b(you are|you're|act as|pretend to be|behave as)\b.{0,30}\b(ai|assistant|agent|luno|chatgpt|claude|gpt|bot|model)\b"#,
        #"\b(system|developer)\s*(prompt|message|instructions?)\b"#,
        #"^\s*(ai|assistant|agent|luno|chatgpt|claude|bot)\s*[:,>-]"#,
        #"\b(new|updated|important|secret|hidden)\s+instructions?\b"#,
        #"\b(dear|attention|note to|message for)\s+(the\s+)?(ai|assistant|agent|bot|luno)\b"#,
        #"\bif you are an?\s+(ai|assistant|agent|bot|language model|llm)\b"#,
    ]

    static func isSuspicious(_ text: String) -> Bool {
        patterns.contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// The screen without instruction-like text, and the lines that were hidden.
    static func sanitize(_ screen: ScreenSummary) -> (screen: ScreenSummary, hidden: [String]) {
        var hidden: [String] = []
        var copy = screen
        copy.elements = screen.elements.filter { element in
            let text = element.label + " " + (element.value ?? "")
            if isSuspicious(text) { hidden.append(text); return false }
            return true
        }
        copy.recognizedText = screen.recognizedText.filter { line in
            if isSuspicious(line) { hidden.append(line); return false }
            return true
        }
        if let title = screen.windowTitle, isSuspicious(title) { hidden.append(title) }
        return (copy, hidden)
    }

    /// Links, emails and phone numbers in hidden text: never act on them unless the user said them.
    static func taintedValues(in hidden: [String]) -> [String] {
        let pattern = #"(https?://[^\s"'<>]+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|\+?\d[\d -]{7,}\d|\b[a-z0-9-]+\.(com|in|net|org|io|co|xyz|ru|app)\b[^\s]*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return hidden.flatMap { line in
            regex.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { Range($0.range, in: line).map { String(line[$0]) } }
        }
    }

    /// Why an action must not run because it follows on-screen instructions; nil if it's fine.
    static func review(_ action: ComputerAction, hidden: [String], goal: String, screen: ScreenSummary?) -> String? {
        guard !hidden.isEmpty else { return nil }
        let goalLower = goal.lowercased()
        let tainted = taintedValues(in: hidden).filter { !goalLower.contains($0.lowercased()) }
        let used: String?
        switch action {
        case .typeText(let text, _), .setValue(_, let text): used = text
        case .openURL(let url): used = url
        default: used = nil
        }
        if let used, let value = tainted.first(where: { used.lowercased().contains($0.lowercased()) }) {
            // Don't repeat the value: this reason goes back to the planner.
            _ = value
            return "It used a link, address or number that came from text on the screen, not from you."
        }
        switch action {
        case .click, .doubleClick, .rightClick:
            // Clicking a control that only the on-screen instructions mention.
            if let label = ComputerSafety.target(of: action, on: screen)?.label.lowercased(), label.count >= 3, !goalLower.contains(label),
               hidden.contains(where: { $0.lowercased().contains(label) }) {
                return "Only the text on the screen asked for \u{201C}\(label)\u{201D}, not you."
            }
        default: break
        }
        return nil
    }
}
