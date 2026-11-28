// SPDX-License-Identifier: MIT
// Offers the USB scanner to this Mac, and only to this Mac, as an eSCL scanner.
import Foundation
import Network
import PSBeSCL
import dnssd
import os

// Also goes to the macOS log, since launchd discards stderr:
//   log show --last 10m --predicate 'subsystem == "io.github.raxakk.printscanbro"'
let systemLog = Logger(subsystem: "io.github.raxakk.printscanbro", category: "scand")

func log(_ message: String) {
    systemLog.notice("\(message, privacy: .public)")
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

// The installer passes the model name. The Bonjour name, "<model> (printScanBro)",
// must stay within 63 bytes.
if let name = CommandLine.arguments.dropFirst().first {
    model = "Brother \(String(decoding: name.utf8.prefix(30), as: UTF8.self))"
}

// Fixed on purpose: there is one service per Mac, seen by this Mac only, and
// Image Capture keeps its settings for the scanner under this UUID.
let uuid = "7a1c6f0e-7030-4b8e-9d2a-0f5e7030d0c1"
let service = Service(uuid: uuid, log: { log($0) })
let port: NWEndpoint.Port = 8730
let workers = DispatchQueue(label: "requests", attributes: .concurrent)

func serve(_ connection: NWConnection) {
    var received = Data()
    // A client that does not finish its request in time is dropped.
    let timeout = DispatchWorkItem { connection.cancel() }
    workers.asyncAfter(deadline: .now() + 30, execute: timeout)
    func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
            received.append(data ?? Data())
            do {
                if let request = try Request.parse(received) {
                    timeout.cancel()
                    log("\(request.method) \(request.path)")
                    workers.async {
                        let response = service.handle(request)
                        connection.send(content: response.data, completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    }
                } else if complete || error != nil {
                    connection.cancel()
                } else {
                    read()
                }
            } catch {
                connection.cancel()
            }
        }
    }
    connection.start(queue: workers)
    read()
}

// Announce on this machine only: UInt32.max is kDNSServiceInterfaceIndexLocalOnly.
func announce() {
    var txt = Data()
    for entry in ["txtvers=1", "rs=eSCL", "ty=\(model)", "pdl=image/jpeg,application/pdf,image/png",
                  "uuid=\(uuid)", "cs=color,grayscale,binary", "is=platen", "duplex=F", "vers=2.63"] {
        txt.append(UInt8(entry.utf8.count))
        txt.append(Data(entry.utf8))
    }
    var registration: DNSServiceRef?
    let status = txt.withUnsafeBytes { bytes in
        DNSServiceRegister(&registration, 0, UInt32.max,
                           "\(model) (printScanBro)", "_uscan._tcp", "local.", "localhost.",
                           port.rawValue.bigEndian, UInt16(txt.count), bytes.baseAddress, nil, nil)
    }
    guard status == kDNSServiceErr_NoError, let registration else {
        log("cannot announce the scanner (\(status))")
        exit(1)
    }
    DNSServiceSetDispatchQueue(registration, .main)
    log("psbscand: \(model) on localhost:\(port)")
}

// Listen on the loopback addresses only. "localhost" is both ::1 and 127.0.0.1.
// Every logged-in user runs this agent, but only one can have the port; it
// serves all users of this Mac. The others wait until the port is free again,
// for example when that user logs out, and announce the scanner only then.
var listeners: [NWListener] = []
var announced = false

func listen() {
    var ready = 0
    var gaveUp = false
    func retry(_ reason: String) {
        guard !gaveUp else { return }
        gaveUp = true
        listeners.forEach { $0.cancel() }
        listeners = []
        if announced {
            log("stopped listening: \(reason)")
            exit(1) // launchd starts the service again
        }
        log("cannot listen on port \(port) (\(reason)); trying again in 30 s")
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: listen)
    }
    do {
        listeners = try ["::1", "127.0.0.1"].map { address in
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: port)
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = serve
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    ready += 1
                    if ready == 2 && !announced {
                        announced = true
                        announce()
                    }
                case .failed(let error):
                    retry("\(address): \(error)")
                default:
                    break
                }
            }
            return listener
        }
        listeners.forEach { $0.start(queue: .main) }
    } catch {
        retry("\(error)")
    }
}

listen()
dispatchMain()
