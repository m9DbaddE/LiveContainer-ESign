//
//  main.swift
//  ESign source parser test harness.
//
//  Compiles the model / crypto / parser sources (Foundation only) on Linux and
//  validates the parser against the sample sources in examples/.
//

import Foundation
#if canImport(Glibc)
import Glibc
#endif

// The app supplies these helpers via Shared.swift; provide them for tests.
extension String {
    var loc: String { self }
    func localizeWithFormat(_ arguments: CVarArg...) -> String {
        String(format: self, arguments: arguments)
    }
}

var failures = 0
var checks = 0

func log(_ message: String) {
    print(message)
    fflush(stdout)
}

func check(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    checks += 1
    if condition {
        log("  ok   \(message)")
    } else {
        failures += 1
        log("  FAIL \(message) (line \(line))")
    }
}


func expectEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String, line: Int = #line) {
    checks += 1
    if lhs == rhs {
        log("  ok   \(message)")
    } else {
        failures += 1
        log("  FAIL \(message): got \(lhs), expected \(rhs) (line \(line))")
    }
}

func loadJSON(_ path: String) -> Data {
    guard let data = FileManager.default.contents(atPath: path) else {
        fatalError("missing fixture: \(path)")
    }
    return data
}

let root = FileManager.default.currentDirectoryPath
log("working directory: \(root)")

// MARK: - Plain ESign source

log("\n[1] plain ESign source")
do {
    let url = URL(string: "https://example.com/esign_source.json")!
    let data = loadJSON("examples/esign-plain-source.json")
    let source = try ESignParser.parse(data: data, sourceURL: url)

    expectEqual(source.name, "示例 · 轻松签风格源", "source name")
    expectEqual(source.identifier, "com.example.esign.demo", "source identifier")
    expectEqual(source.tintColorHex, "#3B82F6", "tint colour")
    expectEqual(source.apps.count, 3, "app count")
    check(source.announcement?.content.contains("示例源") == true, "announcement parsed")
    expectEqual(source.announcement?.title, "公告", "announcement title")

    guard let appA = source.apps.first(where: { $0.bundleIdentifier == "com.example.appa" }) else {
        fatalError("app A missing")
    }
    expectEqual(appA.name, "示例应用 A", "app A name")
    expectEqual(appA.version, "2.1.0", "app A version")
    expectEqual(appA.buildVersion, "210", "app A build")
    expectEqual(appA.downloadURL?.absoluteString, "https://example.com/ipa/appA-2.1.0.ipa", "app A download URL")
    expectEqual(appA.sizeBytes, 24536678, "app A size parsed from '23.4 MB'")
    expectEqual(appA.category, .app, "app A category")
    expectEqual(appA.versions.count, 2, "app A version history")
    expectEqual(appA.minOSVersion, "14.0", "app A minimum OS")
    check(appA.updateDate != nil, "app A update date parsed")

    guard let appB = source.apps.first(where: { $0.bundleIdentifier == "com.example.gameb" }) else {
        fatalError("app B missing")
    }
    expectEqual(appB.name, "示例游戏 B", "app B name")
    expectEqual(appB.sizeBytes, 81234567, "app B raw byte size")
    expectEqual(appB.category, .game, "app B category from 'game'")
    check(appB.isPaid, "app B marked paid")
    expectEqual(appB.payURL?.absoluteString, "https://example.com/buy/gameB", "app B pay URL")
    expectEqual(appB.codeURL?.absoluteString, "https://example.com/code/gameB", "app B code URL")

    guard let appC = source.apps.first(where: { $0.bundleIdentifier == "com.example.tweakc" }) else {
        fatalError("app C missing")
    }
    expectEqual(appC.name, "示例插件 C", "app C name (displayName alias)")
    expectEqual(appC.category, .plugin, "app C category from 插件")
    check(appC.isLocked, "app C locked")
}

// MARK: - QNQ style source (nested container)

