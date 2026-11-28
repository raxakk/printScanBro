// SPDX-License-Identifier: MIT
// Command line scanning.
import Foundation
import PSBScan
import UniformTypeIdentifiers

let usage = """
Usage: psbscan [options] output.(png|jpg|tiff|pdf)
  --mode color|gray|bw     default: color
  --dpi 100|150|200|300|400|600   default: 300
  --area x,y,width,height  millimetres; default: the whole glass
  --brightness 0..100      default: 50
  --contrast 0..100        default: 50
"""

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var settings = ScanSettings()
var path: String?
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    func value() -> String {
        guard let v = arguments.popFirst() else { fail("\(argument) needs a value.\n\(usage)", code: 2) }
        return v
    }
    func percent() -> Int {
        guard let v = Int(value()), (0...100).contains(v) else { fail("\(argument) must be 0..100.", code: 2) }
        return v
    }
    switch argument {
    case "-h", "--help": print(usage); exit(0)
    case "--mode":
        let modes: [String: ScanMode] = ["color": .color, "gray": .gray, "bw": .blackAndWhite]
        guard let mode = modes[value()] else { fail("Unknown mode.\n\(usage)", code: 2) }
        settings.mode = mode
    case "--dpi":
        guard let dpi = Int(value()), ScanSettings.resolutions.contains(dpi) else {
            fail("Unsupported resolution.\n\(usage)", code: 2)
        }
        settings.dpi = dpi
    case "--area":
        let n = value().split(separator: ",").compactMap { Double($0) }
        guard n.count == 4, n[2] > 0, n[3] > 0 else { fail("--area needs four numbers.", code: 2) }
        settings.area = ScanArea(x: n[0], y: n[1], width: n[2], height: n[3])
    case "--brightness": settings.brightness = percent()
    case "--contrast": settings.contrast = percent()
    default:
        guard path == nil, !argument.hasPrefix("-") else { fail("Unknown argument \(argument).\n\(usage)", code: 2) }
        path = argument
    }
}
guard let path else { fail(usage, code: 2) }
let url = URL(fileURLWithPath: path)
guard let type = UTType(filenameExtension: url.pathExtension.lowercased()),
      [UTType.png, .jpeg, .tiff, .pdf].contains(type)
else { fail("The file name must end in .png, .jpg, .tiff or .pdf.", code: 2) }

// Ctrl-C only sets a flag, so that the scan gets stopped properly. A dispatch
// source instead of a handler keeps the running USB transfer undisturbed.
nonisolated(unsafe) var interrupted = false
let signals = [SIGINT, SIGTERM].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { interrupted = true }
    source.resume()
    return source
}

do {
    var shown = -1
    let image = try Scanner().scan(settings, progress: { done in
        let percent = Int(done * 100)
        if percent / 10 != shown / 10 {
            shown = percent
            FileHandle.standardError.write(Data("\(percent) %\n".utf8))
        }
    }, isCancelled: { interrupted })
    try image.encoded(as: type).write(to: url, options: .atomic)
    print("\(path): \(image.width)x\(image.height) pixels at \(image.xdpi)x\(image.ydpi) dpi")
} catch {
    fail(error.localizedDescription)
}
