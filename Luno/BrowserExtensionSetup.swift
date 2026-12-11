//
//  BrowserExtensionSetup.swift
//  Luno
//
//  Sets up browser control: writes the Luno extension to
//  ~/Library/Application Support/Luno/Chrome Extension (for Chrome's "Load
//  unpacked") and registers the native messaging host, which is this app's
//  own binary, with Chrome and other Chromium browsers.
//

import AppKit
import Combine

@MainActor
final class BrowserExtensionSetup: ObservableObject {
    @Published private(set) var isHostRegistered = false
    @Published private(set) var message = ""

    let extensionFolder: URL
    private let supportRoot: URL
    private let executablePath: String

    /// Chromium browsers' Application Support folders, relative to ~/Library/Application Support.
    static let browserFolders = ["Google/Chrome", "Google/Chrome Beta", "Google/Chrome Canary", "Chromium",
                                 "BraveSoftware/Brave-Browser", "Microsoft Edge"]

    init(supportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
         executablePath: String = Bundle.main.executablePath ?? "") {
        self.supportRoot = supportRoot
        self.executablePath = executablePath
        extensionFolder = supportRoot.appendingPathComponent("Luno/Chrome Extension", isDirectory: true)
        refreshStatus()
    }

    private func hostManifestURL(_ browserFolder: String) -> URL {
        supportRoot.appendingPathComponent(browserFolder).appendingPathComponent("NativeMessagingHosts/\(BrowserNativeHost.hostName).json")
    }

    static func hostManifest(executablePath: String) -> [String: Any] {
        ["name": BrowserNativeHost.hostName,
         "description": "Luno browser control",
         "path": executablePath,
         "type": "stdio",
         "allowed_origins": ["chrome-extension://\(BrowserNativeHost.extensionID)/"]]
    }

    func refreshStatus() {
        let manifest = hostManifestURL("Google/Chrome")
        guard let data = try? Data(contentsOf: manifest),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { isHostRegistered = false; return }
        isHostRegistered = json["path"] as? String == executablePath
    }

    /// The unpacked copy, rewritten with this build's files, only when the user installed it before.
    func refreshInstalledExtension() -> Bool {
        guard FileManager.default.fileExists(atPath: extensionFolder.appendingPathComponent("manifest.json").path) else { return false }
        do {
            for file in BrowserExtensionFiles.all {
                try file.contents.write(to: extensionFolder.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
            }
            return true
        } catch {
            LunoLog.note(LunoLog.browser, "browser", "couldn't update the extension files: \(error.localizedDescription)")
            return false
        }
    }

    /// Writes the extension and host manifests. Chrome is always set up;
    /// other Chromium browsers only when they're installed.
    func install() throws {
        try FileManager.default.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        for file in BrowserExtensionFiles.all {
            try file.contents.write(to: extensionFolder.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
        }
        let manifest = try JSONSerialization.data(withJSONObject: Self.hostManifest(executablePath: executablePath), options: [.prettyPrinted, .sortedKeys])
        for folder in Self.browserFolders where folder == "Google/Chrome"
            || FileManager.default.fileExists(atPath: supportRoot.appendingPathComponent(folder).path) {
            let url = hostManifestURL(folder)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manifest.write(to: url, options: .atomic)
        }
        refreshStatus()
    }

    /// Installs, then shows the folder and Chrome's extensions page.
    func setUpChrome() {
        do {
            try install()
            NSWorkspace.shared.activateFileViewerSelecting([extensionFolder])
            if let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"),
               let extensionsPage = URL(string: "chrome://extensions") {
                NSWorkspace.shared.open([extensionsPage], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
            }
            message = "In Chrome, turn on Developer mode, click Load unpacked and choose the \u{201C}Chrome Extension\u{201D} folder Luno just showed you."
        } catch {
            message = "Couldn't set up Chrome: \(error.localizedDescription)"
        }
    }
}
