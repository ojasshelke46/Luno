//
//  DiagramRenderer.swift
//  Luno
//
//  Renders a DiagramSpec offline: the bundled Mermaid build (Luno/Diagrams/
//  mermaid.min.js, MIT) runs in a WKWebView themed to LunoDS (cream, thick
//  ink outlines, hard shadows, coloured boxes). Teaching mode reveals boxes
//  and arrows step by step; the current step pulses, earlier ones dim.
//

import AppKit
import SwiftUI
import WebKit

@MainActor
final class DiagramRenderer: NSObject, WKScriptMessageHandler {
    let webView: WKWebView
    /// The rendered diagram's natural size (CSS pixels), once Mermaid has drawn it.
    private(set) var contentSize: CGSize?
    private(set) var renderError: String?
    private(set) var revealedStep = -1
    var onRendered: ((CGSize) -> Void)?
    var onFailed: ((String) -> Void)?
    private var pendingScripts: [String] = []
    private var isPageReady = false

    /// The Mermaid build, read once (5.7 MB).
    static let mermaidSource: String? = {
        let bundled = Bundle.main.url(forResource: "mermaid.min", withExtension: "js")
        let beside = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("mermaid.min.js")
        let override = ProcessInfo.processInfo.environment["LUNO_MERMAID_JS"].map(URL.init(fileURLWithPath:))
        for url in [override, bundled, beside].compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        }
        return nil
    }()

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.suppressesIncrementalRendering = true
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 420), configuration: configuration)
        super.init()
        webView.setValue(false, forKey: "drawsBackground")
        configuration.userContentController.add(WeakMessageHandler(self), name: "luno")
        if let mermaid = Self.mermaidSource {
            configuration.userContentController.addUserScript(WKUserScript(source: mermaid, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        webView.loadHTMLString(Self.page, baseURL: nil)
    }

    /// Draws the spec; with `stepByStep`, everything starts hidden until `reveal(step:)`.
    func render(_ spec: DiagramSpec, stepByStep: Bool) {
        guard Self.mermaidSource != nil else {
            renderError = "The diagram renderer is missing."
            onFailed?(renderError ?? "")
            return
        }
        let steps = spec.steps.map(\.show)
        let payload: [String: Any] = ["source": spec.mermaidSource, "steps": steps, "order": spec.drawingOrder,
                                      "edges": spec.edges.map { [$0.from, $0.to] }, "stepByStep": stepByStep && spec.revealsStepByStep]
        guard let data = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: data, encoding: .utf8) else { return }
        run("window.lunoRender(\(json))")
    }

    func reveal(step: Int) {
        revealedStep = step
        run("window.lunoReveal(\(step))")
    }

    /// The end of the explanation: everything visible, nothing pulsing.
    func showAll() { run("window.lunoShowAll()") }

    private func run(_ script: String) {
        guard isPageReady else { pendingScripts.append(script); return }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            isPageReady = true
            let queued = pendingScripts
            pendingScripts = []
            queued.forEach(run)
        case "rendered":
            let size = CGSize(width: (body["width"] as? Double) ?? 600, height: (body["height"] as? Double) ?? 400)
            contentSize = size
            onRendered?(size)
        case "error":
            renderError = body["message"] as? String ?? "Mermaid couldn't draw it"
            onFailed?(renderError ?? "")
        default:
            break
        }
    }

    // MARK: Export

    /// Exports show the final state at once: a fade or a pulse mid-way would be
    /// captured half drawn (and never advances in a window that isn't on screen).
    private func freezingMotion<Value>(_ body: () async -> Value?) async -> Value? {
        _ = try? await webView.evaluateJavaScript("document.body.classList.add('luno-static'); true")
        try? await Task.sleep(for: .milliseconds(60))
        let value = await body()
        _ = try? await webView.evaluateJavaScript("document.body.classList.remove('luno-static'); true")
        return value
    }

    func pngData() async -> Data? {
        await freezingMotion {
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = true
            guard let image = try? await webView.takeSnapshot(configuration: configuration),
                  let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
            return bitmap.representation(using: .png, properties: [:])
        }
    }

    func pdfData() async -> Data? {
        await freezingMotion { try? await webView.pdf(configuration: WKPDFConfiguration()) }
    }

    // MARK: The page

    static let page = """
    <!doctype html><html><head><meta charset="utf-8"><style>
    html,body{margin:0;background:#FBF6EE;font-family:ui-rounded,-apple-system,"Helvetica Neue",sans-serif}
    #root{padding:18px 22px 22px 18px;display:flex;justify-content:center}
    #root svg{max-width:100%;height:auto;overflow:visible}
    .node rect,.node polygon,.node circle,.node ellipse,.node path,.mindmap-node rect,.mindmap-node circle,.mindmap-node path{
      stroke:#121212!important;stroke-width:3px!important}
    .node rect{rx:12px;ry:12px}
    .node .label,.nodeLabel,.mindmap-node text{color:#121212!important;fill:#121212!important;font-weight:700;font-size:15px}
    .flowchart-link,.edgePath path,path.relation{stroke:#121212!important;stroke-width:3px!important}
    marker path{fill:#121212!important;stroke:#121212!important}
    .edgeLabel,.edgeLabel rect,.edgeLabel p{background:#FBF6EE!important;fill:#FBF6EE!important;color:#121212!important;font-weight:600;font-size:13px}
    .luno-step{transition:opacity 260ms cubic-bezier(0.23,1,0.32,1)}
    .luno-hidden{opacity:0!important}
    .luno-past{opacity:.62}
    .luno-current{animation:lunoPulse 1.3s ease-in-out infinite;transform-box:fill-box;transform-origin:center}
    @keyframes lunoPulse{0%,100%{transform:scale(1)}50%{transform:scale(1.06)}}
    @media (prefers-reduced-motion: reduce){.luno-current{animation:none}.luno-step{transition:none}}
    body.luno-static .luno-step{transition:none!important}
    body.luno-static .luno-current{animation:none!important}
    </style></head><body><div id="root"></div><script>
    const post = (m) => window.webkit?.messageHandlers?.luno?.postMessage(m);
    let nodes = {}, edges = [], plan = { steps: [], stepByStep: false };
    if (window.mermaid) {
      mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme: "base",
        themeVariables: { background: "#FBF6EE", primaryColor: "#FFD22E", primaryBorderColor: "#121212", primaryTextColor: "#121212",
                          lineColor: "#121212", fontSize: "15px", fontFamily: "ui-rounded,-apple-system,sans-serif",
                          actorBkg: "#FFD22E", actorBorder: "#121212", noteBkgColor: "#5BF29B", cScale0: "#FFD22E", cScale1: "#5BF29B",
                          cScale2: "#C9A8FF", cScale3: "#FF8CC6", cScale4: "#7DE9FA", cScale5: "#FFAA66" },
        flowchart: { curve: "basis", padding: 16, nodeSpacing: 46, rankSpacing: 56, htmlLabels: true } });
    }
    window.lunoRender = async (payload) => {
      plan = payload; nodes = {}; edges = [];
      const root = document.getElementById("root");
      try {
        const { svg } = await mermaid.render("luno" + Date.now(), payload.source);
        root.innerHTML = svg;
      } catch (error) { post({ type: "error", message: String(error?.message ?? error) }); return; }
      const svg = root.querySelector("svg");
      // Flowchart boxes: g.node#flowchart-<id>-<n>. Mind maps: drawing order.
      const flow = [...root.querySelectorAll("g.node")].filter((g) => /^flowchart-/.test(g.id));
      if (flow.length) flow.forEach((g) => { const m = g.id.match(/^flowchart-(.+)-\\d+$/); if (m) nodes[m[1]] = g; });
      else [...root.querySelectorAll("g.mindmap-node, g.node")].forEach((g, i) => { if (payload.order[i]) nodes[payload.order[i]] = g; });
      // Arrows: path#L_<from>_<to>_<n> (ids have no underscores); labels carry the same id in data-id.
      const labelFor = {};
      for (const label of root.querySelectorAll("g.edgeLabel")) {
        const id = label.querySelector("[data-id]")?.dataset.id;
        if (id) labelFor[id] = label;
      }
      [...root.querySelectorAll("path.flowchart-link, .edgePaths path")].forEach((path, i) => {
        // Mermaid prefixes the element id with the render id; data-id is the clean "L_<from>_<to>_<n>".
        const id = path.dataset.id || (path.id || "").replace(/^.*?(L_)/, "$1");
        const parts = id.split("_");
        const pair = parts.length >= 3 ? [parts[1], parts[2]] : (payload.edges[i] ?? null);
        if (pair) edges.push({ from: pair[0], to: pair[1], elements: [path, labelFor[id]].filter(Boolean) });
      });
      // Hard ink shadows: an ink copy of each box, 4 px down and right, behind it
      // (WebKit draws neither CSS drop-shadow nor feDropShadow on these shapes reliably).
      for (const shape of root.querySelectorAll(".node .label-container, .node > rect, .node > polygon, .node > circle, .mindmap-node .node-bkg")) {
        const shadow = shape.cloneNode(false);
        shadow.removeAttribute("class");
        shadow.setAttribute("style", "fill:#121212 !important;stroke:#121212 !important;stroke-width:3px !important");
        shadow.setAttribute("transform", ((shape.getAttribute("transform") || "") + " translate(4,4)").trim());
        shape.parentNode.insertBefore(shadow, shape);
      }
      for (const element of [...Object.values(nodes), ...edges.flatMap((e) => e.elements)]) element.classList.add("luno-step");
      if (payload.stepByStep && Object.keys(nodes).length) window.lunoReveal(-1); else window.lunoShowAll();
      const box = svg.viewBox?.baseVal;
      post({ type: "rendered", width: (box?.width || svg.getBoundingClientRect().width) + 40, height: (box?.height || svg.getBoundingClientRect().height) + 40 });
    };
    window.lunoReveal = (index) => {
      const shownBefore = new Set(plan.steps.slice(0, Math.max(index, 0)).flat());
      const current = new Set(index >= 0 ? (plan.steps[index] ?? []) : []);
      for (const [id, g] of Object.entries(nodes)) {
        g.classList.toggle("luno-hidden", !shownBefore.has(id) && !current.has(id));
        g.classList.toggle("luno-past", shownBefore.has(id) && !current.has(id));
        g.classList.toggle("luno-current", current.has(id));
      }
      const visible = (id) => shownBefore.has(id) || current.has(id) || !(id in nodes);
      for (const edge of edges) for (const element of edge.elements) element.classList.toggle("luno-hidden", !(visible(edge.from) && visible(edge.to)));
    };
    window.lunoShowAll = () => {
      for (const element of document.querySelectorAll(".luno-step")) element.classList.remove("luno-hidden", "luno-past", "luno-current");
    };
    post({ type: "ready", mermaid: Boolean(window.mermaid) });
    </script></body></html>
    """
}

/// WKUserContentController retains its handlers; this keeps the renderer free to go.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// The renderer's web view inside SwiftUI.
struct DiagramWebView: NSViewRepresentable {
    let renderer: DiagramRenderer
    func makeNSView(context: Context) -> WKWebView { renderer.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
