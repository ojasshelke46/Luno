// Writes demo/fixtures/lecture.pdf: a three page lecture on CPU scheduling.
// Run: swift demo/tools/make_lecture.swift <output.pdf>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "demo/fixtures/lecture.pdf")
let page = CGRect(x: 0, y: 0, width: 612, height: 792)
let margin: CGFloat = 64
var box = page
guard let context = CGContext(output as CFURL, mediaBox: &box, nil) else { fatalError("no PDF context") }

func style(_ size: CGFloat, _ weight: NSFont.Weight = .regular, color: NSColor = .black, spacing: CGFloat = 4) -> [NSAttributedString.Key: Any] {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = spacing
    paragraph.paragraphSpacing = 10
    return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph]
}

enum Block { case title(String, String), heading(String), body(String), keyIdea(String), bullet([String]) }

let pages: [[Block]] = [
    [
        .title("CPU Scheduling: Round Robin and Priority Scheduling", "CS 204 · Operating Systems · Lecture 9"),
        .heading("1. Why the CPU needs a scheduler"),
        .body("A modern operating system keeps many processes ready to run, but a single CPU core can execute only one of them at any instant. The short-term scheduler decides which ready process runs next and for how long. Its choices shape how responsive the system feels, how much work it finishes per second, and whether any process waits forever."),
        .heading("2. What we measure"),
        .bullet(["Turnaround time: from arrival to completion.", "Waiting time: total time spent in the ready queue.", "Response time: from arrival to the first time the process runs.", "Throughput: processes completed per unit of time."]),
        .body("No single policy wins on every measure. First-come, first-served is simple but lets one long job hold up many short ones (the convoy effect). Today we study two policies that trade these measures in different ways."),
    ],
    [
        .heading("3. Round Robin"),
        .body("Round Robin gives every ready process a fixed slice of CPU time, called the time quantum, in turn. When a process uses up its quantum it is preempted and moved to the back of the ready queue; when it blocks or finishes earlier, the next process starts at once."),
        .keyIdea("Key idea: the time quantum decides everything in Round Robin. A quantum that is too large turns it into first-come, first-served; one that is too small spends most of the CPU on context switches. A good quantum is a little longer than a typical CPU burst, so most bursts finish within one slice."),
        .heading("Worked example"),
        .body("Three processes arrive at time 0 with bursts of 24, 3 and 3 ms. With a 4 ms quantum, P1 runs 0 to 4, P2 runs 4 to 7, P3 runs 7 to 10, and P1 then runs to 30. The average waiting time is (6 + 4 + 7) / 3 = 5.67 ms, far better than the 17 ms first-come, first-served gives if P1 goes first."),
    ],
    [
        .heading("4. Priority Scheduling"),
        .body("Priority scheduling runs the ready process with the highest priority, which may come from the process's importance, its memory needs or how long it has waited. It can be preemptive, where a newly arrived higher priority process takes the CPU at once, or non-preemptive, where it waits for the current burst to end."),
        .heading("5. Starvation and aging"),
        .body("A steady stream of high priority work can keep a low priority process waiting indefinitely. Aging fixes this: the longer a process waits, the higher its priority grows, so every process eventually runs."),
        .heading("6. Summary"),
        .bullet(["Round Robin is fair and responsive; its quantum sets the trade-off.", "Priority scheduling serves important work first but needs aging to avoid starvation.", "Real systems combine both: priority levels, with Round Robin inside each level."]),
    ],
]

for (index, blocks) in pages.enumerated() {
    context.beginPDFPage(nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    var y = page.height - margin
    let width = page.width - margin * 2
    func draw(_ text: NSAttributedString, inset: CGFloat = 0) -> CGRect {
        let size = text.boundingRect(with: CGSize(width: width - inset * 2, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        let rect = CGRect(x: margin + inset, y: y - ceil(size.height), width: width - inset * 2, height: ceil(size.height))
        text.draw(with: rect, options: [.usesLineFragmentOrigin])
        y = rect.minY - 14
        return rect
    }
    for block in blocks {
        switch block {
        case .title(let title, let subtitle):
            _ = draw(NSAttributedString(string: title, attributes: style(24, .bold)))
            _ = draw(NSAttributedString(string: subtitle, attributes: style(12, .regular, color: .darkGray)))
            y -= 10
        case .heading(let text):
            y -= 6
            _ = draw(NSAttributedString(string: text, attributes: style(16, .semibold)))
        case .body(let text):
            _ = draw(NSAttributedString(string: text, attributes: style(12)))
        case .bullet(let items):
            _ = draw(NSAttributedString(string: items.map { "•  " + $0 }.joined(separator: "\n"), attributes: style(12)), inset: 8)
        case .keyIdea(let text):
            y -= 8
            let attributed = NSAttributedString(string: text, attributes: style(12.5, .medium))
            let size = attributed.boundingRect(with: CGSize(width: width - 36, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
            let frame = CGRect(x: margin, y: y - size.height - 24, width: width, height: size.height + 24)
            NSColor(calibratedRed: 1, green: 0.96, blue: 0.82, alpha: 1).setFill()
            NSBezierPath(rect: frame).fill()
            NSColor.black.setFill()
            NSBezierPath(rect: CGRect(x: frame.minX, y: frame.minY, width: 4, height: frame.height)).fill()
            attributed.draw(with: CGRect(x: frame.minX + 18, y: frame.minY + 12, width: width - 36, height: size.height), options: [.usesLineFragmentOrigin])
            y = frame.minY - 18
        }
    }
    let footer = NSAttributedString(string: "CS 204 · Lecture 9 · page \(index + 1) of \(pages.count)", attributes: style(9, color: .gray))
    footer.draw(at: CGPoint(x: margin, y: 36))
    NSGraphicsContext.restoreGraphicsState()
    context.endPDFPage()
}
context.closePDF()
print("wrote \(output.path)")