log("\n[2] QNQ style nested source")
do {
    let url = URL(string: "https://example.com/qnq_source.json")!
    let data = loadJSON("examples/qnq-style-source.json")
    let source = try ESignParser.parse(data: data, sourceURL: url)

    expectEqual(source.name, "示例 · 全能签字段风格", "qnq source name")
    expectEqual(source.apps.count, 2, "qnq app count from data.list")
    check(source.announcement?.content.contains("字段兼容性") == true, "qnq announcement from 'gg'")

    guard let first = source.apps.first else { fatalError("missing first app") }
    expectEqual(first.name, "全能签示例应用", "qnq app name from appname")
    expectEqual(first.bundleIdentifier, "com.example.qnqapp", "qnq bundle id")
    expectEqual(first.downloadURL?.absoluteString, "https://example.com/ipa/qnqapp-3.0.1.ipa", "qnq downurl")
    expectEqual(first.sizeBytes, 50331648, "qnq filesize '48M'")
    expectEqual(first.category, .app, "qnq category 应用")
    check(first.isPaid, "qnq isPay == 1")
    expectEqual(first.screenshotURLs.count, 1, "qnq imgs screenshots")
    check(first.updateDate != nil, "qnq upTime parsed")

    if source.apps.count > 1 {
        let second = source.apps[1]
        expectEqual(second.category, .game, "qnq classify 游戏")
        check(!second.isPaid, "qnq isPay == 0")
        expectEqual(second.sizeBytes, 134217728, "qnq numeric filesize")
    }
}

// MARK: - Category matching

log("\n[3] category matching")
expectEqual(ESignCategory.match("应用"), .app, "应用 -> app")
expectEqual(ESignCategory.match("游戏"), .game, "游戏 -> game")
expectEqual(ESignCategory.match("影音"), .media, "影音 -> media")
expectEqual(ESignCategory.match("插件"), .plugin, "插件 -> plugin")
expectEqual(ESignCategory.match("工具"), .tool, "工具 -> tool")
expectEqual(ESignCategory.match("game"), .game, "game -> game")
expectEqual(ESignCategory.match("YINGYONG"), .app, "pinyin -> app")
expectEqual(ESignCategory.match(nil), .app, "nil -> app")

// MARK: - Size / date parsing

log("\n[4] size and date parsing")
expectEqual(ESignParser.parseSize("23.4 MB"), 24536678, "human readable MB")
expectEqual(ESignParser.parseSize("48M"), 50331648, "short MB")
expectEqual(ESignParser.parseSize("980 KiB"), 1003520, "KiB")
expectEqual(ESignParser.parseSize("123"), 123, "bare byte count")
check(ESignParser.parseSize("not a size") == nil, "garbage size rejected")
expectEqual(ESignParser.parseDate("2026-11-20 10:30:00")?.timeIntervalSince1970, 1795170600, "date time string")
expectEqual(ESignParser.parseDate("1795000000")?.timeIntervalSince1970, 1795000000, "unix timestamp")
check(ESignParser.parseDate("2026-11-20") != nil, "date only")

// MARK: - Download URL normalisation

log("\n[5] download URL normalisation")
let base = URL(string: "https://example.com/path/source.json")!
expectEqual(ESignParser.resolveDownloadURL("ipa/app.ipa", base: base)?.absoluteString,
            "https://example.com/path/ipa/app.ipa", "relative URL resolved")
expectEqual(ESignParser.resolveDownloadURL("//cdn.example.com/app.ipa", base: base)?.absoluteString,
            "https://cdn.example.com/app.ipa", "protocol relative URL")
expectEqual(ESignParser.resolveDownloadURL("itms-services://?action=download-manifest&url=https%3A%2F%2Fexample.com%2Fapp.plist",
                                          base: base)?.absoluteString,
            "https://example.com/app.plist", "itms-services unwrapped")
expectEqual(ESignParser.resolveDownloadURL("https%3A%2F%2Fexample.com%2Fapp.ipa", base: base)?.absoluteString,
            "https://example.com/app.ipa", "percent encoded absolute URL")
check(ESignParser.resolveDownloadURL(nil, base: base) == nil, "nil URL")

// MARK: - Top level array + plist

