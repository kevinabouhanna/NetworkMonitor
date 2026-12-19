import CryptoKit
import FirewallPolicy
import Foundation

// Builds the ad, tracker and malware lists (#176) from their public sources,
// and packages them for the weekly refresh:
//
//   BlocklistBuilder build <output directory> [version] [--previous <manifest.json>]
//   BlocklistBuilder pages <output directory>
//   BlocklistBuilder package <built directory> <output directory>
//
// `build` writes each topic's table, a VERSION (the date, UTC) and SOURCES.md,
// keeping SOURCES.md's part for the rules inside pages, which is `pages`'s (#927).
// A list that comes back far smaller than it should is refused rather than
// published: a bad download would otherwise unblock everything it held. "Far
// smaller" is under a fixed floor, or with `--previous`, under half the names
// the last published lists had (#319).
// `package` compresses the tables and signs a manifest with the Ed25519 key in
// GEODATA_SIGNING_KEY, the one the country data is signed with (#121), whose
// public half is in the app.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Far below what each list holds, and far above an error page.
let minimumNames: [BlocklistTopic: Int] = [.ads: 20_000, .malware: 100]

func download(_ url: URL) -> String {
    var result: Result<String, Error> = .failure(URLError(.unknown))
    let done = DispatchSemaphore(value: 0)
    var request = URLRequest(url: url, timeoutInterval: 120)
    request.setValue("NetworkMonitor-BlocklistBuilder", forHTTPHeaderField: "User-Agent")
    URLSession.shared.dataTask(with: request) { data, response, error in
        defer { done.signal() }
        if let error { result = .failure(error); return }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let data, let text = String(data: data, encoding: .utf8)
        else { result = .failure(URLError(.badServerResponse)); return }
        result = .success(text)
    }.resume()
    done.wait()
    switch result {
    case .success(let text): return text
    case .failure(let error): fail("\(url): \(error)")
    }
}

/// Where SOURCES.md's part for the rules inside pages (#681) starts. `build`
/// writes the lists' table and keeps this part as it is: written from scratch,
/// the weekly refresh dropped the EasyList credit and failed its tests (#927).
let pagesPartStart = "The rules for inside pages"

/// `directory`'s SOURCES.md from `pagesPartStart` on, if it has that part.
func pagesPart(in directory: URL) -> String? {
    guard let text = try? String(contentsOf: directory.appendingPathComponent("SOURCES.md"), encoding: .utf8),
          let start = text.range(of: pagesPartStart) else { return nil }
    return String(text[start.lowerBound...])
}

func today() -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: Date())
}

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    fail("usage: BlocklistBuilder build <output directory> [version] [--previous <manifest.json>] | "
         + "pages <output directory> | package <built directory> <output directory>")
}

