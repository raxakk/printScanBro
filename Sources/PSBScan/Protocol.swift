// SPDX-License-Identifier: MIT
// Commands and data format of the scanner, see docs/scan-protocol.md.
import Foundation

public enum ScanMode: String, CaseIterable, Sendable {
    case color, gray, blackAndWhite

    var command: String {
        switch self {
        case .color: return "CGRAY"
        case .gray: return "GRAY64"
        case .blackAndWhite: return "TEXT"
        }
    }
}

public struct ScanError: LocalizedError {
    public let message: String
    /// The scanner is used by someone else; trying again later may work.
    public let isBusy: Bool
    public init(_ message: String, busy: Bool = false) { (self.message, self.isBusy) = (message, busy) }
    public var errorDescription: String? { message }
}

/// Rectangle on the glass in millimetres.
public struct ScanArea: Sendable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }
}

public struct ScanSettings: Sendable {
    public static let resolutions = [100, 150, 200, 300, 400, 600]

    public var mode: ScanMode = .color
    public var dpi = 300
    public var area: ScanArea?
    public var brightness = 50
    public var contrast = 50

    public init() {}
}

/// Answer to the `ESC I` query.
public struct ScanInfo: Equatable, Sendable {
    public let xdpi, ydpi, width, height: Int

    public init(reply: Data) throws {
        let bytes = [UInt8](reply)
        guard bytes.count > 2 else { throw ScanError("The scanner sent no usable answer.") }
        let length = Int(bytes[0]) | Int(bytes[1]) << 8
        guard bytes.count >= 2 + length else { throw ScanError("The answer of the scanner is incomplete.") }
        let fields = String(decoding: bytes[2..<2 + length], as: UTF8.self)
            .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .controlCharacters)) }
        guard fields.count == 7, fields[4] > 0, fields[6] > 0 else {
            throw ScanError("The answer of the scanner is not understood.")
        }
        (xdpi, ydpi, width, height) = (fields[0], fields[1], fields[4], fields[6])
    }
}

/// Pixel rectangle sent to the scanner.
public struct PixelArea: Equatable, Sendable {
    public let left, top, right, bottom: Int
    public var width: Int { right - left }
    public var height: Int { bottom - top }

    public init(_ area: ScanArea?, info: ScanInfo) throws {
        var l = 0, t = 0, r = info.width, b = info.height
        if let a = area {
            let px = { (mm: Double, dpi: Int) in Int((mm / 25.4 * Double(dpi)).rounded()) }
            l = max(0, px(a.x, info.xdpi))
            t = max(0, px(a.y, info.ydpi))
            r = min(info.width, px(a.x + a.width, info.xdpi))
            b = min(info.height, px(a.y + a.height, info.ydpi))
        }
        // Lines are delivered in multiples of 8 pixels.
        l -= l % 8
        r = l + (r - l) / 8 * 8
        guard r - l >= 8, b - t >= 1 else { throw ScanError("The scan area is empty.") }
        (left, top, right, bottom) = (l, t, r, b)
    }
}

enum Command {
    private static func make(_ letter: String, _ lines: [String]) -> Data {
        var d = Data("\u{1B}\(letter)\n".utf8)
        d.append(Data(lines.map { $0 + "\n" }.joined().utf8))
        d.append(0x80)
        return d
    }

    static var cancel: Data { make("R", []) }

    static func query(_ s: ScanSettings) -> Data {
        make("I", ["R=\(s.dpi),\(s.dpi)", "M=\(s.mode.command)"])
    }

    static func scan(_ s: ScanSettings, info: ScanInfo, area: PixelArea) -> Data {
        make("X", [
            "R=\(info.xdpi),\(info.ydpi)", "M=\(s.mode.command)",
            "C=\(s.mode == .gray ? "RLENGTH" : "NONE")",
            "B=\(s.brightness)", "N=\(s.contrast)", "U=OFF", "P=OFF",
            "A=\(area.left),\(area.top),\(area.right),\(area.bottom)",
        ])
    }
}

/// Decoded picture. Rows are packed top to bottom.
public struct ScanImage: Sendable {
    public let mode: ScanMode
    public let width: Int
    public private(set) var height: Int
    public let xdpi, ydpi: Int
    /// RGB triples, grey bytes, or 1 bit per pixel with 1 = black.
    public private(set) var pixels: Data
    public var bytesPerRow: Int {
        switch mode {
        case .color: return width * 3
        case .gray: return width
        case .blackAndWhite: return width / 8
        }
    }
}

extension ScanImage {
    /// Lines of an A4 page at this resolution.
    static func a4Lines(dpi: Int) -> Int { Int((297 / 25.4 * Double(dpi)).rounded()) }

