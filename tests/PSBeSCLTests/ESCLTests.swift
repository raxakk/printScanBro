// SPDX-License-Identifier: MIT
@testable import PSBScan
import XCTest
@testable import PSBeSCL

final class ESCLTests: XCTestCase {
    private func request(_ head: String, body: String = "") throws -> Request {
        try XCTUnwrap(Request.parse(Data("\(head)\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8)))
    }

    func testSettings() throws {
        let job = try parseScanSettings(Data("""
        <scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
          <pwg:ScanRegions><pwg:ScanRegion><pwg:XOffset>300</pwg:XOffset><pwg:YOffset>0</pwg:YOffset>
          <pwg:Width>600</pwg:Width><pwg:Height>900</pwg:Height></pwg:ScanRegion></pwg:ScanRegions>
          <scan:ColorMode>Grayscale8</scan:ColorMode><scan:XResolution>200</scan:XResolution>
          <pwg:DocumentFormat>application/pdf</pwg:DocumentFormat>
        </scan:ScanSettings>
        """.utf8))
        XCTAssertEqual(job.settings.mode, .gray)
        XCTAssertEqual(job.settings.dpi, 200)
        XCTAssertEqual(job.format, .pdf)
        XCTAssertEqual(try XCTUnwrap(job.settings.area).x, 25.4, accuracy: 0.001)
        XCTAssertThrowsError(try parseScanSettings(Data("<a><XResolution>77</XResolution></a>".utf8)))
        XCTAssertThrowsError(try parseScanSettings(Data("nonsense".utf8)))
    }

    func testRouting() throws {
        let service = Service(uuid: "u")
        let ok = try request("GET /eSCL/ScannerCapabilities HTTP/1.1\r\nHost: localhost:8730")
        XCTAssertEqual(service.handle(ok).status, 200)
        XCTAssertTrue(XMLParser(data: service.handle(ok).body).parse())
        let created = service.handle(try request("POST /eSCL/ScanJobs HTTP/1.1\r\nHost: 127.0.0.1:8730", body: "<a/>"))
        XCTAssertEqual(created.status, 201)
        XCTAssertTrue(try XCTUnwrap(created.headers["Location"]).hasPrefix("http://127.0.0.1:8730/eSCL/ScanJobs/"))
        let missing = try request("GET /eSCL/ScanJobs/nope/NextDocument HTTP/1.1\r\nHost: localhost")
        XCTAssertEqual(service.handle(missing).status, 404)
    }

    func testCapabilitiesAreValidXMLForAnyModelName() {
        let saved = model
        defer { model = saved }
        model = "Brother A&B <test>"
        XCTAssertTrue(XMLParser(data: Data(capabilitiesXML(uuid: "u").utf8)).parse())
        XCTAssertTrue(capabilitiesXML(uuid: "u").contains("Brother A&amp;B &lt;test&gt;"))
    }

    func testWebPagesAreRejected() throws {
        let service = Service(uuid: "u")
        for head in ["GET /eSCL/ScannerStatus HTTP/1.1\r\nHost: evil.example",
                     "POST /eSCL/ScanJobs HTTP/1.1\r\nHost: localhost\r\nOrigin: https://evil.example",
                     "GET /eSCL/ScannerStatus HTTP/1.1"] {
            XCTAssertEqual(service.handle(try request(head)).status, 403, head)
        }
    }

    func testIncompleteAndBadRequests() throws {
        XCTAssertNil(try Request.parse(Data("GET / HT".utf8)))
        XCTAssertNil(try Request.parse(Data("POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nab".utf8)))
        XCTAssertThrowsError(try Request.parse(Data("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n".utf8)))
        XCTAssertThrowsError(try Request.parse(Data("garbage\r\n\r\n".utf8)))
    }

    // MARK: Scan jobs, with a stand-in for the device

    private let page = ScanImage(mode: .gray, width: 8, height: 2, xdpi: 100, ydpi: 100,
                                 pixels: Data(repeating: 128, count: 16))

    private func newJob(_ service: Service) throws -> String {
        let created = service.handle(try request("POST /eSCL/ScanJobs HTTP/1.1\r\nHost: localhost", body: "<a/>"))
        XCTAssertEqual(created.status, 201)
        return try XCTUnwrap(created.headers["Location"]?.split(separator: "/").last.map(String.init))
    }

    private func next(_ service: Service, _ id: String) throws -> Response {
        service.handle(try request("GET /eSCL/ScanJobs/\(id)/NextDocument HTTP/1.1\r\nHost: localhost"))
    }

    private func status(_ service: Service) throws -> String {
        String(decoding: service.handle(try request("GET /eSCL/ScannerStatus HTTP/1.1\r\nHost: localhost")).body,
               as: UTF8.self)
    }

    func testOnePagePerJob() throws {
        let image = page
        let service = Service(uuid: "u", scan: { _, _ in image })
        let id = try newJob(service)
        let first = try next(service, id)
        XCTAssertEqual(first.status, 200)
        XCTAssertEqual(first.headers["Content-Type"], "image/jpeg")
        XCTAssertEqual(try next(service, id).status, 404)
        XCTAssertTrue(try status(service).contains("<pwg:JobState>Completed</pwg:JobState>"))
    }

    func testBusyScannerCanBeAskedAgain() throws {
        let image = page
        let calls = Counter()
        let service = Service(uuid: "u", scan: { _, _ in
            if calls.next() == 1 { throw ScanError("in use", busy: true) }
            return image
        })
        let id = try newJob(service)
        XCTAssertEqual(try next(service, id).status, 503)
        XCTAssertTrue(try status(service).contains("<pwg:JobState>Pending</pwg:JobState>"))
        XCTAssertEqual(try next(service, id).status, 200)
    }

    func testFailedScanIsNotReportedAsBusy() throws {
        let service = Service(uuid: "u", scan: { _, _ in throw ScanError("The scanner stopped answering.") })
        let id = try newJob(service)
        XCTAssertEqual(try next(service, id).status, 500)
        XCTAssertTrue(try status(service).contains("<pwg:JobState>Aborted</pwg:JobState>"))
        XCTAssertEqual(try next(service, id).status, 404)
    }

    func testCancelDuringScan() throws {
        let started = expectation(description: "scan started")
        let service = Service(uuid: "u", scan: { _, isCancelled in
            started.fulfill()
            let deadline = Date().addingTimeInterval(5)
            while !isCancelled() && Date() < deadline { usleep(1000) }
            throw ScanError(isCancelled() ? "Cancelled." : "not cancelled in time")
        })
        let id = try newJob(service)
        let done = expectation(description: "scan ended")
        let result = Counter()
        DispatchQueue.global().async {
            result.set((try? self.next(service, id).status) ?? 0)
            done.fulfill()
        }
        wait(for: [started], timeout: 5)
        let delete = try request("DELETE /eSCL/ScanJobs/\(id) HTTP/1.1\r\nHost: localhost")
        XCTAssertEqual(service.handle(delete).status, 200)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result.value, 404)
    }
}

/// Thread-safe integer for the scan stand-ins.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { count += 1; return count } }
    func set(_ v: Int) { lock.withLock { count = v } }
}