log("\n[6] alternate document shapes")
do {
    let arrayJSON = """
    [{"name":"数组源应用","bundleId":"com.example.arr","version":"1.0","downloadURL":"https://example.com/a.ipa","category":"工具"}]
    """.data(using: .utf8)!
    let source = try ESignParser.parse(data: arrayJSON, sourceURL: URL(string: "https://example.com/arr.json")!)
    expectEqual(source.apps.count, 1, "top level array parsed")
    expectEqual(source.apps[0].category, .tool, "array app category")
}
do {
    let plistObject: [String: Any] = [
        "name": "Plist 源",
        "apps": [
            ["name": "Plist 应用", "bundleId": "com.example.pl", "version": "2.0",
             "downloadURL": "https://example.com/pl.ipa", "fileSize": 1048576]
        ]
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plistObject, format: .xml, options: 0)
    let source = try ESignParser.parse(data: data, sourceURL: URL(string: "https://example.com/pl.plist")!)
    expectEqual(source.name, "Plist 源", "plist source name")
    expectEqual(source.apps.count, 1, "plist app count")
    expectEqual(source.apps[0].sizeBytes, 1048576, "plist app size")
}

// MARK: - QNQ detection helpers

log("\n[7] QNQ detection")
check(ESignQNQCrypto.looksLikeQNQURL(URL(string: "https://example.com/qnq_abc.json")!), "qnq_ URL detected")
check(ESignQNQCrypto.looksLikeQNQURL(URL(string: "https://nuosike.com/abc")!), "nuosike URL detected")
check(!ESignQNQCrypto.looksLikeQNQURL(URL(string: "https://example.com/plain.json")!), "plain URL not QNQ")
check(ESignQNQCrypto.isQNQPayloadMarker(["is_qnq": true]), "marker is_qnq")
check(ESignQNQCrypto.isQNQPayloadMarker(["encrypted": "1"]), "marker encrypted=1")
check(!ESignQNQCrypto.isQNQPayloadMarker(["name": "x"]), "no marker")
check(ESignQNQCrypto.dataFromEncoded("aGVsbG8=") != nil, "base64 decoding")
check(ESignQNQCrypto.dataFromEncoded("616263") != nil, "hex decoding")

// MARK: - Unlock detection

log("\n[9] unlock detection")
do {
    let lockedJSON = """
    {"code":200,"message":"请先解锁","apps":[]}
    """.data(using: .utf8)!
    check(ESignParser.payloadIndicatesLock(data: lockedJSON), "locked payload detected by message")

    let plainJSON = """
    {"name":"x","apps":[]}
    """.data(using: .utf8)!
    check(!ESignParser.payloadIndicatesLock(data: plainJSON), "plain empty payload is not locked")

    let flagJSON = """
    {"locked":true,"apps":[]}
    """.data(using: .utf8)!
    check(ESignParser.payloadIndicatesLock(data: flagJSON), "locked flag detected")

    check(ESignParser.needsUnlock(apps: []), "empty catalog needs unlock probe")
    let url = URL(string: "https://example.com/s.json")!
    let source = try ESignParser.parse(data: loadJSON("examples/esign-plain-source.json"), sourceURL: url)
    check(!ESignParser.needsUnlock(apps: source.apps), "downloadable catalog is unlocked")

    var lockedApps = source.apps
    for index in lockedApps.indices {
        lockedApps[index].isLocked = true
        lockedApps[index].downloadURL = nil
    }
    check(ESignParser.needsUnlock(apps: lockedApps), "all locked entries need unlock")
}

// MARK: - Real aggregated source

