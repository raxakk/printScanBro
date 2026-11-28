// SPDX-License-Identifier: MIT
import UniformTypeIdentifiers
import XCTest
@testable import PSBScan

final class ProtocolTests: XCTestCase {
    /// Answer recorded from a DCP-7030 at 100 dpi.
    private let reply = Data([0x1A, 0x00]) + Data("100,100,2,209,816,291,1145".utf8)

    private func record(_ type: UInt8, _ bytes: [UInt8]) -> Data {
        Data([type, UInt8(bytes.count & 255), UInt8(bytes.count >> 8)] + bytes)
    }

    func testPaddingToA4() {
        for (mode, bytes, white) in [(ScanMode.color, 24, UInt8(255)), (.gray, 8, 255), (.blackAndWhite, 1, 0)] {
            let short = ScanImage(mode: mode, width: 8, height: 1145, xdpi: 100, ydpi: 100,
                                  pixels: Data(repeating: 7, count: 1145 * bytes))
            let full = short.padded(toHeight: 297)
            XCTAssertEqual(full.height, 1169)
            XCTAssertEqual(full.pixels.count, 1169 * bytes)
            XCTAssertEqual(full.pixels.last, white)
            XCTAssertEqual(short.padded(toHeight: 100).height, 1145)
            XCTAssertEqual(short.padded(toHeight: 1000).height, 1169)
        }
    }

    func testInfo() throws {
        let info = try ScanInfo(reply: reply)
        XCTAssertEqual([info.xdpi, info.ydpi, info.width, info.height], [100, 100, 816, 1145])
        XCTAssertThrowsError(try ScanInfo(reply: reply.prefix(10)))
        XCTAssertThrowsError(try ScanInfo(reply: Data()))
    }

    func testAreaAndCommand() throws {
        let info = try ScanInfo(reply: reply)
        let all = try PixelArea(nil, info: info)
        XCTAssertEqual([all.left, all.top, all.right, all.bottom], [0, 0, 816, 1145])
        let part = try PixelArea(ScanArea(x: 25.4, y: 25.4, width: 50.8, height: 25.4), info: info)
        XCTAssertEqual([part.left, part.top, part.width, part.height], [96, 100, 200, 100])
        XCTAssertThrowsError(try PixelArea(ScanArea(x: 500, y: 0, width: 10, height: 10), info: info))
        var settings = ScanSettings()
        settings.dpi = 100
        settings.mode = .gray
        let command = Command.scan(settings, info: info, area: all)
        XCTAssertEqual(command.last, 0x80)
        XCTAssertEqual(String(decoding: command.dropLast(), as: UTF8.self),
                       "\u{1B}X\nR=100,100\nM=GRAY64\nC=RLENGTH\nB=50\nN=50\nU=OFF\nP=OFF\nA=0,0,816,1145\n")
    }

    func testGrayInArbitraryPieces() throws {
        // One plain line and one PackBits line (a run of 6, then 2 literals).
        let stream = record(0x40, [1, 2, 3, 4, 5, 6, 7, 8])
            + record(0x42, [0xFB, 9, 0x01, 7, 8]) + Data([0x80])
        var decoder = RecordDecoder(mode: .gray, width: 8, maxLines: 2)
        for byte in stream { try decoder.append(Data([byte])) }
        let image = try decoder.image(width: 8, xdpi: 100, ydpi: 100)
        XCTAssertEqual([UInt8](image.pixels), [1, 2, 3, 4, 5, 6, 7, 8, 9, 9, 9, 9, 9, 9, 7, 8])
    }

    func testColorPlanesAreInterleaved() throws {
        var decoder = RecordDecoder(mode: .color, width: 8, maxLines: 1)
        for (type, value) in [(UInt8(0x44), UInt8(10)), (0x48, 20), (0x4C, 30)] {
            try decoder.append(record(type, Array(repeating: value, count: 8)))
        }
        try decoder.append(Data([0x80]))
        let image = try decoder.image(width: 8, xdpi: 100, ydpi: 100)
        XCTAssertEqual(image.height, 1)
        XCTAssertEqual([UInt8](image.pixels.prefix(6)), [10, 20, 30, 10, 20, 30])
    }

    func testBadStreams() throws {
        var unknown = RecordDecoder(mode: .gray, width: 8, maxLines: 4)
        XCTAssertThrowsError(try unknown.append(Data([0x83])))
        var short = RecordDecoder(mode: .gray, width: 8, maxLines: 4)
        XCTAssertThrowsError(try short.append(record(0x40, [1, 2, 3])))
        var many = RecordDecoder(mode: .gray, width: 8, maxLines: 0)
        XCTAssertThrowsError(try many.append(record(0x40, Array(repeating: 0, count: 8))))
        var order = RecordDecoder(mode: .color, width: 8, maxLines: 4)
        XCTAssertThrowsError(try order.append(record(0x48, Array(repeating: 0, count: 8))))
        var runaway = RecordDecoder(mode: .gray, width: 8, maxLines: 4)
        XCTAssertThrowsError(try runaway.append(record(0x42, [0x81, 0])))
        let empty = RecordDecoder(mode: .gray, width: 8, maxLines: 4)
        XCTAssertThrowsError(try empty.image(width: 8, xdpi: 100, ydpi: 100))
    }

    func testExport() throws {
        let image = ScanImage(mode: .blackAndWhite, width: 16, height: 2, xdpi: 100, ydpi: 100,
                              pixels: Data([0xFF, 0x00, 0x00, 0xFF]))
        for type in [UTType.png, .pdf] {
            XCTAssertGreaterThan(try image.encoded(as: type).count, 50)
        }
    }
}
