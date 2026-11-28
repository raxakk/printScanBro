// SPDX-License-Identifier: MIT
import Foundation
import PSBScan

/// Scans one page; the closure says whether the job was cancelled.
public typealias ScanFunction = @Sendable (ScanSettings, () -> Bool) throws -> ScanImage

/// All mutable state, including that of the jobs, is guarded by `lock`.
public final class Service: @unchecked Sendable {
    private final class Job {
        let request: JobRequest
        var started = false
        var cancelled = false
        var state = "Pending"
        init(_ request: JobRequest) { self.request = request }
    }

    public let uuid: String
    private let lock = NSLock()
    private var jobs: [String: Job] = [:]
    private var scanning = false
    private let log: @Sendable (String) -> Void
    private let scan: ScanFunction

    public init(uuid: String, log: @escaping @Sendable (String) -> Void = { _ in },
                scan: @escaping ScanFunction = { try Scanner().scan($0, isCancelled: $1) }) {
        self.uuid = uuid
        self.log = log
        self.scan = scan
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// May block for the duration of a scan.
    public func handle(_ request: Request) -> Response {
        guard request.isLocalClient else { return Response(403) }
        let parts = request.path.split(separator: "/").map(String.init)
        guard parts.first == "eSCL" else { return Response(404) }
        switch (request.method, parts.count > 1 ? parts[1] : "", parts.count) {
        case ("GET", "ScannerCapabilities", 2):
            return .xml(capabilitiesXML(uuid: uuid))
        case ("GET", "ScannerStatus", 2):
            let (busy, list) = locked {
                (scanning, jobs.map { JobStatus(id: $0.key, state: $0.value.state) })
            }
            return .xml(statusXML(scanning: busy, connected: Scanner.isConnected, jobs: list))
        case ("POST", "ScanJobs", 2):
            return create(request)
        case ("DELETE", "ScanJobs", 3):
            let found = locked { () -> Bool in
                guard let job = jobs.removeValue(forKey: parts[2]) else { return false }
                job.cancelled = true
                return true
            }
            return Response(found ? 200 : 404)
        case ("GET", "ScanJobs", 4) where parts[3] == "NextDocument":
            return nextDocument(parts[2])
        default:
            return Response(404)
        }
    }

    private func create(_ request: Request) -> Response {
        do {
            let parsed = try parseScanSettings(request.body)
            let id = UUID().uuidString.lowercased()
            locked {
                if jobs.count > 20 { jobs = jobs.filter { $0.value.state == "Pending" || $0.value.state == "Processing" } }
                jobs[id] = Job(parsed)
            }
            log("job \(id): \(parsed.settings.mode.rawValue), \(parsed.settings.dpi) dpi")
            let host = request.headers["host"] ?? "localhost"
            return Response(201, headers: ["Location": "http://\(host)/eSCL/ScanJobs/\(id)"])
        } catch {
            log("rejected job: \(error.localizedDescription)")
            return Response(400)
        }
    }

    private func nextDocument(_ id: String) -> Response {
        let (job, busy): (Job?, Bool) = locked {
            // A flatbed delivers one page per job: afterwards there is none.
            guard let job = jobs[id], !job.started else { return (nil, false) }
            if scanning { return (job, true) }
            job.started = true
            job.state = "Processing"
            scanning = true
            return (job, false)
        }
        guard let job else { return Response(404) }
        if busy { return Response(503) }
        defer { locked { scanning = false } }
        do {
            var image = try scan(job.request.settings) { self.locked { job.cancelled } }
            if let area = job.request.settings.area { image.pad(toHeight: area.height) }
            let type = job.request.format
            log("job \(id): \(image.width)x\(image.height)")
            let body = try image.encoded(as: type)
            locked { job.state = "Completed" }
            return Response(200, headers: ["Content-Type": type.preferredMIMEType ?? "application/octet-stream"],
                            body: body)
        } catch let error as ScanError where error.isBusy {
            // Nothing was scanned, so the client may ask for the page again.
            log("job \(id): \(error.localizedDescription)")
            locked {
                job.started = false
                job.state = "Pending"
            }
            return Response(503)
        } catch {
            log("job \(id): \(error.localizedDescription)")
            let cancelled = locked { () -> Bool in
                job.state = job.cancelled ? "Canceled" : "Aborted"
                return job.cancelled
            }
            // 503 would mean "busy, try again later"; this job has failed for good.
            return Response(cancelled ? 404 : 500)
        }
    }
}
