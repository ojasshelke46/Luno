//
//  OfficeWriters.swift
//  Luno
//
//  Word, PowerPoint and Excel files written directly as Office Open XML.
//  Devanagari text gets a complex-script font, so Hindi and Marathi render
//  correctly in Office, Pages and Keynote.
//

import Foundation

nonisolated enum OfficeWriters {
    static let devanagariFont = "Kohinoor Devanagari"
    static let latinFont = "Helvetica Neue"

    private static func x(_ text: String) -> String { XMLText.escape(text) }

    private static let rels = "application/vnd.openxmlformats-package.relationships+xml"

    private static func coreProperties(title: String) -> String {
        let date = ISO8601DateFormatter().string(from: Date())
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>\(x(title))</dc:title><dc:creator>Luno</dc:creator><dcterms:created xsi:type="dcterms:W3CDTF">\(date)</dcterms:created></cp:coreProperties>
        """
    }

    private static func packageRels(main: String, type: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="\(type)" Target="\(main)"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>
        """
    }

    // MARK: Word

    static func docx(_ document: LunoDocument, chartPNG: Data?) -> Data {
        var zip = ZipArchive()
        zip.add("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="\(rels)"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
        """)
        zip.add("_rels/.rels", packageRels(main: "word/document.xml", type: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"))
        zip.add("docProps/core.xml", coreProperties(title: document.title))
        var documentRels = """
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>
        """
        if let chartPNG {
            zip.add("word/media/chart.png", chartPNG)
            documentRels += #"<Relationship Id="rId10" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/chart.png"/>"#
        }
        zip.add("word/_rels/document.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(documentRels)</Relationships>
        """)
        let fonts = #"<w:rFonts w:ascii="\#(latinFont)" w:hAnsi="\#(latinFont)" w:cs="\#(devanagariFont)"/>"#
        zip.add("word/styles.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr>\(fonts)<w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-IN" w:bidi="hi-IN"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="140" w:line="300" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style><w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="80"/></w:pPr><w:rPr><w:b/><w:sz w:val="48"/><w:szCs w:val="48"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Subtitle"><w:name w:val="Subtitle"/><w:basedOn w:val="Normal"/><w:rPr><w:color w:val="5A5A5A"/><w:sz w:val="26"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="280" w:after="100"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="32"/><w:szCs w:val="32"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="60"/><w:ind w:left="720"/></w:pPr></w:style><w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:color="999999"/><w:left w:val="single" w:sz="4" w:color="999999"/><w:bottom w:val="single" w:sz="4" w:color="999999"/><w:right w:val="single" w:sz="4" w:color="999999"/><w:insideH w:val="single" w:sz="4" w:color="999999"/><w:insideV w:val="single" w:sz="4" w:color="999999"/></w:tblBorders><w:tblCellMar><w:left w:w="100" w:type="dxa"/><w:right w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style></w:styles>
        """)
        zip.add("word/numbering.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="singleLevel"/><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
        """)

        func paragraph(_ text: String, style: String? = nil, bold: Bool = false) -> String {
            let properties = style.map { #"<w:pPr><w:pStyle w:val="\#($0)"/></w:pPr>"# } ?? ""
            return "<w:p>\(properties)<w:r>\(bold ? "<w:rPr><w:b/></w:rPr>" : "")<w:t xml:space=\"preserve\">\(x(text))</w:t></w:r></w:p>"
        }
        func bullet(_ text: String) -> String {
            #"<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t xml:space="preserve">\#(x(text))</w:t></w:r></w:p>"#
        }
        func table(_ table: LunoDocument.Table) -> String {
            let width = 9000 / max(table.columns.count, 1)
            let grid = table.columns.map { _ in #"<w:gridCol w:w="\#(width)"/>"# }.joined()
            func row(_ cells: [String], header: Bool) -> String {
                let shading = header ? #"<w:shd w:val="clear" w:color="auto" w:fill="F6D365"/>"# : ""
                return "<w:tr>" + (header ? "<w:trPr><w:tblHeader/></w:trPr>" : "") + cells.map { cell in
                    #"<w:tc><w:tcPr><w:tcW w:w="\#(width)" w:type="dxa"/>\#(shading)</w:tcPr><w:p><w:pPr><w:spacing w:after="0"/></w:pPr><w:r>\#(header ? "<w:rPr><w:b/></w:rPr>" : "")<w:t xml:space="preserve">\#(x(cell))</w:t></w:r></w:p></w:tc>"#
                }.joined() + "</w:tr>"
            }
            return #"<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="9000" w:type="dxa"/><w:tblBorders><w:top w:val="single" w:sz="8" w:color="121212"/><w:left w:val="single" w:sz="8" w:color="121212"/><w:bottom w:val="single" w:sz="8" w:color="121212"/><w:right w:val="single" w:sz="8" w:color="121212"/><w:insideH w:val="single" w:sz="6" w:color="121212"/><w:insideV w:val="single" w:sz="6" w:color="121212"/></w:tblBorders><w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>\#(grid)</w:tblGrid>"#
                + row(table.columns, header: true) + table.rows.map { row($0, header: false) }.joined() + "</w:tbl>" + paragraph("")
        }

        var body = paragraph(document.title, style: "Title")
        if let subtitle = document.subtitle { body += paragraph(subtitle, style: "Subtitle") }
        for section in document.sections {
            if let heading = section.heading { body += paragraph(heading, style: "Heading1") }
            body += (section.paragraphs ?? []).map { paragraph($0) }.joined()
            body += (section.bullets ?? []).map(bullet).joined()
            if let sectionTable = section.table { body += table(sectionTable) }
        }
        if let mainTable = document.table { body += table(mainTable) }
        if chartPNG != nil {
            // 6 × 3.5 inches.
            let (cx, cy) = (5_486_400, 3_200_400)
            if let title = document.chart?.title { body += paragraph(title, style: "Heading1") }
            body += #"<w:p><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\#(cx)" cy="\#(cy)"/><wp:docPr id="1" name="Chart"/><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="1" name="chart.png"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId10"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\#(cx)" cy="\#(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"#
        }
        if let sources = document.sources, !sources.isEmpty {
            body += paragraph("Sources", style: "Heading1") + sources.map(bullet).joined()
        }
        zip.add("word/document.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1270" w:right="1270" w:bottom="1270" w:left="1270" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr></w:body></w:document>
        """)
        return zip.archive()
    }

    // MARK: PowerPoint

    /// 16:9 in EMU.
    static let slideWidth = 12_192_000, slideHeight = 6_858_000

    static func pptx(_ document: LunoDocument, chartPNG: Data?) -> Data {
        var zip = ZipArchive()
        let slides = [LunoDocument.Slide(title: document.title, bullets: document.subtitle.map { [$0] }, notes: nil, table: nil, showsChart: nil)] + document.deck
        let slideOverrides = slides.indices.map { #"<Override PartName="/ppt/slides/slide\#($0 + 1).xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>"# }.joined()
        zip.add("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="\(rels)"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/><Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/><Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/><Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>\(slideOverrides)<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
        """)
        zip.add("_rels/.rels", packageRels(main: "ppt/presentation.xml", type: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"))
        zip.add("docProps/core.xml", coreProperties(title: document.title))
        let slideIDs = slides.indices.map { #"<p:sldId id="\#(256 + $0)" r:id="rId\#(10 + $0)"/>"# }.joined()
        zip.add("ppt/presentation.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst>\(slideIDs)</p:sldIdLst><p:sldSz cx="\(slideWidth)" cy="\(slideHeight)"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>
        """)
        let slideRels = slides.indices.map { #"<Relationship Id="rId\#(10 + $0)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide\#($0 + 1).xml"/>"# }.joined()
        zip.add("ppt/_rels/presentation.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>\(slideRels)</Relationships>
        """)
        let emptyTree = #"<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr></p:spTree>"#
        let namespaces = #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main""#
        zip.add("ppt/slideMasters/slideMaster1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldMaster \(namespaces)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="FBF7EF"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>\(emptyTree)</p:cSld><p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>
        """)
        zip.add("ppt/slideMasters/_rels/slideMaster1.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/></Relationships>
        """)
        zip.add("ppt/slideLayouts/slideLayout1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldLayout \(namespaces) type="blank" preserve="1"><p:cSld name="Blank">\(emptyTree)</p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
        """)
        zip.add("ppt/slideLayouts/_rels/slideLayout1.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/></Relationships>
        """)
        zip.add("ppt/theme/theme1.xml", theme)
        if let chartPNG { zip.add("ppt/media/chart.png", chartPNG) }

        for (index, slide) in slides.enumerated() {
            let isCover = index == 0
            var shapes = ""
            var nextID = 2
            func textBox(_ paragraphs: String, x: Int, y: Int, cx: Int, cy: Int, anchor: String = "t") -> String {
                defer { nextID += 1 }
                return #"<p:sp><p:nvSpPr><p:cNvPr id="\#(nextID)" name="Text \#(nextID)"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="\#(x)" y="\#(y)"/><a:ext cx="\#(cx)" cy="\#(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap="square" anchor="\#(anchor)"><a:normAutofit/></a:bodyPr><a:lstStyle/>\#(paragraphs)</p:txBody></p:sp>"#
            }
            func run(_ text: String, size: Int, bold: Bool = false, color: String = "1A1A1A") -> String {
                #"<a:r><a:rPr lang="en-IN" sz="\#(size)" b="\#(bold ? 1 : 0)" dirty="0"><a:solidFill><a:srgbClr val="\#(color)"/></a:solidFill><a:latin typeface="\#(latinFont)"/><a:cs typeface="\#(devanagariFont)"/></a:rPr><a:t>\#(x(text))</a:t></a:r>"#
            }
            // A yellow accent bar on every slide.
            shapes += #"<p:sp><p:nvSpPr><p:cNvPr id="\#(nextID)" name="Accent"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="609600" y="\#(isCover ? 2_600_000 : 520_000)"/><a:ext cx="\#(isCover ? 1_200_000 : 600_000)" cy="91440"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="F6C945"/></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr></p:sp>"#
            nextID += 1
            if isCover {
                shapes += textBox("<a:p>" + run(slide.title, size: 4400, bold: true) + "</a:p>", x: 609_600, y: 2_800_000, cx: 10_900_000, cy: 1_500_000)
                if let subtitle = slide.bullets?.first {
                    shapes += textBox("<a:p>" + run(subtitle, size: 2000, color: "5A5A5A") + "</a:p>", x: 609_600, y: 4_300_000, cx: 10_900_000, cy: 800_000)
                }
            } else {
                shapes += textBox("<a:p>" + run(slide.title, size: 3000, bold: true) + "</a:p>", x: 609_600, y: 700_000, cx: 10_900_000, cy: 900_000)
                let top = 1_750_000
                if slide.showsChart == true, chartPNG != nil {
                    shapes += #"<p:pic><p:nvPicPr><p:cNvPr id="\#(nextID)" name="Chart"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x="1828800" y="\#(top)"/><a:ext cx="8534400" cy="4572000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>"#
                    nextID += 1
                } else if let table = slide.table {
                    shapes += tableFrame(table, id: nextID, top: top)
                    nextID += 1
                } else if let bullets = slide.bullets, !bullets.isEmpty {
                    let paragraphs = bullets.prefix(7).map { text in
                        #"<a:p><a:pPr marL="342900" indent="-342900"><a:spcBef><a:spcPts val="900"/></a:spcBef><a:buFont typeface="Arial"/><a:buChar char="•"/></a:pPr>"# + run(text, size: 2000) + "</a:p>"
                    }.joined()
                    shapes += textBox(paragraphs, x: 609_600, y: top, cx: 10_900_000, cy: 4_600_000)
                }
            }
            zip.add("ppt/slides/slide\(index + 1).xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sld \(namespaces)><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
            """)
            let picture = slide.showsChart == true && chartPNG != nil
                ? #"<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/chart.png"/>"# : ""
            zip.add("ppt/slides/_rels/slide\(index + 1).xml.rels", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>\(picture)</Relationships>
            """)
        }
        return zip.archive()
    }

    private static func tableFrame(_ table: LunoDocument.Table, id: Int, top: Int) -> String {
        let width = 10_900_000
        let columnWidth = width / max(table.columns.count, 1)
        let rows = [table.columns] + Array(table.rows.prefix(9))
        let rowHeight = 420_000
        let grid = table.columns.map { _ in #"<a:gridCol w="\#(columnWidth)"/>"# }.joined()
        let body = rows.enumerated().map { index, cells in
            #"<a:tr h="\#(rowHeight)">"# + cells.map { cell in
                let fill = index == 0 ? #"<a:solidFill><a:srgbClr val="F6C945"/></a:solidFill>"# : #"<a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill>"#
                return #"<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-IN" sz="1400" b="\#(index == 0 ? 1 : 0)" dirty="0"><a:latin typeface="\#(latinFont)"/><a:cs typeface="\#(devanagariFont)"/></a:rPr><a:t>\#(x(cell))</a:t></a:r></a:p></a:txBody><a:tcPr><a:lnL w="9525"><a:solidFill><a:srgbClr val="1A1A1A"/></a:solidFill></a:lnL><a:lnR w="9525"><a:solidFill><a:srgbClr val="1A1A1A"/></a:solidFill></a:lnR><a:lnT w="9525"><a:solidFill><a:srgbClr val="1A1A1A"/></a:solidFill></a:lnT><a:lnB w="9525"><a:solidFill><a:srgbClr val="1A1A1A"/></a:solidFill></a:lnB>\#(fill)</a:tcPr></a:tc>"#
            }.joined() + "</a:tr>"
        }.joined()
        return #"<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="\#(id)" name="Table"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x="609600" y="\#(top)"/><a:ext cx="\#(width)" cy="\#(rowHeight * rows.count)"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr firstRow="1"/><a:tblGrid>\#(grid)</a:tblGrid>\#(body)</a:tbl></a:graphicData></a:graphic></p:graphicFrame>"#
    }

    private static let theme = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Luno"><a:themeElements><a:clrScheme name="Luno"><a:dk1><a:srgbClr val="1A1A1A"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="2B2B2B"/></a:dk2><a:lt2><a:srgbClr val="FBF7EF"/></a:lt2><a:accent1><a:srgbClr val="F6C945"/></a:accent1><a:accent2><a:srgbClr val="7AD39A"/></a:accent2><a:accent3><a:srgbClr val="8FB8F7"/></a:accent3><a:accent4><a:srgbClr val="F48FB1"/></a:accent4><a:accent5><a:srgbClr val="B39DDB"/></a:accent5><a:accent6><a:srgbClr val="FF8A65"/></a:accent6><a:hlink><a:srgbClr val="1E5BD8"/></a:hlink><a:folHlink><a:srgbClr val="6B3FA0"/></a:folHlink></a:clrScheme><a:fontScheme name="Luno"><a:majorFont><a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface="Kohinoor Devanagari"/></a:majorFont><a:minorFont><a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface="Kohinoor Devanagari"/></a:minorFont></a:fontScheme><a:fmtScheme name="Luno"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="28575"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>
    """

    // MARK: Excel

    static func columnName(_ index: Int) -> String {
        var number = index + 1
        var name = ""
        while number > 0 {
            let remainder = (number - 1) % 26
            name = String(UnicodeScalar(65 + remainder)!) + name
            number = (number - 1) / 26
        }
        return name
    }

    static func xlsx(_ document: LunoDocument) -> Data {
        let table = document.primaryTable.normalised
        var zip = ZipArchive()
        zip.add("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="\(rels)"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
        """)
        zip.add("_rels/.rels", packageRels(main: "xl/workbook.xml", type: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"))
        zip.add("docProps/core.xml", coreProperties(title: document.title))
        // Sheet names: 31 characters, none of : \ / ? * [ ].
        let sheetName = String(document.title.filter { !":\\/?*[]".contains($0) }.prefix(31)).trimmingCharacters(in: .whitespaces)
        zip.add("xl/workbook.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="\(x(sheetName.isEmpty ? "Sheet1" : sheetName))" sheetId="1" r:id="rId1"/></sheets></workbook>
        """)
        zip.add("xl/_rels/workbook.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
        """)
        zip.add("xl/styles.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="12"/><name val="Calibri"/></font><font><b/><sz val="12"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFF6C945"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
        """)
        let widths = table.columns.indices.map { column in
            min(60, max(10, ([table.columns[column]] + table.rows.map { $0[column] }).map(\.count).max() ?? 10) + 2)
        }
        let columns = widths.enumerated().map { #"<col min="\#($0.offset + 1)" max="\#($0.offset + 1)" width="\#($0.element)" customWidth="1"/>"# }.joined()
        func cell(_ value: String, row: Int, column: Int, header: Bool) -> String {
            let reference = columnName(column) + String(row)
            let plain = value.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            if !header, !plain.isEmpty, let number = Double(plain), plain.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil {
                return #"<c r="\#(reference)"><v>\#(LunoDocument.number(number))</v></c>"#
            }
            return #"<c r="\#(reference)" t="inlineStr"\#(header ? #" s="1""# : "")><is><t xml:space="preserve">\#(x(value))</t></is></c>"#
        }
        let rows = ([table.columns] + table.rows).enumerated().map { index, cells in
            #"<row r="\#(index + 1)">"# + cells.enumerated().map { cell($0.element, row: index + 1, column: $0.offset, header: index == 0) }.joined() + "</row>"
        }.joined()
        zip.add("xl/worksheets/sheet1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight="16"/><cols>\(columns)</cols><sheetData>\(rows)</sheetData></worksheet>
        """)
        return zip.archive()
    }
}