log("\n[10] aggregated source fixture (1canmore)")
do {
    let url = URL(string: "https://1canmore.cn:5091/appstore")!
    let data = loadJSON("examples/1canmore-sample.json")
    let source = try ESignParser.parse(data: data, sourceURL: url)

    expectEqual(source.name, "聚合自签源", "aggregated source name")
    check(source.announcement?.content.contains("聚合源状态监控") == true, "message parsed as announcement")
    expectEqual(source.unlockURL?.absoluteString, "https://1canmore.cn:5091/unlock", "unlockURL parsed")
    check(source.payURL != nil, "payURL parsed")
    check(source.iconURL != nil, "sourceicon parsed")
    expectEqual(source.apps.count, 19, "fixture app count")

    // type -> category mapping used by this source (1..5)
    let categories = Set(source.apps.map { $0.category })
    check(categories.contains(.app), "type 1 -> app")
    check(categories.contains(.game), "type 2 -> game")
    check(categories.contains(.media), "type 3 -> media")
    check(categories.contains(.plugin), "type 4 -> plugin")
    check(categories.contains(.tool), "type 5 -> tool")

    // unlocked payload: every entry carries a download URL and lock == "0"
    expectEqual(source.apps.filter { $0.downloadURL == nil }.count, 0, "all entries downloadable")
    expectEqual(source.apps.filter { $0.isLocked }.count, 0, "no entry flagged locked")

    let withoutIcon = source.apps.filter { $0.iconURL == nil }
    check(withoutIcon.count > 0, "fixture keeps entries without iconURL")
    check(withoutIcon.allSatisfy { !$0.name.isEmpty }, "icon-less entries still have a name for the fallback tile")

    if let first = source.apps.first {
        check(!first.version.isEmpty, "version parsed")
        check(first.sizeBytes != nil && first.sizeBytes! > 0, "size parsed from a string")
        check(first.updateDate != nil, "ISO8601 versionDate parsed")
        check(first.downloadURL?.host == "1canmore.cn", "download host parsed")
    }
}

// MARK: - Reference CodingKeys aliases + structured news

log("\n[11] reference aliases and structured news")
do {
    let url = URL(string: "https://example.com/src.json")!
    let json = """
    {
      "name": "Alias Source",
      "payUrl": "https://pay.example.com/buy",
      "unlockUrl": "https://unlock.example.com/verify",
      "news": [
        {"identifier": "n1", "title": "第一则", "caption": "正文一", "date": "2024-01-02",
         "image": "img/a.png", "tintColor": "#FF0000", "url": "/post/1", "notify": true},
        {"title": "只有标题"}
      ],
      "apps": [
        {"label": "别名应用", "package": "com.example.alias", "version": "1.0",
         "download": "https://dl.example.com/a.ipa", "pic": "pic.png",
         "versionDescription": "版本说明", "minOS": "15.0", "isLanZouCloud": "1"}
      ]
    }
    """.data(using: .utf8)!
    let source = try ESignParser.parse(data: json, sourceURL: url)

    expectEqual(source.payURL?.absoluteString, "https://pay.example.com/buy", "payUrl alias -> payURL")
    expectEqual(source.unlockURL?.absoluteString, "https://unlock.example.com/verify", "unlockUrl alias -> unlockURL")

    expectEqual(source.news.count, 2, "news array parsed into structured entries")
    if let first = source.news.first {
        expectEqual(first.identifier, "n1", "news identifier")
        expectEqual(first.caption, "正文一", "news caption")
        check(first.imageURL?.absoluteString.hasSuffix("img/a.png") == true, "news image resolved against the source URL")
        expectEqual(first.tintColorHex, "#FF0000", "news tintColor")
        check(first.url?.absoluteString.hasSuffix("/post/1") == true, "news url resolved")
        check(first.notify, "news notify flag")
        check(first.date != nil, "news date parsed")
        expectEqual(first.bodyText, "正文一", "news body text prefers caption over title")
    }
    check(source.announcement == nil, "structured news must not be duplicated into the announcement block")

    expectEqual(source.apps.count, 1, "alias app parsed")
    if let app = source.apps.first {
        expectEqual(app.name, "别名应用", "label alias -> name")
        expectEqual(app.bundleIdentifier, "com.example.alias", "package alias -> bundle id")
        check(app.downloadURL != nil, "bare download alias -> downloadURL")
        check(app.iconURL?.absoluteString.hasSuffix("pic.png") == true, "pic alias -> iconURL")
        expectEqual(app.appDescription, "版本说明", "versionDescription alias -> description")
        expectEqual(app.minOSVersion, "15.0", "minOS alias -> minOSVersion")
        check(app.isLanZouCloud, "isLanZouCloud is kept on the model")
    }
}

