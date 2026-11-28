// SPDX-License-Identifier: MIT
// USB access through Apple's IOUSBHost framework.
import Foundation
import IOKit
import IOUSBHost

public final class Scanner {
    public static let vendorID = 0x04f9
    private static let interfaceNumber = 1

    private let interface: IOUSBHostInterface
    private let output: IOUSBHostPipe
    private let input: IOUSBHostPipe

    public init() throws {
        let service = try Scanner.findService()
        defer { IOObjectRelease(service) }
        do {
            interface = try IOUSBHostInterface(__ioService: service, options: [], queue: nil, interestHandler: nil)
            output = try interface.copyPipe(withAddress: 0x04)
            input = try interface.copyPipe(withAddress: 0x83)
        } catch {
            throw ScanError("The scanner is in use or cannot be opened (\(error.localizedDescription)).", busy: true)
        }
    }

    deinit { interface.destroy() }

    public static var isConnected: Bool {
        guard let service = try? findService() else { return false }
        IOObjectRelease(service)
        return true
    }

    private static func findService() throws -> io_service_t {
        var iterator: io_iterator_t = 0
        IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &iterator)
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            func number(_ key: String) -> Int? {
                IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() as? Int
            }
            // The DCP-7030 reports no USB product name, so match any Brother device
            // with this interface layout. Only DCP-7030 is tested.
            if number("idVendor") == vendorID, number("bInterfaceNumber") == interfaceNumber,
               number("bInterfaceClass") == 0xFF, number("bInterfaceSubClass") == 0xFF,
               number("bInterfaceProtocol") == 0xFF {
                return service
            }
            IOObjectRelease(service)
        }
        throw ScanError("No Brother scanner found. Is it connected and switched on?")
    }

    /// Scans one page from the glass.
    /// - Parameters:
    ///   - progress: called with the fraction done (0...1).
    ///   - isCancelled: polled between transfers.
    public func scan(_ settings: ScanSettings,
                     progress: (Double) -> Void = { _ in },
                     isCancelled: () -> Bool = { false }) throws -> ScanImage {
        guard ScanSettings.resolutions.contains(settings.dpi) else {
            throw ScanError("Unsupported resolution \(settings.dpi) dpi.")
        }
        do {
            try control(request: 1)
        } catch {
            // A session that was never closed (killed process) stays open on the
            // device. We hold the interface exclusively, so close it and retry.
            try? control(request: 2)
            try control(request: 1)
        }
        defer { try? control(request: 2) }
        drain()

        try send(Command.query(settings))
        let info = try ScanInfo(reply: try receive(patience: 10))
        let area = try PixelArea(settings.area, info: info)
        try send(Command.scan(settings, info: info, area: area))

        // Room for padding to A4 too (ScanImage.pad), so the picture is never copied.
        var decoder = RecordDecoder(mode: settings.mode, width: area.width, maxLines: area.height + 16,
                                    reserveLines: max(area.height, ScanImage.a4Lines(dpi: info.ydpi)))
        // Closing the session in the middle of a scan leaves the device deaf for
        // about two minutes, so every early exit stops the scan first.
        defer { if !decoder.finished { abort() } }
        while !decoder.finished {
            if isCancelled() { throw ScanError("Cancelled.") }
            // The first data takes a while: the lamp warms up and the head moves.
            try decoder.append(try receive(patience: 30))
            progress(min(1, Double(decoder.lines) / Double(area.height)))
        }
        return try decoder.image(width: area.width, xdpi: info.xdpi, ydpi: info.ydpi)
    }

    private func control(request: UInt8) throws {
        let data = NSMutableData(length: 255)!
        let setup = IOUSBDeviceRequest(bmRequestType: 0xC0, bRequest: request, wValue: 2, wIndex: 0, wLength: 255)
        var count = 0
        try interface.__send(setup, data: data, bytesTransferred: &count, completionTimeout: 5)
        // Reply: 05 10 <request> 02 <status>
        let reply = [UInt8](data as Data)
        guard count >= 5, reply[1] == 0x10, reply[4] == 0 else {
            throw ScanError("The scanner is busy or refused the connection.", busy: true)
        }
    }

    private func send(_ command: Data) throws {
        var count = 0
        try output.__sendIORequest(with: NSMutableData(data: command), bytesTransferred: &count, completionTimeout: 5)
        guard count == command.count else { throw ScanError("A command was not sent completely.") }
    }

    private func read(timeout: TimeInterval) throws -> Data {
        let data = NSMutableData(length: 65536)!
        var count = 0
        try input.__sendIORequest(with: data, bytesTransferred: &count, completionTimeout: timeout)
        return (data as Data).prefix(count)
    }

    /// Waits up to `patience` seconds for the next piece of data.
    ///
    /// Each read waits the whole time: a read that times out loses what it has
    /// already received, so short reads polled in a loop could cut the picture.
    private func receive(patience: TimeInterval) throws -> Data {
        let deadline = Date().addingTimeInterval(patience)
        while Date() < deadline {
            let data: Data
            do {
                data = try read(timeout: max(0.1, deadline.timeIntervalSinceNow))
            } catch {
                throw ScanError("The scanner stopped answering (\(error.localizedDescription)).")
            }
            if !data.isEmpty { return data }
            usleep(20_000)
        }
        throw ScanError("The scanner stopped answering.")
    }

    /// Tells the scanner to stop and reads what is still on its way.
    private func abort() {
        try? send(Command.cancel)
        let deadline = Date().addingTimeInterval(30)
        var quietSince = Date()
        while Date() < deadline && Date().timeIntervalSince(quietSince) < 2 {
            if let data = try? read(timeout: 0.2), !data.isEmpty {
                quietSince = Date()
            } else {
                usleep(50_000)
            }
        }
    }

    /// Discards data left over from an interrupted scan.
    private func drain() {
        for _ in 0..<2000 {
            guard let data = try? read(timeout: 0.05), !data.isEmpty else { return }
        }
    }
}
