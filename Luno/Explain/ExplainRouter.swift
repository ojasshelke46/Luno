//
//  ExplainRouter.swift
//  Luno
//
//  Explain Mode (12L): which questions get the explainer window. The rule is
//  about the shape of the question, never its subject: asking how something
//  works, what happens inside it, or to see it (in 3D, animated, visually),
//  in English, Hindi, Hinglish or Marathi. "Explain this" counts when the
//  user inked something while asking. Questions about using an app (how do
//  I…, this button, this setting) and about text (this error, this line)
//  stay with the voice answer that points and draws.
//

import Foundation

nonisolated enum ExplainRouter {
    /// "How does … work", "how … works", "how is … made": a mechanism.
    static let mechanismPatterns = [
        #"\bhow\s+(does|do|did)\b.{1,80}\b(work|works|working|function|run|happen|form|move|grow|beat|fly|start)\b"#,
        // "How does the heart pump blood": a determiner and a thing, then any verb.
        #"\bhow\s+(does|do)\s+(a|an|the|this|that|these|those|our|my|your|its)\s+\w+"#,
        #"\bhow\s+(an?\s+|the\s+|this\s+|that\s+|these\s+)?\S+(\s+\S+){0,4}\s+(works|functions|runs|happens|forms)\b"#,
        #"\bhow\s+(is|are|was|were)\b.{1,80}\b(made|formed|built|produced|created|generated|powered)\b"#,
        #"\bwhat\s+happens\s+(inside|in\s+side|within)\b"#,
        #"\bwhat('s|\s+is)\s+inside\b"#,
        #"\bworking\s+(principle|mechanism)\b"#,
        #"\bkaise\s+(kaam|kam|chalta|chalti|chalte|banta|banti|bante|hota|hoti|hote|udta|udti|dhadakta)\b"#,
        #"\b(andar|ander)\s+kya\s+(hota|hai)\b"#,
        #"\b(kasa|kase|kashi)\s+(kaam|kam|chalto|chalte|banto|bante)\b"#,
        #"कैसे\s+(काम|चलता|चलती|चलते|बनता|बनती|बनते|होता|होती|उड़ता|धड़कता)"#,
        #"अंदर\s+क्या"#,
        #"(कसं|कसे|कसा|कशी)\s+(काम|चालत|चालतो|चालते|बनत|बनतो|तयार)"#,
        #"आत\s+काय"#,
    ]

    /// Asking to see it: an explanation that should be shown, not only said.
    static let visualPatterns = [
        #"\b(in|as\s+a|with\s+a)\s+3\s?d\b"#, #"\b3\s?d\s+(model|view|animation|diagram)\b"#,
        #"\b(animate|animated|animation|visuali[sz]e|visually|visual\s+explanation)\b"#,
        #"\bshow\s+me\s+how\b"#, #"\bdikhao\s+kaise\b"#, #"\bkaise\s+\S+\s+dikhao\b"#,
        #"दिखाओ\s+कैसे"#, #"कैसे\s+.{1,30}\s+दिखाओ"#, #"दाखव"#,
    ]

    /// "Explain this", "samjhao", "समझाओ", "समजावून सांग".
    static let explainPatterns = [
        #"\bexplain\b"#, #"\bsamjhao\b"#, #"\bsamjha\s+(do|dena|de)\b"#, #"\bsamjhaiye\b"#, #"\bteach\s+me\b"#, #"\bbreak\s+(it|this)\s+down\b"#,
        #"समझाओ"#, #"समझा\s+(दो|दीजिए)"#, #"समझाइए"#, #"समजाव"#, #"समजावून"#,
    ]

    /// Asking what a thing is made of: its structure, anatomy or parts.
    static let structurePatterns = [
        #"\b(structure|anatomy|cross[\s-]?section|cut\s?away|internal\s+parts|inner\s+parts|parts\s+of|components\s+of|made\s+up\s+of)\b"#,
        #"\bhow\s+(is|are)\b.{1,60}\bbuilt\b"#,
        #"\b(banawat|banavat|sanrachna|rachna|dhancha|dhacha)\b"#,
        #"संरचना"#, #"बनावट"#, #"ढांचा"#, #"ढाँचा"#, #"रचना"#,
    ]

    /// Asking for a diagram or a labelled drawing.
    static let diagramPatterns = [
        #"\b(diagram|diagrams|schematic|labell?ed\s+(drawing|sketch|picture))\b"#, #"डायग्राम"#, #"आरेख"#,
    ]

    /// Drawing on what's already on screen ("mark it on this picture"): the voice answer draws there.
    static let onScreenPatterns = [
        #"\b(on|over)\s+(this|the|my|that)\s+(screen|image|picture|photo|screenshot|page|pic)\b"#,
        #"\b(mark|circle|annotate|highlight|underline)\s+(it|this|that|them|the|on)\b"#, #"\bdraw\s+on\b"#,
    ]

    /// Using an app, or reading text: the voice answer (pointing, underlining) fits better.
    static let interfacePatterns = [
        #"\bhow\s+(do|can|should)\s+i\b"#, #"\bhow\s+to\b"#, #"\bwhere\s+(is|are|do|can)\b"#,
        #"\b(button|setting|settings|option|menu|tab|toggle|shortcut|icon|page|website|link|field|checkbox|app|feature)\b"#,
        #"\b(error|warning|message|code|line|function|sentence|paragraph|word|email|text|log)\b"#,
    ]

    /// "How does this look", "how do they compare": opinions and comparisons, not mechanisms.
    static let notMechanism = [#"\b(look|looks|feel|feels|sound|sounds|seem|seems|taste|tastes|smell|smells|go|goes|going|went|end|ends|ended|compare|cost|costs|know|mean|means|spell|pronounce|rank|score)\b"#]

    private static func matches(_ text: String, _ patterns: [String]) -> Bool {
        patterns.contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Whether this question opens the explainer. `hasInk`: the user drew on the screen while asking.
    static func wants(_ transcript: String, hasInk: Bool = false) -> Bool {
        let text = transcript.lowercased().replacingOccurrences(of: "’", with: "'")
        let visual = matches(text, visualPatterns)
        // An explicit ask to see it in 3D or animated wins over everything.
        if visual { return true }
        let aboutInterface = matches(text, interfacePatterns)
        if matches(text, mechanismPatterns) { return !aboutInterface && !matches(text, notMechanism) }
        // "Tell me this windmill's structure in a diagram", "explain it with a diagram": the explainer draws it.
        // Drawing on the screenshot itself, and app or text questions, stay with the voice answer.
        let structure = matches(text, structurePatterns), diagram = matches(text, diagramPatterns)
        if (structure || (diagram && matches(text, explainPatterns))) && !aboutInterface && !matches(text, onScreenPatterns) { return true }
        // "Explain this" alone needs something inked, and something that isn't a control or text.
        return hasInk && matches(text, explainPatterns) && !aboutInterface
    }

    /// The visual the question suggests (the brain may still choose another).
    static func visualHint(_ transcript: String) -> SceneSpec.Visual? {
        let text = transcript.lowercased()
        if text.range(of: #"\b3\s?d\b"#, options: .regularExpression) != nil { return .model3d }
        if matches(text, [#"\b(graph|chart|plot|trend|statistics|percentage)\b"#, #"ग्राफ"#]) { return .chart }
        if matches(text, [#"\b(equation|solve|derive|derivation|proof|prove|integral|formula)\b"#, #"समीकरण"#]) { return .math }
        if matches(text, [#"\b(algorithm|recursion|loop|program|function\s+call|sorting|binary\s+search)\b"#]) { return .code }
        if matches(text, [#"\b(timeline|history\s+of|sequence\s+of\s+events|when\s+did|chronolog)"#, #"इतिहास"#]) { return .timeline }
        if matches(text, [#"\b(cycle|process|flow|pipeline|steps\s+of|life\s+cycle|system)\b"#, #"चक्र"#, #"प्रक्रिया"#]) { return .diagram2d }
        return nil
    }
}