    /// The scanner stops at about 291 mm, short of A4. Fills white lines at the
    /// bottom until the picture is `millimetres` high (at most A4). Works in
    /// place, without copying the picture.
    public mutating func pad(toHeight millimetres: Double) {
        let target = min(Int((millimetres / 25.4 * Double(ydpi)).rounded()), ScanImage.a4Lines(dpi: ydpi))
        guard target > height else { return }
        let white: UInt8 = mode == .blackAndWhite ? 0 : 0xFF
        pixels.append(contentsOf: repeatElement(white, count: (target - height) * bytesPerRow))
        height = target
    }

    public func padded(toHeight millimetres: Double) -> ScanImage {
        var copy = self
        copy.pad(toHeight: millimetres)
        return copy
    }
}

func unpackBits(_ input: ArraySlice<UInt8>, limit: Int) throws -> [UInt8] {
    var out: [UInt8] = []
    out.reserveCapacity(limit)
    var i = input.startIndex
    while i < input.endIndex {
        let n = Int(Int8(bitPattern: input[i]))
        i += 1
        if n >= 0 {
            guard i + n < input.endIndex else { throw ScanError("Compressed line is cut off.") }
            out += input[i...(i + n)]
            i += n + 1
        } else if n != -128 {
            guard i < input.endIndex else { throw ScanError("Compressed line is cut off.") }
            out += repeatElement(input[i], count: 1 - n)
            i += 1
        }
        guard out.count <= limit else { throw ScanError("Compressed line is too long.") }
    }
    return out
}

/// Assembles the record stream, which arrives in pieces of any size.
public struct RecordDecoder {
    private let mode: ScanMode
    private let lineBytes: Int
    private let maxLines: Int
    private var buffer: [UInt8] = []
    private var rows = Data()
    private var planes: [[UInt8]] = []
    public private(set) var lines = 0
    public private(set) var finished = false

    /// `reserveLines`: room to set aside for the picture, so that it is not
    /// copied while it grows (a colour A4 page at 600 dpi has about 100 MB).
    public init(mode: ScanMode, width: Int, maxLines: Int, reserveLines: Int? = nil) {
        self.mode = mode
        self.lineBytes = mode == .blackAndWhite ? width / 8 : width
        self.maxLines = maxLines
        rows.reserveCapacity(max(0, reserveLines ?? maxLines) * lineBytes * (mode == .color ? 3 : 1))
    }

    public mutating func append(_ data: Data) throws {
        buffer += data
        var pos = 0
        while !finished && pos < buffer.count {
            let type = buffer[pos]
            if type == 0x80 {
                finished = true
                break
            }
            guard [0x40, 0x42, 0x44, 0x48, 0x4C].contains(type) else {
                throw ScanError(String(format: "The scanner reported an error (code 0x%02X).", type))
            }
            guard pos + 3 <= buffer.count else { break }
            let length = Int(buffer[pos + 1]) | Int(buffer[pos + 2]) << 8
            guard pos + 3 + length <= buffer.count else { break }
            try take(type, buffer[(pos + 3)..<(pos + 3 + length)])
            pos += 3 + length
        }
        buffer.removeFirst(pos)
    }

    private mutating func take(_ type: UInt8, _ data: ArraySlice<UInt8>) throws {
        let line = type == 0x42 ? try unpackBits(data, limit: lineBytes) : Array(data)
        guard line.count == lineBytes else { throw ScanError("A line has an unexpected length.") }
        guard lines < maxLines else { throw ScanError("The scanner sent too many lines.") }
        if mode != .color {
            guard type == 0x40 || type == 0x42 else { throw ScanError("Unexpected colour data.") }
            rows.append(contentsOf: line)
            lines += 1
            return
        }
        let expected: [UInt8] = [0x44, 0x48, 0x4C]
        guard type == expected[planes.count] else { throw ScanError("Colour planes are out of order.") }
        planes.append(line)
        if planes.count == 3 {
            var rgb = [UInt8](repeating: 0, count: lineBytes * 3)
            for x in 0..<lineBytes {
                (rgb[3 * x], rgb[3 * x + 1], rgb[3 * x + 2]) = (planes[0][x], planes[1][x], planes[2][x])
            }
            rows.append(contentsOf: rgb)
            planes.removeAll(keepingCapacity: true)
            lines += 1
        }
    }

    public func image(width: Int, xdpi: Int, ydpi: Int) throws -> ScanImage {
        guard finished, lines > 0 else { throw ScanError("The scan ended without a complete picture.") }
        return ScanImage(mode: mode, width: width, height: lines, xdpi: xdpi, ydpi: ydpi, pixels: rows)
    }
}
