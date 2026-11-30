//
//  ZipArchive.swift
//  Luno
//
//  A tiny ZIP writer (stored entries, UTF-8 names, CRC-32) for the Office
//  formats (.docx, .pptx and .xlsx are ZIP packages of XML). Office, Pages,
//  Keynote, Numbers, Google Docs and Quick Look all read stored entries, so
//  no compression library or Python helper is needed.
//

import Foundation

nonisolated struct ZipArchive {
    private struct Entry {
        let name: Data
        let data: Data
        let crc: UInt32
        let offset: UInt32
    }

    private var body = Data()
    private var entries: [Entry] = []

    mutating func add(_ path: String, _ text: String) { add(path, Data(text.utf8)) }

    mutating func add(_ path: String, _ data: Data) {
        let name = Data(path.utf8)
        let crc = Self.crc32(data)
        let offset = UInt32(body.count)
        body.append(le32: 0x0403_4B50)
        body.append(le16: 10)            // version needed: 1.0 (stored)
        body.append(le16: 0x0800)        // UTF-8 names
        body.append(le16: 0)             // stored
        body.append(le16: 0)             // time 00:00
        body.append(le16: 0x21)          // date 1980-01-01
        body.append(le32: crc)
        body.append(le32: UInt32(data.count))
        body.append(le32: UInt32(data.count))
        body.append(le16: UInt16(name.count))
        body.append(le16: 0)
        body.append(name)
        body.append(data)
        entries.append(Entry(name: name, data: data, crc: crc, offset: offset))
    }

    func archive() -> Data {
        var output = body
        let directoryStart = UInt32(output.count)
        for entry in entries {
            output.append(le32: 0x0201_4B50)
            output.append(le16: 20)
            output.append(le16: 10)
            output.append(le16: 0x0800)
            output.append(le16: 0)
            output.append(le16: 0)
            output.append(le16: 0x21)
            output.append(le32: entry.crc)
            output.append(le32: UInt32(entry.data.count))
            output.append(le32: UInt32(entry.data.count))
            output.append(le16: UInt16(entry.name.count))
            output.append(le16: 0)
            output.append(le16: 0)
            output.append(le16: 0)
            output.append(le16: 0)
            output.append(le32: 0)
            output.append(le32: entry.offset)
            output.append(entry.name)
        }
        let directorySize = UInt32(output.count) - directoryStart
        output.append(le32: 0x0605_4B50)
        output.append(le16: 0)
        output.append(le16: 0)
        output.append(le16: UInt16(entries.count))
        output.append(le16: UInt16(entries.count))
        output.append(le32: directorySize)
        output.append(le32: directoryStart)
        output.append(le16: 0)
        return output
    }

    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

nonisolated private extension Data {
    mutating func append(le16 value: UInt16) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func append(le32 value: UInt32) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
