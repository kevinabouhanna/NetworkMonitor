import Foundation

/// The website, in one place: the About window's link and every ⓘ's *Learn
/// more* (#230). It moves when the app gets its own address (#580).
public enum Website {
    public static let url = URL(string: "https://kevinabouhanna.github.io/NetworkMonitor/")!

    /// Each language's folder on the site, as `.product-kit.json`'s `languages`
    /// say (`site`); English is at the top. A test holds the two together.
    public static let folders = ["zh-Hans": "zh"]
}

/// Where an ⓘ's *Learn more* goes (#230): the docs page and heading that
/// explain the setting, in the app's language. The website's docs are built from
/// `docs/` by docs-kit, and each language's headings have their own anchors
/// (`菜单栏读数`), though every page has the same headings in the same order; so
/// each topic names its anchor in every language, and a test fails when one is
/// missing from `docs-kit anchors`, as it is after a heading is reworded.
public enum DocsTopic: String, CaseIterable {
    case settings
    case install
    case menuBarReadout
    case dock
    case perConnectionTotal
    case updates
    case internetAddress
    case adsAndTrackers
    case adsSection
    case enhancedAdBlocking
    case browserExtension
    case encryptedLookups
    case blocking
    case hotspots
    case hotspotPauses
    case hotspotGaps
    case proxiesAndVPNs
    case ownNetwork

    /// The page under `docs/`, as its file is named.
    public var page: String {
        switch self {
        case .settings, .menuBarReadout, .dock, .perConnectionTotal: return "features"
        case .install, .updates: return "installing"
        case .internetAddress: return "privacy"
        case .adsAndTrackers, .adsSection, .enhancedAdBlocking, .browserExtension, .encryptedLookups, .blocking:
            return "connections"
        case .hotspots, .hotspotPauses, .hotspotGaps: return "hotspot-mode"
        case .proxiesAndVPNs, .ownNetwork: return "accuracy-and-battery"
        }
    }

    /// The heading's anchor in each language the docs are written in.
    public var anchors: [String: String] {
        switch self {
        case .settings:           return ["en": "settings", "zh-Hans": "设置"]
        case .install:            return ["en": "install", "zh-Hans": "安装"]
        case .menuBarReadout:     return ["en": "the-menu-bar-readout", "zh-Hans": "菜单栏读数"]
        case .dock:               return ["en": "in-the-dock-instead", "zh-Hans": "改为显示在程序坞中"]
        case .perConnectionTotal: return ["en": "a-total-per-connection", "zh-Hans": "每个连接的总计"]
        case .updates:            return ["en": "update", "zh-Hans": "更新"]
        case .internetAddress:    return ["en": "what-it-sends", "zh-Hans": "它会发送什么"]
        case .adsAndTrackers:     return ["en": "ads-and-trackers", "zh-Hans": "广告和跟踪器"]
        case .adsSection:         return ["en": "the-ads-and-trackers-section", "zh-Hans": "广告与跟踪器部分"]
        case .enhancedAdBlocking: return ["en": "enhanced-ad-blocking", "zh-Hans": "增强型广告拦截"]
        case .browserExtension:   return ["en": "the-browser-extension", "zh-Hans": "浏览器扩展"]
        case .encryptedLookups:   return ["en": "encrypted-lookups", "zh-Hans": "加密域名查询"]
        case .blocking:           return ["en": "blocking", "zh-Hans": "阻止"]
        case .hotspots:           return ["en": "what-counts-as-a-hotspot", "zh-Hans": "什么算作热点"]
        case .hotspotPauses:      return ["en": "what-it-pauses", "zh-Hans": "它会暂停什么"]
        case .hotspotGaps:        return ["en": "what-isnt-covered-and-what-got-through-anyway",
                                          "zh-Hans": "未涵盖的情况以及未能暂停的更新"]
        case .proxiesAndVPNs:     return ["en": "through-a-proxy-or-a-vpn", "zh-Hans": "经过代理或-vpn-的流量"]
        case .ownNetwork:         return ["en": "internet-not-your-own-network",
                                          "zh-Hans": "统计的是互联网流量不是你自己的网络"]
        }
    }

    /// The page at its heading, in `language` when the docs are written in it,
    /// and in English otherwise.
    public func url(language: String = Localization.shared.code) -> URL {
        let code = anchors[language] != nil ? language : Localization.source
        let folder = Website.folders[code].map { "\($0)/" } ?? ""
        let fragment = anchors[code]!.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)!
        return URL(string: "\(Website.url.absoluteString)\(folder)docs/\(page)/#\(fragment)")!
    }
}