// MARK: - App count fidelity

log("\n[12] app count fidelity")
do {
    let url = URL(string: "https://example.com/dups.json")!
    // Two rows pointing at the same payload, plus a bare-name row: the reference
    // keeps all of them, so the count must equal the number of rows shipped.
    let json = """
    {
      "name": "Dup Source",
      "apps": [
        {"name": "A", "version": "1.0", "downloadURL": "https://dl.example.com/a.ipa"},
        {"name": "B", "version": "1.0", "downloadURL": "https://dl.example.com/a.ipa"},
        {"name": "C 只有名字"}
      ]
    }
    """.data(using: .utf8)!
    let source = try ESignParser.parse(data: json, sourceURL: url)
    expectEqual(source.apps.count, 3, "duplicate download URLs are not collapsed")
    expectEqual(Set(source.apps.map { $0.id }).count, 3, "ids are unique even for identical payloads")
    check(source.apps.contains { $0.name == "C 只有名字" }, "a bare name row still counts as an app")
}

// MARK: - HTML / web catalog sources

log("\n[13] web catalog sources")
do {
    let url = URL(string: "https://ios.daotengguai.cn/index/index/detail/id/1")!
    let html = """
    <!doctype html><html><head><title>道腾怪源</title></head><body>没有 JSON</body></html>
    """.data(using: .utf8)!
    let source = try ESignParser.parse(data: html, sourceURL: url)
    expectEqual(source.format, ESignSourceFormat.webCatalog, "html body -> web catalog")
    check(!source.format.isBrowsable, "web catalog is not browsable")
    expectEqual(source.name, "道腾怪源", "title used as the source name")
    expectEqual(source.apps.count, 0, "web catalog carries no apps")

    let installer = """
    <html><body><a href="external.source.action.open">open</a></body></html>
    """.data(using: .utf8)!
    let installerSource = try ESignParser.parse(data: installer, sourceURL: url)
    expectEqual(installerSource.format, ESignSourceFormat.externalInstaller, "external installer page detected")
}

// MARK: - QNQ decoder registry

log("\n[14] QNQ decoder registry")
do {
    expectEqual(ESignQNQCrypto.decoders.count, ESignQNQCrypto.candidateKeys.count * 2,
                "one decoder per key and block mode")
    check(ESignQNQCrypto.decoders.contains { $0.mode == .cbc }, "cbc decoders registered")
    check(ESignQNQCrypto.decoders.contains { $0.mode == .ecb }, "ecb decoders registered")

    // Too short to be a cipher blob at all.
    if case .failure(let error) = ESignQNQCrypto.decodeDetailed(Data("nope".utf8)) {
        check(error == .invalidData, "short payload reports invalidData")
    } else {
        check(false, "short payload must not decode")
    }

    // A 32 byte blob nothing can open: every decoder is tried, then keyError.
    let random = Data((0..<32).map { UInt8($0 % 251) })
    if case .failure(let error) = ESignQNQCrypto.decodeDetailed(random) {
        check(error == .keyError, "unknown cipher blob reports keyError")
    } else {
        check(false, "random blob must not decode")
    }
}

// MARK: - Error paths



log("\n[8] error paths")
do {
    _ = try ESignParser.parse(data: Data("not a source".utf8),
                              sourceURL: URL(string: "https://example.com/x")!)
    check(false, "garbage payload should throw")
} catch {
    check(true, "garbage payload throws")
}
do {
    let source = try ESignParser.parse(data: Data("[]".utf8),
                                       sourceURL: URL(string: "https://example.com/empty.json")!)
    expectEqual(source.apps.count, 0, "empty array yields empty source")
} catch {
    check(false, "empty array should not throw: \(error)")
}

// MARK: - Summary

log("\nchecks: \(checks), failures: \(failures)")
if failures > 0 {
    exit(1)
}
log("ALL PARSER TESTS PASSED")
