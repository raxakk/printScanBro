// SPDX-License-Identifier: MIT
// The parts of eSCL (AirScan) that macOS needs for a flatbed scanner.
import Foundation
import PSBScan
import UniformTypeIdentifiers

/// Name shown to scanning apps. Set once at startup, before requests are served.
public var model = "Brother DCP-7030"

/// Text for use inside XML elements.
func xmlEscaped(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
}

private let namespaces = """
xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm"
"""

/// eSCL measures regions in 1/300 inch. This is A4. The device reports a height
/// of 3437 only, so the rest is filled in white (ScanImage.padded).
private let glass = (width: 2480, height: 3508)
private let resolutions = [100, 150, 200, 300, 600]

public func capabilitiesXML(uuid: String) -> String {
    let sizes = resolutions.map {
        "<scan:DiscreteResolution><scan:XResolution>\($0)</scan:XResolution>"
            + "<scan:YResolution>\($0)</scan:YResolution></scan:DiscreteResolution>"
    }.joined()
    let formats = ["image/jpeg", "application/pdf", "image/png"].map {
        "<pwg:DocumentFormat>\($0)</pwg:DocumentFormat><scan:DocumentFormatExt>\($0)</scan:DocumentFormatExt>"
    }.joined()
    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities \(namespaces)>
    <pwg:Version>2.63</pwg:Version>
    <pwg:MakeAndModel>\(xmlEscaped(model))</pwg:MakeAndModel>
    <scan:UUID>\(xmlEscaped(uuid))</scan:UUID>
    <scan:Platen><scan:PlatenInputCaps>
    <scan:MinWidth>16</scan:MinWidth><scan:MaxWidth>\(glass.width)</scan:MaxWidth>
    <scan:MinHeight>16</scan:MinHeight><scan:MaxHeight>\(glass.height)</scan:MaxHeight>
    <scan:MaxScanRegions>1</scan:MaxScanRegions>
    <scan:SettingProfiles><scan:SettingProfile>
    <scan:ColorModes><scan:ColorMode>BlackAndWhite1</scan:ColorMode><scan:ColorMode>Grayscale8</scan:ColorMode><scan:ColorMode>RGB24</scan:ColorMode></scan:ColorModes>
    <scan:DocumentFormats>\(formats)</scan:DocumentFormats>
    <scan:SupportedResolutions><scan:DiscreteResolutions>\(sizes)</scan:DiscreteResolutions></scan:SupportedResolutions>
    <scan:ColorSpaces><scan:ColorSpace>sRGB</scan:ColorSpace></scan:ColorSpaces>
    </scan:SettingProfile></scan:SettingProfiles>
    <scan:SupportedIntents><scan:Intent>Document</scan:Intent><scan:Intent>Photo</scan:Intent><scan:Intent>Preview</scan:Intent><scan:Intent>TextAndGraphic</scan:Intent></scan:SupportedIntents>
    </scan:PlatenInputCaps></scan:Platen>
    </scan:ScannerCapabilities>
    """
}

public struct JobStatus {
    public let id: String
    /// Pending, Processing, Completed, Canceled or Aborted.
    public let state: String
}

public func statusXML(scanning: Bool, connected: Bool, jobs: [JobStatus] = []) -> String {
    let state = !connected ? "Down" : scanning ? "Processing" : "Idle"
    let infos = jobs.map { job -> String in
        let done = job.state == "Completed" ? 1 : 0
        let waiting = job.state == "Pending" || job.state == "Processing" ? 1 : 0
        let reason = ["Completed": "JobCompletedSuccessfully", "Canceled": "JobCanceledByUser",
                      "Aborted": "AbortedBySystem"][job.state] ?? "JobScanning"
        return "<scan:JobInfo><pwg:JobUri>/eSCL/ScanJobs/\(job.id)</pwg:JobUri><pwg:JobUuid>\(job.id)</pwg:JobUuid>"
            + "<scan:Age>1</scan:Age><pwg:ImagesCompleted>\(done)</pwg:ImagesCompleted>"
            + "<pwg:ImagesToTransfer>\(waiting)</pwg:ImagesToTransfer><pwg:JobState>\(job.state)</pwg:JobState>"
            + "<pwg:JobStateReasons><pwg:JobStateReason>\(reason)</pwg:JobStateReason></pwg:JobStateReasons></scan:JobInfo>"
    }.joined()
    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerStatus \(namespaces)>
    <pwg:Version>2.63</pwg:Version>
    <pwg:State>\(state)</pwg:State>
    <scan:Jobs>\(infos)</scan:Jobs>
    </scan:ScannerStatus>
    """
}

public struct JobRequest {
    public var settings: ScanSettings
    public var format: UTType
}

/// Collects the text of the elements of a ScanSettings document by local name.
private final class Fields: NSObject, XMLParserDelegate {
    var values: [String: String] = [:]
    private var text = ""
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) { text = "" }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { values[name] = value }
        text = ""
    }
}

public func parseScanSettings(_ body: Data) throws -> JobRequest {
    let fields = Fields()
    let parser = XMLParser(data: body)
    parser.shouldProcessNamespaces = true
    parser.delegate = fields
    guard parser.parse() else { throw ScanError("The scan settings are not valid XML.") }
    let v = fields.values

    var settings = ScanSettings()
    switch v["ColorMode"] ?? "RGB24" {
    case "RGB24": settings.mode = .color
    case "Grayscale8": settings.mode = .gray
    case "BlackAndWhite1": settings.mode = .blackAndWhite
    default: throw ScanError("Unsupported colour mode.")
    }
    settings.dpi = Int(v["XResolution"] ?? "300") ?? 0
    guard resolutions.contains(settings.dpi) else { throw ScanError("Unsupported resolution.") }

    if let width = v["Width"].flatMap(Double.init), let height = v["Height"].flatMap(Double.init) {
        let mm = { (units: Double) in units / 300 * 25.4 }
        let x = v["XOffset"].flatMap(Double.init) ?? 0, y = v["YOffset"].flatMap(Double.init) ?? 0
        guard width > 0, height > 0, x >= 0, y >= 0, [width, height, x, y].allSatisfy({ $0 < 20000 }) else {
            throw ScanError("Invalid scan region.")
        }
        settings.area = ScanArea(x: mm(x), y: mm(y), width: mm(width), height: mm(height))
    }

    let formats: [String: UTType] = ["image/jpeg": .jpeg, "application/pdf": .pdf, "image/png": .png]
    guard let format = formats[v["DocumentFormatExt"] ?? v["DocumentFormat"] ?? "image/jpeg"] else {
        throw ScanError("Unsupported document format.")
    }
    return JobRequest(settings: settings, format: format)
}
