//
//  ExplainEvalSubjects.swift
//  Prompt 12L slice L8: the ExplainEval subjects.
//
//  44 subjects in 10 domains, 12 of them in Hindi or Hinglish and 2 in
//  Marathi. Each has the question as spoken, the visuals that fit, the key
//  terms a correct explanation uses, and compact reference content from which
//  the eval writes the reply a good brain would stream. Subject names are
//  allowed here (tests), never in the app.
//

import Foundation

struct EvalSubject {
    enum Language: String {
        case english, hindi, hinglish, marathi
        var code: String {
            switch self {
            case .english: "en-IN"
            case .hindi, .hinglish: "hi-IN"
            case .marathi: "mr-IN"
            }
        }
    }

    struct Part {
        let id: String
        let name: String
        let shape: String
        let color: String
    }

    enum Content {
        /// Parts in the order the beats reveal them; part 0 is there from the start.
        case model(title: String, parts: [Part], flow: Bool, beats: [String])
        /// Boxes in the order the beats reveal them, around a circle when `cycle`.
        case diagram(title: String, nodes: [String], cycle: Bool, beats: [String])
        case math(title: String, steps: [(expr: String, note: String)], beats: [String])
        case chart(title: String, kind: String, categories: [String], series: [(name: String, values: [Double])],
                   xLabel: String, yLabel: String, beats: [(say: String, step: Int?)])
        case code(title: String, language: String, lines: [String], steps: [(line: Int, note: String)], beats: [String])
        case timeline(title: String, events: [(when: String, title: String, detail: String)], beats: [String])
    }

    let id: String
    let domain: String
    let language: Language
    let question: String
    var hasInk = false
    /// What the inked thing is, for the live run (there is no screenshot).
    var inkedThing: String?
    /// Visuals that fit; the reference reply uses the first.
    let allowed: [String]
    /// Groups of alternatives; a correct explanation uses most groups.
    let keyTerms: [[String]]
    let content: Content
    /// Unusable replies the scripted brain sends before the good one (the retry ladder).
    var unusableReplies = 0
    /// Kept as a picture in docs/evals/12L-snapshots/.
    var snapshot = false
}

/// Questions that must stay with the ordinary voice answer.
struct EvalControl {
    let question: String
    var hasInk = false
}

enum EvalSubjects {
    static func part(_ id: String, _ name: String, _ shape: String, _ color: String) -> EvalSubject.Part {
        EvalSubject.Part(id: id, name: name, shape: shape, color: color)
    }

    static let all: [EvalSubject] = machines + biology + chemistry + earth + astronomy + maths + computing + data + history + devices + inked

    // MARK: Machines and engineering

    static let machines: [EvalSubject] = [
        EvalSubject(id: "car-engine", domain: "machines", language: .english, question: "How does a car engine work?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["piston"], ["spark"], ["crankshaft", "crank"], ["fuel"]],
                    content: .model(title: "inside a car engine", parts: [
                        part("block", "engine block", "box", "#9AA5B1"), part("valve", "intake valve", "capsule", "#7FA7D9"),
                        part("piston", "piston", "cylinder", "#C9CED6"), part("spark", "spark plug", "cone", "#F2C46D"),
                        part("crank", "crankshaft", "torus", "#E5533D")], flow: true, beats: [
                        "A car engine turns small explosions into spinning motion.",
                        "The intake valve lets a mix of air and fuel into the cylinder.",
                        "The piston moves up and squeezes that mix.",
                        "The spark plug lights it, and the burst of hot gas pushes the piston down.",
                        "The crankshaft turns that up and down push into rotation that drives the wheels."]),
                    snapshot: true),
        EvalSubject(id: "hydraulic-jack", domain: "machines", language: .english, question: "How does a hydraulic jack lift a car?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["pressure"], ["piston"], ["oil", "fluid"]],
                    content: .model(title: "a hydraulic jack", parts: [
                        part("tank", "oil tank", "box", "#B8C4D6"), part("small", "small piston", "cylinder", "#E5533D"),
                        part("line", "oil line", "capsule", "#F2C46D"), part("big", "big piston", "cylinder", "#3A7BD5"),
                        part("saddle", "lifting saddle", "box", "#7A8B99")], flow: true, beats: [
                        "A hydraulic jack lifts a car using oil, which can't be squeezed.",
                        "Pumping the handle pushes a small piston into the oil.",
                        "The oil carries that pressure through a line to the other side.",
                        "The same pressure acts on a much bigger piston, so the force is multiplied.",
                        "The big piston rises slowly and lifts the car on its saddle."])),
        EvalSubject(id: "windmill", domain: "machines", language: .hinglish, question: "Windmill kaise kaam karta hai?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["hawa", "wind"], ["blade"], ["generator"], ["bijli", "electricity"]],
                    content: .model(title: "windmill ke andar", parts: [
                        part("tower", "tower", "cylinder", "#D8CFC0"), part("blades", "blades", "box", "#F4F1EA"),
                        part("hub", "hub", "sphere", "#E5533D"), part("shaft", "shaft", "capsule", "#9AA5B1"),
                        part("generator", "generator", "box", "#3A7BD5")], flow: false, beats: [
                        "Windmill hawa ki taakat ko bijli mein badalta hai.",
                        "Hawa blades ko dhakelti hai aur woh ghoomne lagte hain.",
                        "Blades hub se jude hain, jo ek shaft ko ghumata hai.",
                        "Shaft andar generator tak jaata hai.",
                        "Generator us ghoomne se bijli banata hai."])),
        EvalSubject(id: "pin-lock", domain: "machines", language: .english, question: "How does a lock and key work?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["pin"], ["plug"], ["spring"], ["key"]],
                    content: .model(title: "a pin tumbler lock", parts: [
                        part("body", "lock body", "box", "#C9A227"), part("plug", "plug", "cylinder", "#9AA5B1"),
                        part("pins", "pin stacks", "capsule", "#E5533D"), part("springs", "springs", "torus", "#7FA7D9"),
                        part("key", "key", "box", "#F2C46D")], flow: false, beats: [
                        "A pin tumbler lock has a plug inside a body, and the plug must turn to open it.",
                        "The plug is the part the key goes into.",
                        "Stacks of pins cross the gap between the plug and the body, so it can't turn.",
                        "Springs press the pins down to keep it jammed.",
                        "The right key lifts every pin stack until the gaps line up, and the plug turns."]),
                    unusableReplies: 1),
    ]

