//
//  ChartRenderer.swift
//  Luno
//
//  Bar, line and pie charts as PNG (Swift Charts through ImageRenderer), for
//  chart files and for charts inside PDFs, Word files and decks.
//

import AppKit
import Charts
import SwiftUI

@MainActor
enum ChartRenderer {
    static let palette: [Color] = [LunoDS.Colors.lunoYellow, LunoDS.Colors.browserPurple, LunoDS.Colors.researchGreen,
                                   LunoDS.Colors.writerPink, LunoDS.Colors.coderCyan, LunoDS.Colors.workflowOrange]

    /// A chart from the document's own chart, else the first numeric column of its table.
    static func chart(for document: LunoDocument) -> LunoDocument.Chart? {
        if let chart = document.chart, !chart.labels.isEmpty, !chart.series.isEmpty { return chart }
        let table = document.primaryTable.normalised
        guard table.columns.count >= 2 else { return nil }
        for column in 1..<table.columns.count {
            let values = table.rows.map { Double($0[column].replacingOccurrences(of: ",", with: "").filter { $0.isNumber || $0 == "." || $0 == "-" }) }
            if !values.isEmpty, values.allSatisfy({ $0 != nil }) {
                return .init(kind: .bar, title: document.title, labels: table.rows.map { $0[0] },
                             series: [.init(name: table.columns[column], values: values.compactMap { $0 })])
            }
        }
        return nil
    }

    static func png(_ chart: LunoDocument.Chart, size: CGSize = CGSize(width: 960, height: 560)) -> Data? {
        let renderer = ImageRenderer(content: ChartCanvas(chart: chart).frame(width: size.width, height: size.height))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}

private struct ChartCanvas: View {
    let chart: LunoDocument.Chart

    private struct Point: Identifiable {
        let id: Int
        let label: String
        let series: String
        let value: Double
    }

    private var points: [Point] {
        var result: [Point] = []
        for series in chart.series {
            for (index, label) in chart.labels.enumerated() where index < series.values.count {
                result.append(Point(id: result.count, label: label, series: series.name, value: series.values[index]))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title = chart.title {
                Text(title).font(LunoDS.headingFont(size: 30)).foregroundStyle(LunoDS.Colors.ink)
            }
            Chart(points) { point in
                switch chart.kind {
                case .bar:
                    BarMark(x: .value("Item", point.label), y: .value("Value", point.value))
                        .foregroundStyle(by: .value("Series", chart.series.count > 1 ? point.series : point.label))
                        .position(by: .value("Series", point.series))
                case .line:
                    LineMark(x: .value("Item", point.label), y: .value("Value", point.value))
                        .foregroundStyle(by: .value("Series", point.series))
                        .lineStyle(StrokeStyle(lineWidth: 4))
                    PointMark(x: .value("Item", point.label), y: .value("Value", point.value))
                        .foregroundStyle(by: .value("Series", point.series))
                case .pie:
                    SectorMark(angle: .value("Value", point.value), innerRadius: .ratio(0.45), angularInset: 2)
                        .foregroundStyle(by: .value("Item", point.label))
                }
            }
            .chartForegroundStyleScale(range: ChartRenderer.palette)
            .chartLegend(chart.kind == .pie || chart.series.count > 1 ? .visible : .hidden)
            .font(LunoDS.bodyFont(size: 16))
        }
        .padding(32)
        .background(LunoDS.Colors.cream)
    }
}