switch arguments[1] {
case "build":
    let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
    var rest = Array(arguments.dropFirst(3))
    var previous: [String: Int] = [:]
    if let flag = rest.firstIndex(of: "--previous") {
        guard flag + 1 < rest.count else { fail("--previous needs the last manifest.json") }
        let path = rest[flag + 1]
        rest.removeSubrange(flag...flag + 1)
        guard let data = FileManager.default.contents(atPath: path),
              let manifest = try? JSONDecoder().decode(BlocklistManifest.self, from: data), manifest.isWellFormed
        else { fail("\(path) isn't a lists manifest") }
        previous = manifest.counts
        print("comparing with the lists from \(manifest.version)")
    }
    let version = rest.first ?? today()
    guard Blocklists.isVersion(version) else { fail("version must be yyyy-MM-dd: \(version)") }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    var sources = "# Where these lists come from\n\nBuilt \(version) by `BlocklistBuilder` for NetworkMonitor (#176).\n\n"
    sources += "| Topic | Source | Licence | Names |\n|---|---|---|---|\n"
    for topic in BlocklistTopic.allCases {
        let names = BlocklistParser.names(in: download(topic.sourceURL))
        let table = BlocklistTable(names: names)
        guard table.count >= minimumNames[topic, default: 1] else {
            fail("\(topic.rawValue): only \(table.count) names from \(topic.sourceURL); refusing to publish")
        }
        if BlocklistManifest.shrank(table.count, from: previous[topic.fileName]) {
            fail("\(topic.rawValue): \(table.count) names from \(topic.sourceURL), against "
                 + "\(previous[topic.fileName] ?? 0) last time; refusing to publish")
        }
        try table.encoded().write(to: output.appendingPathComponent(topic.fileName), options: .atomic)
        sources += "| \(topic.title) | [\(topic.source)](\(topic.sourceURL)) | \(topic.licence) | \(table.count) |\n"
        print("\(topic.rawValue): \(table.count) names")
    }
    if let kept = pagesPart(in: output) { sources += "\n" + kept }
    try Data((version + "\n").utf8).write(to: output.appendingPathComponent(Blocklists.versionFile), options: .atomic)
    try Data(sources.utf8).write(to: output.appendingPathComponent("SOURCES.md"), options: .atomic)
    guard Blocklists(directory: output) != nil else { fail("the lists written don't read back") }

case "pages":
    // The rules for inside pages, for Enhanced ad blocking (#681, #256): their
    // own command, so the weekly refresh of the names never waits on them.
    // They ship with the app: `BlocklistBuilder pages Resources/Blocklists`.
    let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
    var pageText = ""
    for (name, url) in PageRules.sources {
        let text = download(url)
        pageText += text + "\n"
        print("\(name): \(text.split(whereSeparator: \.isNewline).count) lines")
    }
    let pages = PageRules(listText: pageText)
    guard pages.generic.count >= PageRules.minimumGeneric else {
        fail("pages: only \(pages.generic.count) rules for every page; refusing to publish")
    }
    guard pages.addresses.count >= PageRules.minimumAddresses else {
        fail("pages: only \(pages.addresses.count) rules by address; refusing to publish")
    }
    try pages.encoded().write(to: output.appendingPathComponent(PageRules.fileName), options: .atomic)
    let credit = "| Every page, and \(pages.siteCount) sites, and requests by address | "
        + PageRules.sources.map { "[\($0.name)](\($0.url))" }.joined(separator: ", ")
        + " | [CC BY-SA 3.0](https://easylist.to/pages/licence.html) | \(pages.ruleCount + pages.addresses.count) |"
    print("pages: \(pages.generic.count) for every page, \(pages.siteCount) sites, \(pages.ruleCount) rules, "
          + "\(pages.addresses.count) by address")
    print("SOURCES.md's line for them:\n\(credit)")

case "package":
    guard arguments.count == 4 else { fail("usage: BlocklistBuilder package <built directory> <output directory>") }
    let source = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let output = URL(fileURLWithPath: arguments[3], isDirectory: true)
    guard let version = Blocklists.version(in: source), Blocklists(directory: source) != nil else {
        fail("no complete lists in \(source.path)")
    }
    guard let encodedKey = ProcessInfo.processInfo.environment["GEODATA_SIGNING_KEY"],
          let keyData = Data(base64Encoded: encodedKey.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: keyData)
    else { fail("GEODATA_SIGNING_KEY is missing or isn't an Ed25519 key") }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

    var files: [BlocklistManifest.File] = []
    for topic in BlocklistTopic.allCases {
        let data = try Data(contentsOf: source.appendingPathComponent(topic.fileName))
        let compressed = try (data as NSData).compressed(using: .lzfse) as Data
        let asset = topic.fileName + ".lzfse"
        try compressed.write(to: output.appendingPathComponent(asset), options: .atomic)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        files.append(BlocklistManifest.File(name: topic.fileName, asset: asset, size: data.count, sha256: digest))
        print("\(topic.fileName): \(data.count / 1024) KB, \(compressed.count / 1024) KB compressed")
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let manifest = try encoder.encode(BlocklistManifest(version: version, files: files))
    try manifest.write(to: output.appendingPathComponent(BlocklistManifest.fileName), options: .atomic)
    let signature = try key.signature(for: manifest)
    try Data(signature.base64EncodedString().utf8)
        .write(to: output.appendingPathComponent(BlocklistManifest.signatureName), options: .atomic)
    try FileManager.default.copyItem(at: source.appendingPathComponent("SOURCES.md"),
                                     to: output.appendingPathComponent("SOURCES.md"))
    print("\(version), signed with \(key.publicKey.rawRepresentation.base64EncodedString())")

default:
    fail("unknown command \(arguments[1])")
}
