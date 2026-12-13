import Foundation
import NetworkMonitorCore

/// Every ⓘ's *Learn more* opens a page and heading that exist, in every
/// language the docs are written in (#230). The anchors are docs-kit's, read
/// from `Scripts/docs-kit anchors` as the website is built, so a heading
/// reworded in `docs/` fails here with the anchor to use instead.
func runDocsLinkTests() {
    Check.suite("Docs links: each ⓘ's Learn more (#230)") {
        let root = Check.repositoryRoot()
        let config = (try? Data(contentsOf: root.appendingPathComponent(".product-kit.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let languages = config["languages"] as? [String: [String: Any]] ?? [:]

        Check.test("the website's address and each language's folder are the docs-kit config's") {
            let site = (config["site"] as? [String: Any])?["url"] as? String
            Check.expectEqual(Website.url.absoluteString, site ?? "(no site url in .product-kit.json)")
            let folders = languages.compactMapValues { $0["site"] as? String }
            Check.expectEqual(Website.folders, folders)
        }

        Check.test("every topic names its heading in English and in each language the docs are in") {
            let codes = Set([Localization.source] + languages.keys)
            for topic in DocsTopic.allCases {
                Check.expectEqual(Set(topic.anchors.keys), codes, "\(topic)")
            }
        }

        // The site's pages and anchors, as docs-kit builds them.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = ["python3", "-I", "Scripts/docs-kit", "anchors"]
        task.currentDirectoryURL = root
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try? task.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let pages = (try? JSONSerialization.jsonObject(with: output)) as? [[String: Any]] ?? []
        Check.test("docs-kit lists the docs' anchors") {
            Check.expectEqual(task.terminationStatus, 0)
            Check.expectFalse(pages.isEmpty, "no pages from Scripts/docs-kit anchors")
        }
        guard !pages.isEmpty else { return }
        let byFile = Dictionary(pages.compactMap { page -> (String, [String: Any])? in
            (page["file"] as? String).map { ($0, page) }
        }, uniquingKeysWith: { first, _ in first })

        Check.test("each link opens a page that exists, at a heading it has, in every language") {
            for topic in DocsTopic.allCases {
                for (code, anchor) in topic.anchors {
                    let file = code == Localization.source ? "docs/\(topic.page).md" : "docs/\(code)/\(topic.page).md"
                    guard let page = byFile[file], let url = page["url"] as? String else {
                        Check.expectTrue(false, "\(topic): no page \(file)")
                        continue
                    }
                    let anchors = page["anchors"] as? [String] ?? []
                    Check.expectTrue(anchors.contains(anchor),
                                     "\(topic): \(file) has no heading #\(anchor); it has \(anchors.joined(separator: ", "))")
                    let fragment = anchor.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? anchor
                    Check.expectEqual(topic.url(language: code).absoluteString, "\(url)#\(fragment)", "\(topic) in \(code)")
                }
            }
        }

        Check.test("a language the docs aren't written in links to the English page") {
            Check.expectEqual(DocsTopic.menuBarReadout.url(language: "fr").absoluteString,
                              DocsTopic.menuBarReadout.url(language: "en").absoluteString)
            Check.expectEqual(DocsTopic.menuBarReadout.url(language: "en").absoluteString,
                              "https://kevinabouhanna.github.io/NetworkMonitor/docs/features/#the-menu-bar-readout")
            Check.expectTrue(DocsTopic.menuBarReadout.url(language: "zh-Hans").absoluteString
                .hasPrefix("https://kevinabouhanna.github.io/NetworkMonitor/zh/docs/features/#%E8%8F%9C"))
        }
    }
}