    // MARK: Biology and anatomy

    static let biology: [EvalSubject] = [
        EvalSubject(id: "lungs", domain: "biology", language: .english, question: "How do the lungs work?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["oxygen"], ["diaphragm"], ["bronch", "windpipe", "trachea"], ["carbon dioxide"]],
                    content: .model(title: "how lungs breathe", parts: [
                        part("trachea", "windpipe", "cylinder", "#F0A3B5"), part("bronchi", "bronchi", "capsule", "#E5533D"),
                        part("left", "left lung", "sphere", "#F28B82"), part("right", "right lung", "sphere", "#F6AEA9"),
                        part("diaphragm", "diaphragm", "box", "#B5651D")], flow: true, beats: [
                        "Breathing starts at the windpipe, which carries air down into your chest.",
                        "It splits into two tubes called bronchi, one for each lung.",
                        "In the lungs, tiny air sacs pass oxygen into the blood.",
                        "Carbon dioxide moves the other way and is breathed out.",
                        "The diaphragm below pulls down to draw air in and relaxes to push it out."])),
        EvalSubject(id: "kidney", domain: "biology", language: .hindi, question: "किडनी कैसे काम करती है?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["खून", "रक्त"], ["नेफ्रॉन", "फ़िल्टर", "छान"], ["पेशाब", "मूत्र"]],
                    content: .model(title: "किडनी के अंदर", parts: [
                        part("kidney", "किडनी", "sphere", "#B5523B"), part("artery", "धमनी", "capsule", "#E5533D"),
                        part("nephron", "नेफ्रॉन", "torus", "#F2C46D"), part("vein", "शिरा", "capsule", "#5B8FD6"),
                        part("ureter", "मूत्रवाहिनी", "cylinder", "#D8CFC0")], flow: true, beats: [
                        "किडनी खून को छानकर साफ़ करने वाला अंग है।",
                        "धमनी से खून किडनी में आता है।",
                        "अंदर लाखों छोटे फ़िल्टर, जिन्हें नेफ्रॉन कहते हैं, कचरा और ज़्यादा पानी अलग करते हैं।",
                        "साफ़ खून शिरा से वापस शरीर में जाता है।",
                        "कचरा पेशाब बनकर मूत्रवाहिनी से मूत्राशय तक जाता है।"]),
                    snapshot: true),
        EvalSubject(id: "cell-division", domain: "biology", language: .english, question: "What happens inside a cell when it divides?",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["dna"], ["chromosome"], ["two"]],
                    content: .diagram(title: "a cell dividing", nodes: ["copy the DNA", "chromosomes line up", "pulled apart", "two new cells"], cycle: false, beats: [
                        "Before a cell divides, it copies all of its DNA.",
                        "The copied chromosomes line up across the middle of the cell.",
                        "Fibres pull each pair apart to opposite ends.",
                        "The cell pinches in the middle and becomes two cells with the same DNA."])),
        EvalSubject(id: "ear", domain: "biology", language: .marathi, question: "कान कसं काम करतो?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["आवाज"], ["पडद"], ["मेंदू"]],
                    content: .model(title: "कानाच्या आत", parts: [
                        part("outer", "बाहेरचा कान", "torus", "#F0A3B5"), part("canal", "कानाची नळी", "cylinder", "#F2C46D"),
                        part("drum", "कानाचा पडदा", "box", "#E5533D"), part("bones", "छोटी हाडं", "capsule", "#F4F1EA"),
                        part("cochlea", "कॉक्लिया", "torus", "#8B5CF6")], flow: true, beats: [
                        "कान आवाजाच्या लहरी पकडून मेंदूला संदेश पाठवतो.",
                        "आवाज कानाच्या नळीतून आत जातो.",
                        "तो कानाच्या पडद्याला थरथरवतो.",
                        "तीन छोटी हाडं ही थरथर वाढवून पुढे नेतात.",
                        "कॉक्लियामधल्या पेशी ती थरथर संदेशात बदलून मेंदूकडे पाठवतात."])),
    ]

    // MARK: Chemistry

    static let chemistry: [EvalSubject] = [
        EvalSubject(id: "battery", domain: "chemistry", language: .english, question: "How does a battery make electricity?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["electron"], ["electrolyte"], ["ion"]],
                    content: .model(title: "inside a battery", parts: [
                        part("case", "case", "cylinder", "#9AA5B1"), part("anode", "negative end", "box", "#5B8FD6"),
                        part("electrolyte", "electrolyte", "box", "#F2C46D"), part("cathode", "positive end", "box", "#E5533D"),
                        part("wire", "wire", "capsule", "#C9A227")], flow: true, beats: [
                        "A battery stores energy as chemicals that want to react.",
                        "At the negative end, a reaction frees electrons.",
                        "The electrolyte lets ions move inside but blocks electrons.",
                        "So the electrons gather, and the positive end is ready to take them.",
                        "Connect a wire and electrons flow through it, powering whatever is on the way."]),
                    snapshot: true),
        EvalSubject(id: "soap", domain: "chemistry", language: .english, question: "How does soap work on grease?",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["water"], ["grease", "oil"], ["micelle", "tail"]],
                    content: .diagram(title: "how soap lifts grease", nodes: ["soap molecule", "tails grab grease", "micelle forms", "water rinses it"], cycle: false, beats: [
                        "A soap molecule has a head that likes water and a tail that likes grease.",
                        "The tails dig into the grease.",
                        "Many molecules surround the grease in a little ball called a micelle.",
                        "Water grabs the heads and rinses the whole ball away."])),
        EvalSubject(id: "rust", domain: "chemistry", language: .hinglish, question: "Jung kaise banta hai?",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["loha", "iron"], ["oxygen"], ["paani", "nami", "water"]],
                    content: .diagram(title: "jung kaise banta hai", nodes: ["loha", "nami", "oxygen", "jung"], cycle: false, beats: [
                        "Jung ki kahani loha se shuru hoti hai, jo hawa mein khula pada hai.",
                        "Paani ki nami reaction shuru karne mein madad karti hai.",
                        "Hawa ki oxygen loha ke saath judti hai.",
                        "Isse iron oxide banta hai, jise hum jung kehte hain."])),
        EvalSubject(id: "salt-dissolving", domain: "chemistry", language: .english, question: "Show me how salt dissolves in water.",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["ion"], ["sodium"], ["water"]],
                    content: .diagram(title: "salt dissolving", nodes: ["salt crystal", "water molecules", "ions pulled away", "spread evenly"], cycle: false, beats: [
                        "Salt is a crystal of sodium and chloride ions packed tightly together.",
                        "Water molecules crowd around the crystal's surface.",
                        "Their charged ends tug ions loose, one by one.",
                        "The ions spread evenly through the water, so the salt seems to vanish."]),
                    unusableReplies: 2),
    ]

    // MARK: Earth science

    static let earth: [EvalSubject] = [
        EvalSubject(id: "earthquake", domain: "earth science", language: .english, question: "How does an earthquake happen?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["plate"], ["fault"], ["wave", "seismic"]],
                    content: .model(title: "why the ground shakes", parts: [
                        part("left", "plate A", "box", "#B5651D"), part("right", "plate B", "box", "#C9A227"),
                        part("fault", "fault line", "box", "#4A4A5A"), part("focus", "focus", "sphere", "#E5533D"),
                        part("waves", "seismic waves", "torus", "#F2C46D")], flow: false, beats: [
                        "The ground is made of huge plates of rock that slowly move.",
                        "Where two plates meet, they grind against each other along a fault.",
                        "Friction locks them, so strain builds up for years.",
                        "Suddenly the rock slips at a point called the focus.",
                        "The released energy travels out as seismic waves, and that shaking is the earthquake."])),
        EvalSubject(id: "rain", domain: "earth science", language: .hindi, question: "बारिश कैसे होती है?",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["भाप"], ["बादल"], ["बूँद", "बूंद"]],
                    content: .diagram(title: "बारिश का चक्र", nodes: ["समुद्र", "भाप", "बादल", "बारिश"], cycle: true, beats: [
                        "बारिश की कहानी समुद्र से शुरू होती है, यह पानी का एक चक्र है।",
                        "सूरज की गर्मी से समुद्र का पानी भाप बनकर ऊपर उठता है।",
                        "ऊपर ठंड में भाप छोटी बूँदों में बदलकर बादल बनाती है।",
                        "बूँदें आपस में मिलकर भारी हो जाती हैं और बारिश बनकर गिरती हैं।"]),
                    snapshot: true),
        EvalSubject(id: "mountains", domain: "earth science", language: .english, question: "How are mountains formed?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["plate"], ["fold"], ["million"]],
                    content: .model(title: "how mountains rise", parts: [
                        part("left", "left plate", "box", "#B5651D"), part("right", "right plate", "box", "#C9A227"),
                        part("fold", "folded rock", "cone", "#9CCB86"), part("peak", "peak", "cone", "#F4F1EA"),
                        part("root", "mountain root", "sphere", "#7A5C3E")], flow: false, beats: [
                        "Most big mountain ranges form where two plates of the Earth's crust push together.",
                        "As the plates collide, neither can sink easily.",
                        "The rock between them crumples and folds upward.",
                        "Over millions of years the folds rise into high peaks.",
                        "Deep below, a thick root of crust holds the range up."]),
                    unusableReplies: 1),
        EvalSubject(id: "river-delta", domain: "earth science", language: .english, question: "How does a river delta form?",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["silt", "sediment"], ["sea"], ["channel"]],
                    content: .diagram(title: "a river delta", nodes: ["river carries silt", "slows at the sea", "silt settles", "new land builds", "channels split"], cycle: false, beats: [
                        "A river carries tiny bits of soil called silt.",
                        "Where it meets the sea, the water slows down.",
                        "Slow water can't carry the silt, so it settles.",
                        "Layer by layer, the silt builds new land.",
                        "The river splits into channels across it, making a fan shaped delta."])),
    ]

    // MARK: Astronomy

    static let astronomy: [EvalSubject] = [
        EvalSubject(id: "solar-eclipse", domain: "astronomy", language: .english, question: "How does a solar eclipse happen?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["moon"], ["shadow"], ["sun"]],
                    content: .model(title: "a solar eclipse", parts: [
                        part("sun", "sun", "sphere", "#F2C46D"), part("moon", "moon", "sphere", "#B8B8B8"),
                        part("earth", "earth", "sphere", "#3A7BD5"), part("shadow", "moon's shadow", "cone", "#4A4A5A")], flow: true, beats: [
                        "A solar eclipse happens when the Moon blocks the Sun's light.",
                        "The Moon orbits the Earth about once a month.",
                        "Sometimes it passes exactly between the Sun and the Earth.",
                        "Then the Moon's shadow falls on a small part of the Earth, and there the day goes dark."]),
                    snapshot: true),
        EvalSubject(id: "moon-phases", domain: "astronomy", language: .hinglish, question: "Chand ke phases kaise bante hain?",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["suraj", "sun"], ["roshni", "light"], ["29", "mahina", "month"]],
                    content: .diagram(title: "chand ke phases", nodes: ["naya chand", "badhta chand", "poora chand", "ghatta chand"], cycle: true, beats: [
                        "Naye chand ke din chand ka roshan hissa humse door hota hai, kyunki chand suraj ki roshni reflect karta hai.",
                        "Jaise chand Prithvi ke chaaron taraf ghoomta hai, humein uska roshan hissa badhta dikhta hai.",
                        "Jab chand Prithvi ke doosri taraf hota hai, poora roshan hissa dikhta hai aur poora chand hota hai.",
                        "Phir roshan hissa ghatta jaata hai, aur lagbhag 29 din mein chakra poora hota hai."])),
        EvalSubject(id: "seasons", domain: "astronomy", language: .english, question: "How do the seasons work?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["tilt"], ["axis"], ["summer"]],
                    content: .model(title: "why we have seasons", parts: [
                        part("sun", "sun", "sphere", "#F2C46D"), part("earth", "earth", "sphere", "#3A7BD5"),
                        part("axis", "tilted axis", "cylinder", "#E5533D"), part("orbit", "orbit", "torus", "#B8C4D6"),
                        part("rays", "direct sunlight", "cone", "#F6D365")], flow: false, beats: [
                        "Seasons happen because the Earth is tilted, not because it gets closer to the Sun.",
                        "The Earth circles the Sun once a year.",
                        "Its axis leans about 23 degrees and keeps pointing the same way.",
                        "So for half of the orbit, the northern half leans toward the Sun.",
                        "Sunlight hits that half more directly and for longer days, which makes summer there."])),
        EvalSubject(id: "star-formation", domain: "astronomy", language: .english, question: "How does a star form?",
                    allowed: ["diagram2d", "model3d", "timeline"], keyTerms: [["gravity"], ["hydrogen", "fusion"], ["protostar", "cloud"]],
                    content: .diagram(title: "how a star is born", nodes: ["gas cloud", "collapse", "protostar", "fusion starts"], cycle: false, beats: [
                        "Stars are born in huge, cold clouds of gas and dust.",
                        "Gravity pulls part of a cloud inward, and it collapses.",
                        "The centre heats up into a glowing ball called a protostar.",
                        "When the core is hot enough, hydrogen fuses into helium and the star shines."])),
    ]

    // MARK: Mathematics

    static let maths: [EvalSubject] = [
        EvalSubject(id: "linear-3x", domain: "mathematics", language: .english, question: "Show me how to solve 3x + 5 = 20.",
                    allowed: ["math"], keyTerms: [["5"], ["divide"], ["both sides"]],
                    content: .math(title: "solving 3x + 5 = 20", steps: [
                        ("3x + 5 = 20", "start"), ("3x = 20 − 5", "take 5 from both sides"), ("3x = 15", "subtract"),
                        ("x = 15 ÷ 3", "divide both sides by 3"), ("x = 5", "check: 3·5 + 5 = 20")], beats: [
                        "We want the x that makes three x plus five equal twenty.",
                        "Take five away from both sides so the balance stays fair.",
                        "That leaves three x equals fifteen.",
                        "Now divide both sides by three.",
                        "So x is 5. Three fives and five make twenty, so it checks out."])),
        EvalSubject(id: "quadratic", domain: "mathematics", language: .hindi, question: "समीकरण x² − 5x + 6 = 0 कैसे हल होता है, दिखाओ",
                    allowed: ["math"], keyTerms: [["गुणनखंड", "गुणा"], ["शून्य"], ["2", "दो"], ["3", "तीन"]],
                    content: .math(title: "x² − 5x + 6 = 0 का हल", steps: [
                        ("x² − 5x + 6 = 0", "शुरुआत"), ("(x − 2)(x − 3) = 0", "गुणनखंड"),
                        ("x − 2 = 0 या x − 3 = 0", "एक गुणनखंड शून्य"), ("x = 2 या x = 3", "हल")], beats: [
                        "हमें x के वे मान चाहिए जिनसे यह समीकरण शून्य हो जाए।",
                        "ऐसे दो नंबर ढूँढो जिनका गुणा छह और जोड़ पाँच हो: दो और तीन, तो गुणनखंड ये बनते हैं।",
                        "दो चीज़ों का गुणा शून्य तभी होता है जब उनमें से एक शून्य हो।",
                        "इसलिए x दो है या तीन। दोनों को रखकर देखो, समीकरण सही बैठता है।"]),
                    snapshot: true),
        EvalSubject(id: "pythagoras", domain: "mathematics", language: .english, question: "Show me how the Pythagorean theorem is proved.",
                    allowed: ["math", "diagram2d"], keyTerms: [["square"], ["triangle"], ["area"]],
                    content: .math(title: "proving a² + b² = c²", steps: [
                        ("a² + b² = c²", "the claim"), ("(a + b)² = c² + 4 · ab⁄2", "big square = tilted square + 4 triangles"),
                        ("a² + 2ab + b² = c² + 2ab", "expand both sides"), ("a² + b² = c²", "take 2ab from both sides")], beats: [
                        "The theorem says the squares on the two short sides add up to the square on the long side.",
                        "Put four copies of the triangle inside a big square of side a plus b, leaving a tilted square of side c in the middle.",
                        "Work out the big square's area two ways and set them equal.",
                        "Take two a b from both sides and you're left with a squared plus b squared equals c squared."])),
        EvalSubject(id: "compound-interest", domain: "mathematics", language: .english, question: "Show me how compound interest grows.",
                    allowed: ["chart", "math"], keyTerms: [["interest"], ["year"], ["double"]],
                    content: .chart(title: "compound interest at 8%", kind: "line", categories: ["year 0", "year 5", "year 10", "year 15", "year 20"],
                                    series: [("₹ at 8% a year", [10000, 14693, 21589, 31722, 46610])], xLabel: "years", yLabel: "rupees", beats: [
                        ("This chart follows ten thousand rupees growing at eight percent a year, as an example.", nil),
                        ("Each year's interest is added to the money, so the next year earns interest on it too.", 1),
                        ("In ten years it more than doubles.", 2),
                        ("By twenty years it's over forty six thousand, because the growth keeps speeding up.", 4)])),
    ]

    // MARK: Computing and code

    static let computing: [EvalSubject] = [
        EvalSubject(id: "bubble-sort", domain: "computing", language: .english, question: "How does bubble sort work?",
                    allowed: ["code", "diagram2d"], keyTerms: [["swap"], ["pass"], ["neighbour", "next to", "pair"]],
                    content: .code(title: "bubble sort", language: "python", lines: [
                        "def bubble_sort(items):",
                        "    for end in range(len(items) - 1, 0, -1):",
                        "        for i in range(end):",
                        "            if items[i] > items[i + 1]:",
                        "                items[i], items[i + 1] = items[i + 1], items[i]",
                        "    return items"], steps: [
                        (2, "each pass stops one place earlier"), (3, "walk through neighbouring pairs"), (4, "compare a pair"),
                        (5, "swap if out of order"), (6, "sorted")], beats: [
                        "Bubble sort orders a list by repeatedly swapping neighbours that are in the wrong order.",
                        "Each pass walks through the list from the start.",
                        "It compares each item with the one next to it.",
                        "If the left one is bigger, the two swap, so big items bubble toward the end.",
                        "After enough passes nothing needs swapping, and the list is sorted."]),
                    snapshot: true),
        EvalSubject(id: "recursion", domain: "computing", language: .english, question: "How does recursion work?",
                    allowed: ["code", "diagram2d"], keyTerms: [["base case"], ["itself", "calls"], ["six", "6"]],
                    content: .code(title: "recursion, one call at a time", language: "python", lines: [
                        "def factorial(n):",
                        "    if n == 1:",
                        "        return 1",
                        "    return n * factorial(n - 1)",
                        "",
                        "factorial(3)"], steps: [
                        (6, "call with 3"), (4, "3 waits for factorial(2)"), (4, "2 waits for factorial(1)"),
                        (3, "base case returns 1"), (4, "answers multiply back: 2, then 6")], beats: [
                        "Recursion is a function that solves a problem by calling itself on a smaller version.",
                        "Factorial of three asks for factorial of two first.",
                        "That in turn asks for factorial of one.",
                        "One is the base case, so it answers straight away and the calls stop.",
                        "The answers flow back up: two times one, then three times two, giving six."])),
        EvalSubject(id: "internet", domain: "computing", language: .hinglish, question: "Internet kaise kaam karta hai?",
                    allowed: ["diagram2d", "model3d"], keyTerms: [["packet"], ["router"], ["server"]],
                    content: .diagram(title: "internet ka safar", nodes: ["aapka phone", "router", "internet provider", "server"], cycle: false, beats: [
                        "Internet aapke phone se shuru hota hai, jo duniya bhar ke computers ke network se juda hai.",
                        "Phone data ko chhote packets mein todkar Wi-Fi router ko bhejta hai.",
                        "Router packets ko aapke internet provider tak bhejta hai.",
                        "Wahan se packets website ke server tak pahunchte hain, aur jawab isi raaste wapas aata hai."])),
        EvalSubject(id: "cpu", domain: "computing", language: .english, question: "How does a CPU work?",
                    allowed: ["diagram2d", "model3d", "code"], keyTerms: [["fetch"], ["decode"], ["execute"], ["instruction"]],
                    content: .diagram(title: "the cpu's loop", nodes: ["fetch", "decode", "execute", "store"], cycle: true, beats: [
                        "A CPU runs programs in a loop, and each turn starts by fetching an instruction from memory.",
                        "It decodes the instruction to work out what to do.",
                        "It executes it, for example adding two numbers.",
                        "It stores the result, then goes back for the next instruction, billions of times a second."]),
                    unusableReplies: 2),
    ]

    // MARK: Data and charts

    static let data: [EvalSubject] = [
        EvalSubject(id: "india-population", domain: "data", language: .english, question: "Visualize how India's population grew since 1951.",
                    allowed: ["chart", "timeline"], keyTerms: [["census"], ["crore"], ["1951"]],
                    content: .chart(title: "india's population by census", kind: "line", categories: ["1951", "1971", "1991", "2011"],
                                    series: [("crore people", [36.1, 54.8, 84.6, 121.1])], xLabel: "census year", yLabel: "crore", beats: [
                        ("This chart shows India's census population in crores.", nil),
                        ("In 1951 it was about thirty six crore.", 0),
                        ("By 1991 it had more than doubled, to about eighty five crore.", 2),
                        ("The 2011 census counted about one hundred and twenty one crore people.", 3)]),
                    snapshot: true),
        EvalSubject(id: "delhi-temperature", domain: "data", language: .hindi, question: "ग्राफ में दिखाओ कैसे दिल्ली का तापमान साल भर बदलता है",
                    allowed: ["chart"], keyTerms: [["तापमान"], ["मई"], ["डिग्री"]],
                    content: .chart(title: "दिल्ली का तापमान", kind: "line", categories: ["जनवरी", "मार्च", "मई", "जुलाई", "सितंबर", "नवंबर"],
                                    series: [("°C", [21, 29, 40, 35, 34, 27])], xLabel: "महीना", yLabel: "°C", beats: [
                        ("यह दिल्ली के औसत अधिकतम तापमान का एक मोटा अंदाज़ा है, डिग्री सेल्सियस में।", nil),
                        ("जनवरी में दिन ठंडे होते हैं, लगभग इक्कीस डिग्री।", 0),
                        ("मई सबसे गर्म है, लगभग चालीस डिग्री।", 2),
                        ("मानसून के बाद तापमान फिर धीरे धीरे गिरता है।", 5)])),
        EvalSubject(id: "phone-storage", domain: "data", language: .english, question: "Show me how my phone storage is split up as a chart.",
                    allowed: ["chart"], keyTerms: [["photo"], ["storage"], ["slice", "share", "%", "third"]],
                    content: .chart(title: "where phone storage goes", kind: "pie", categories: ["photos", "apps", "videos", "system", "other"],
                                    series: [("percent", [35, 25, 20, 12, 8])], xLabel: "", yLabel: "%", beats: [
                        ("Here's an example of how a phone's storage might be split up.", nil),
                        ("Photos take the biggest slice, about a third.", 0),
                        ("Apps and videos come next.", 1),
                        ("The system and everything else take the rest.", 3)])),
        EvalSubject(id: "monsoon-rain", domain: "data", language: .english, question: "Show me how rainfall changes through the monsoon months.",
                    allowed: ["chart"], keyTerms: [["july"], ["monsoon"], ["millimetre", "mm"]],
                    content: .chart(title: "monsoon rain by month", kind: "bar", categories: ["June", "July", "August", "September"],
                                    series: [("mm", [165, 280, 255, 168])], xLabel: "month", yLabel: "mm", beats: [
                        ("Here's India's normal monsoon rainfall, month by month, in millimetres.", nil),
                        ("It starts in June as the monsoon winds arrive.", 0),
                        ("July is the wettest month.", 1),
                        ("Rain eases through August and September as the monsoon withdraws.", 3)])),
    ]

    // MARK: History and timelines

    static let history: [EvalSubject] = [
        EvalSubject(id: "history-of-flight", domain: "history", language: .english, question: "Show me how flight developed, as a timeline.",
                    allowed: ["timeline"], keyTerms: [["1903", "wright"], ["balloon"], ["moon", "1969"]],
                    content: .timeline(title: "how we learned to fly", events: [
                        ("1783", "Hot air balloon", "The first people float above Paris."),
                        ("1903", "Wright Flyer", "The first powered, controlled aeroplane flight."),
                        ("1927", "Across the Atlantic", "A solo non-stop flight from New York to Paris."),
                        ("1947", "Faster than sound", "A rocket plane breaks the sound barrier."),
                        ("1969", "To the Moon", "Apollo 11 lands people on the Moon.")], beats: [
                        "In 1783, a hot air balloon carried people into the sky for the first time.",
                        "In 1903, the Wright brothers made the first powered, controlled aeroplane flight.",
                        "By 1927, a pilot could fly alone across the Atlantic without stopping.",
                        "In 1947, a rocket plane flew faster than sound.",
                        "And in 1969, Apollo 11 landed people on the Moon."])),
        EvalSubject(id: "independence", domain: "history", language: .hinglish, question: "Dikhao kaise India ko azaadi mili, timeline mein",
                    allowed: ["timeline"], keyTerms: [["1947"], ["gandhi"], ["andolan", "satyagraha"]],
                    content: .timeline(title: "azaadi ka safar", events: [
                        ("1857", "Pehla vidroh", "Angrezi raaj ke khilaaf bada vidroh."),
                        ("1885", "Congress bani", "Indian National Congress ki shuruaat."),
                        ("1920", "Asahyog Andolan", "Gandhi ji ka pehla bada desh vyapi andolan."),
                        ("1930", "Dandi March", "Namak satyagraha."),
                        ("1942", "Bharat Chhodo", "Quit India Andolan."),
                        ("1947", "Azaadi", "15 August ko Bharat azaad hua.")], beats: [
                        "1857 mein pehla bada vidroh hua, jise pehla swatantrata sangram bhi kehte hain.",
                        "1885 mein Indian National Congress bani.",
                        "1920 mein Gandhi ji ne Asahyog Andolan shuru kiya.",
                        "1930 mein Dandi March se namak satyagraha hua.",
                        "1942 mein Bharat Chhodo Andolan shuru hua.",
                        "Aur 15 August 1947 ko Bharat azaad hua."]),
                    snapshot: true),
        EvalSubject(id: "printing-press", domain: "history", language: .english, question: "Show me how the printing press changed the world.",
                    allowed: ["timeline", "diagram2d"], keyTerms: [["gutenberg"], ["book"], ["newspaper"]],
                    content: .timeline(title: "the printing press", events: [
                        ("c. 1440", "Gutenberg's press", "Movable metal type in Mainz."),
                        ("c. 1455", "The Gutenberg Bible", "One of the first big printed books."),
                        ("by 1500", "Presses across Europe", "Books become far cheaper."),
                        ("1517", "Ideas spread fast", "Printed pamphlets carry arguments across Europe."),
                        ("1605", "Newspapers", "One of the first printed newspapers appears.")], beats: [
                        "Around 1440, Gutenberg built a press with movable metal type.",
                        "His Bible was one of the first big books printed this way.",
                        "By 1500, presses had spread across Europe and books became far cheaper.",
                        "Printed pamphlets let new ideas spread in weeks instead of years.",
                        "And by the 1600s, the first printed newspapers appeared."])),
        EvalSubject(id: "internet-history", domain: "history", language: .english, question: "Visualize the history of the internet.",
                    allowed: ["timeline"], keyTerms: [["arpanet"], ["web"], ["1969"]],
                    content: .timeline(title: "the internet, step by step", events: [
                        ("1969", "ARPANET", "The first message between two university computers."),
                        ("1983", "TCP/IP", "Networks agree on one common language."),
                        ("1991", "The World Wide Web", "Linked pages open to the public."),
                        ("1998", "Search grows up", "Finding pages becomes easy."),
                        ("2007", "The web in your pocket", "Smartphones put the internet everywhere.")], beats: [
                        "In 1969, ARPANET sent the first message between two university computers.",
                        "In 1983, networks switched to one common language, TCP/IP.",
                        "In 1991, the World Wide Web opened linked pages to everyone.",
                        "In the late nineties, search engines made pages easy to find.",
                        "From 2007, smartphones put the internet in everyone's pocket."])),
    ]

    // MARK: Everyday devices

    static let devices: [EvalSubject] = [
        EvalSubject(id: "refrigerator", domain: "devices", language: .english, question: "How does a refrigerator keep food cold?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["heat"], ["compressor"], ["refrigerant"]],
                    content: .model(title: "how a fridge moves heat", parts: [
                        part("cabinet", "cabinet", "box", "#F4F1EA"), part("evaporator", "evaporator coils", "box", "#7FB3D5"),
                        part("compressor", "compressor", "sphere", "#4A4A5A"), part("condenser", "condenser coils", "box", "#E5533D")], flow: true, beats: [
                        "A fridge doesn't make cold; it moves heat out of the box.",
                        "Inside, a liquid called refrigerant boils in the evaporator coils and soaks up heat from the food.",
                        "The compressor squeezes that vapour, which makes it hot.",
                        "In the condenser coils at the back, the heat escapes into the room and the refrigerant turns liquid again."]),
                    snapshot: true),
        EvalSubject(id: "microwave", domain: "devices", language: .hindi, question: "माइक्रोवेव कैसे काम करता है?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["तरंग"], ["पानी"], ["गर्म"]],
                    content: .model(title: "माइक्रोवेव के अंदर", parts: [
                        part("oven", "ओवन", "box", "#D8CFC0"), part("magnetron", "मैग्नेट्रॉन", "box", "#E5533D"),
                        part("waves", "तरंगें", "torus", "#F2C46D"), part("plate", "घूमती प्लेट", "cylinder", "#F4F1EA"),
                        part("food", "खाना", "sphere", "#9CCB86")], flow: false, beats: [
                        "माइक्रोवेव ओवन खाने को तरंगों से गर्म करता है।",
                        "मैग्नेट्रॉन नाम का पुर्ज़ा माइक्रोवेव तरंगें बनाता है।",
                        "ये तरंगें धातु की दीवारों से टकराकर पूरे डिब्बे में फैलती हैं।",
                        "घूमती प्लेट खाने को हर तरफ़ से तरंगों में लाती है।",
                        "तरंगें खाने के पानी के अणुओं को हिलाती हैं, और उसी हलचल से गर्मी बनती है।"])),
        EvalSubject(id: "ceiling-fan", domain: "devices", language: .english, question: "How does a ceiling fan work?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["motor"], ["blade"], ["air"]],
                    content: .model(title: "inside a ceiling fan", parts: [
                        part("motor", "motor", "cylinder", "#9AA5B1"), part("rod", "down rod", "cylinder", "#4A4A5A"),
                        part("capacitor", "capacitor", "capsule", "#3A7BD5"), part("blades", "blades", "box", "#C9A227")], flow: false, beats: [
                        "A ceiling fan is built around an electric motor.",
                        "It hangs from the ceiling on a down rod.",
                        "A capacitor gives the motor the push it needs to start turning.",
                        "The spinning motor turns angled blades, which push air down and make a breeze."])),
        EvalSubject(id: "touchscreen", domain: "devices", language: .english, question: "How does a touchscreen work?",
                    allowed: ["model3d", "diagram2d"], keyTerms: [["grid", "electrode"], ["finger"], ["charge", "electric"]],
                    content: .model(title: "layers of a touchscreen", parts: [
                        part("display", "display", "box", "#3A7BD5"), part("grid", "sensor grid", "box", "#F2C46D"),
                        part("glass", "glass", "box", "#D6EAF8"), part("finger", "finger", "capsule", "#F0A3B5"),
                        part("chip", "controller chip", "box", "#4A4A5A")], flow: false, beats: [
                        "A phone's touchscreen is a display with a touch sensor on top.",
                        "Just above the display is a fine grid of transparent electrodes.",
                        "A sheet of glass protects the grid.",
                        "Your finger conducts electricity, so it changes the charge on the grid where you touch.",
                        "A controller chip measures that change and works out exactly where your finger is."])),
    ]

    // MARK: "Explain this" with ink

    static let inked: [EvalSubject] = [
        EvalSubject(id: "pressure-cooker", domain: "devices", language: .english, question: "Explain this.", hasInk: true,
                    inkedThing: "a pressure cooker in a photo", allowed: ["model3d", "diagram2d"], keyTerms: [["steam"], ["pressure"], ["hundred", "100"]],
                    content: .model(title: "a pressure cooker", parts: [
                        part("pot", "pot", "cylinder", "#9AA5B1"), part("gasket", "rubber gasket", "torus", "#E5533D"),
                        part("lid", "locked lid", "cylinder", "#C9CED6"), part("weight", "whistle weight", "cone", "#4A4A5A")], flow: true, beats: [
                        "This is a pressure cooker: a pot that traps its own steam.",
                        "A rubber gasket seals the gap so steam can't escape.",
                        "The lid locks on, and trapped steam raises the pressure inside.",
                        "When the pressure gets too high, steam lifts the weight on top and whistles out.",
                        "That high pressure lets water get hotter than a hundred degrees, so food cooks faster."])),
        EvalSubject(id: "solar-panel", domain: "machines", language: .hinglish, question: "Isko samjhao", hasInk: true,
                    inkedThing: "a solar panel on a roof", allowed: ["model3d", "diagram2d"], keyTerms: [["bijli", "electricity"], ["silicon", "cell"], ["inverter"]],
                    content: .model(title: "solar panel kaise chalta hai", parts: [
                        part("panel", "panel", "box", "#2E4A7D"), part("sun", "suraj", "sphere", "#F2C46D"),
                        part("cells", "silicon cells", "box", "#5B8FD6"), part("wire", "taar", "capsule", "#E5533D"),
                        part("inverter", "inverter", "box", "#9AA5B1")], flow: true, beats: [
                        "Yeh solar panel hai, jo dhoop se seedhe bijli banata hai.",
                        "Suraj ki roshni panel par padti hai.",
                        "Panel ke silicon cells roshni se electrons ko dhakel kar current banate hain.",
                        "Yeh current taaron se bahar nikalta hai.",
                        "Inverter use ghar mein istemaal hone wali AC bijli mein badalta hai."])),
        EvalSubject(id: "water-filter", domain: "chemistry", language: .marathi, question: "हे समजावून सांग", hasInk: true,
                    inkedThing: "a household water filter", allowed: ["diagram2d", "model3d"], keyTerms: [["पाणी"], ["कार्बन"], ["स्वच्छ"]],
                    content: .diagram(title: "पाण्याचा फिल्टर", nodes: ["गढूळ पाणी", "गाळणी", "कार्बन", "स्वच्छ पाणी"], cycle: false, beats: [
                        "गढूळ पाणी आधी फिल्टरच्या वरच्या भागात येतं.",
                        "गाळणी माती आणि कचरा अडवते.",
                        "कार्बनचा थर वास आणि काही रसायनं शोषून घेतो.",
                        "शेवटी स्वच्छ पाणी खाली जमा होतं."])),
        EvalSubject(id: "hard-disk", domain: "computing", language: .hindi, question: "इसके अंदर क्या होता है?", hasInk: true,
                    inkedThing: "a hard disk drive with its cover off", allowed: ["model3d", "diagram2d"], keyTerms: [["डिस्क"], ["चुंबक"], ["हेड"]],
                    content: .model(title: "हार्ड डिस्क के अंदर", parts: [
                        part("case", "डिब्बा", "box", "#9AA5B1"), part("platter", "घूमती डिस्क", "cylinder", "#D6EAF8"),
                        part("motor", "मोटर", "cylinder", "#4A4A5A"), part("arm", "आर्म", "box", "#C9A227"),
                        part("head", "हेड", "sphere", "#E5533D")], flow: false, beats: [
                        "यह हार्ड डिस्क है, जो डेटा को चुंबकीय रूप में सहेजती है।",
                        "अंदर चमकदार डिस्क होती है जिस पर डेटा लिखा जाता है।",
                        "एक मोटर इस डिस्क को हज़ारों चक्कर प्रति मिनट घुमाती है।",
                        "एक आर्म डिस्क के ऊपर आगे पीछे चलती है।",
                        "आर्म के सिरे पर हेड बहुत छोटे चुंबकीय हिस्सों को पढ़ता और लिखता है।"])),
    ]

    // MARK: Controls: these stay with the voice answer

    static let controls: [EvalControl] = [
        EvalControl(question: "How do I export this as a PDF?"),
        EvalControl(question: "What does this error mean?"),
        EvalControl(question: "How did the meeting go?"),
        EvalControl(question: "How does this look?"),
        EvalControl(question: "Where is the settings button?"),
        EvalControl(question: "How to change my wallpaper?"),
        EvalControl(question: "Explain this."),
        EvalControl(question: "How does this function work?"),
        EvalControl(question: "Yeh button kaise kaam karta hai?"),
        EvalControl(question: "What time is it in London?"),
        EvalControl(question: "How much does a refrigerator cost?"),
        EvalControl(question: "Explain this error message.", hasInk: true),
    ]
}
