// Mac-Aufräumer – native macOS-App.
//
// Läuft komplett lokal: keine Netzwerkverbindungen, keine Zusatzprogramme.
// Die Oberfläche (oberflaeche.html) wird in einem eigenen App-Fenster angezeigt und
// spricht über eine App-interne Schnittstelle mit diesem Programm.
// Gelöscht wird nie endgültig – nur in den Papierkorb (im Finder „Zurücklegen“).

import Cocoa
import WebKit
import CryptoKit
import ImageIO
import CoreServices

let APP_VERSION = "2.0"
let HOME: String = (NSHomeDirectory() as NSString).resolvingSymlinksInPath
let SF_DATALESS: UInt32 = 0x4000_0000
let MAX_DIR_DEPTH = 6
let TOP_N = 600

// MARK: - Kategorien

let CAT_IMG = "Bilder", CAT_VID = "Videos", CAT_AUD = "Musik & Audio", CAT_DOC = "Dokumente"
let CAT_ARC = "Archive & Installer", CAT_APP = "Programme", CAT_DEV = "Code & Entwicklung"
let CAT_LIB = "App-Daten & Caches", CAT_HID = "Versteckte Ordner", CAT_TRASH = "Papierkorb", CAT_OTHER = "Sonstiges"

let EXT_CAT: [String: String] = {
    let groups: [(String, String)] = [
        (CAT_IMG, "jpg jpeg png gif heic heif tif tiff bmp webp raw cr2 cr3 nef arw dng orf rw2 raf psd svg ico icns avif jxl xcf ai eps"),
        (CAT_VID, "mov mp4 m4v avi mkv wmv flv webm mts m2ts 3gp mpg mpeg vob prores braw insv"),
        (CAT_AUD, "mp3 m4a aac wav aif aiff flac alac ogg opus wma caf m4r m4b mid midi"),
        (CAT_DOC, "pdf doc docx xls xlsx ppt pptx odt ods odp rtf txt md pages numbers key csv epub mobi tex log"),
        (CAT_ARC, "zip rar 7z tar gz tgz bz2 xz dmg pkg mpkg iso img xip sparseimage"),
        (CAT_APP, "app"),
        (CAT_DEV, "py js ts jsx tsx java c h cpp hpp m mm swift go rs rb php sh json xml yml yaml sql db sqlite o a dylib so class jar whl ipa"),
    ]
    var m = [String: String]()
    for (cat, exts) in groups { for e in exts.split(separator: " ") { m["." + e] = cat } }
    return m
}()

let IMAGE_EXT: Set<String> = Set("jpg jpeg png gif heic heif tif tiff bmp webp dng cr2 cr3 nef arw orf rw2 raf psd".split(separator: " ").map { "." + $0 })
let INSTALLER_EXT: Set<String> = [".dmg", ".pkg", ".mpkg", ".iso", ".xip"]
let PACKAGE_EXT: [String: String] = [
    ".app": CAT_APP, ".photoslibrary": CAT_IMG, ".photolibrary": CAT_IMG, ".aplibrary": CAT_IMG,
    ".lrlibrary": CAT_IMG, ".lrdata": CAT_IMG, ".musiclibrary": CAT_AUD, ".tvlibrary": CAT_VID,
    ".imovielibrary": CAT_VID, ".fcpbundle": CAT_VID, ".logicx": CAT_AUD, ".band": CAT_AUD,
    ".pages": CAT_DOC, ".numbers": CAT_DOC, ".key": CAT_DOC, ".rtfd": CAT_DOC,
    ".sparsebundle": CAT_ARC, ".xcarchive": CAT_DEV, ".xcodeproj": CAT_DEV, ".xcworkspace": CAT_DEV,
    ".framework": CAT_DEV, ".bundle": CAT_OTHER, ".plugin": CAT_OTHER, ".pvm": CAT_OTHER,
    ".vmwarevm": CAT_OTHER, ".utm": CAT_OTHER, ".dtbase2": CAT_DOC,
]

func zoneForTop(_ name: String) -> String? {
    if name == "Library" { return CAT_LIB }
    if name == ".Trash" { return CAT_TRASH }
    if name.hasPrefix(".") { return CAT_HID }
    return nil
}

// MARK: - Hilfsfunktionen

func fileExt(_ name: String) -> String {
    let e = (name as NSString).pathExtension.lowercased()
    return e.isEmpty ? "" : "." + e
}
func baseName(_ p: String) -> String { (p as NSString).lastPathComponent }
func parentDir(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
func joinPath(_ a: String, _ b: String) -> String { (a as NSString).appendingPathComponent(b) }
func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }
func lexists(_ p: String) -> Bool { var st = stat(); return lstat(p, &st) == 0 }
func isDir(_ p: String) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
func nul(_ x: Any?) -> Any { x ?? NSNull() }

func toJSON(_ o: Any) -> String {
    guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) else {
        return "{\"__error\":\"Interner Fehler (JSON)\"}"
    }
    return String(decoding: d, as: UTF8.self)
}

/// Eingebautes macOS-Programm ausführen (z. B. vm_stat, ps) und Ausgabe zurückgeben.
func runTool(_ path: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

struct FileKey: Hashable { let dev: Int32; let ino: UInt64 }

/// Durchläuft einen Ordnerbaum mit fts (schnell, folgt keinen Symlinks, bleibt auf einem Laufwerk).
func ftsWalk(_ root: String, _ body: (UnsafeMutablePointer<FTS>, UnsafeMutablePointer<FTSENT>) -> Bool) {
    guard let c = strdup(root) else { return }
    defer { free(c) }
    var argv: [UnsafeMutablePointer<CChar>?] = [c, nil]
    guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
    defer { fts_close(fts) }
    while let ent = fts_read(fts) {
        if !body(fts, ent) { break }
    }
}

/// Belegter Platz eines Ordners (oder einer Datei) in Bytes.
func diskSize(_ path: String, cancel: (() -> Bool)? = nil) -> (Int64, Int) {
    var total: Int64 = 0
    var n = 0
    var seen = Set<FileKey>()
    ftsWalk(path) { _, ent in
        if let c = cancel, c() { return false }
        let info = Int32(ent.pointee.fts_info)
        if info == FTS_F, let st = ent.pointee.fts_statp?.pointee {
            if st.st_nlink > 1 {
                let k = FileKey(dev: st.st_dev, ino: st.st_ino)
                if seen.contains(k) { return true }
                seen.insert(k)
            }
            total += Int64(st.st_blocks) * 512
            n += 1
        }
        return true
    }
    return (total, n)
}

// MARK: - Ähnliche Bilder (dHash mit Apples ImageIO)

func imageDHash(_ path: String) -> UInt64? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
        kCGImageSourceThumbnailMaxPixelSize: 96,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCache: false,
    ]
    guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
    guard let ctx = CGContext(data: nil, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
    ctx.interpolationQuality = .medium
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 9, height: 8))
    guard let data = ctx.data else { return nil }
    let bpr = ctx.bytesPerRow
    let px = data.bindMemory(to: UInt8.self, capacity: bpr * 8)
    var v: UInt64 = 0
    for r in 0..<8 {
        for c in 0..<8 {
            v = (v << 1) | (px[r * bpr + c] > px[r * bpr + c + 1] ? 1 : 0)
        }
    }
    return v
}

func groupSimilar(_ hashes: [(String, Int64, UInt64)], threshold: Int = 6) -> [[String: Any]] {
    let n = hashes.count
    var parent = Array(0..<n)
    func find(_ a: Int) -> Int {
        var a = a
        while parent[a] != a { parent[a] = parent[parent[a]]; a = parent[a] }
        return a
    }
    // Schubfach-Prinzip: bei <= 7 abweichenden Bits stimmt mindestens eines der 8 Bytes überein
    for chunk in 0..<8 {
        var buckets = [UInt64: [Int]]()
        let shift = UInt64(chunk * 8)
        for (i, h) in hashes.enumerated() { buckets[(h.2 >> shift) & 0xFF, default: []].append(i) }
        for idx in buckets.values where idx.count >= 2 && idx.count <= 3000 {
            for a in 0..<idx.count {
                let va = hashes[idx[a]].2
                for b in (a + 1)..<idx.count where (va ^ hashes[idx[b]].2).nonzeroBitCount <= threshold {
                    let ra = find(idx[a]), rb = find(idx[b])
                    if ra != rb { parent[ra] = rb }
                }
            }
        }
    }
    var groups = [Int: [Int]]()
    for i in 0..<n { groups[find(i), default: []].append(i) }
    var out = [[String: Any]]()
    for idx in groups.values where idx.count >= 2 && idx.count <= 50 {
        let files = idx.map { (hashes[$0].0, hashes[$0].1) }.sorted { $0.1 > $1.1 }
        let waste = files.dropFirst().reduce(Int64(0)) { $0 + $1.1 }
        out.append(["files": files.map { ["p": $0.0, "s": $0.1] }, "waste": waste])
    }
    out.sort { ($0["waste"] as! Int64) > ($1["waste"] as! Int64) }
    return Array(out.prefix(1500))
}

// MARK: - Scanner

final class Scanner {
    let lock = NSLock()
    var status: [String: Any] = ["phase": "idle", "message": "Noch kein Scan gestartet."]
    var running = false
    var cancel = false
    var results: [String: Any]? = nil
    var deleted = Set<String>()

    // Scan-Daten
    var root = HOME
    var rootIsHome = true
    var includeLibrary = false
    var minDup: Int64 = 100 * 1024
    var dirSizes = [String: Int64]()
    var dirChildren = [String: [String]]()
    var dirFiles = [String: (Int64, Int)]()
    var pkgDirs = Set<String>()
    var cat = [String: (Int64, Int)]()
    var top = [[String: Any]]()
    var topMin: Int64 = 0
    var sizeGroups = [Int64: [(String, Int)]]()
    var images = [(String, Int64)]()
    var installers = [[String: Any]]()
    var nodeModules = [[String: Any]]()
    var seen = Set<FileKey>()
    var filesScanned = 0
    var bytesScanned: Int64 = 0
    var permErrors = 0
    var permPaths = [String]()
    var lastTick = Date.distantPast

    func setStatus(_ kv: [String: Any]) {
        lock.lock(); for (k, v) in kv { status[k] = v }; lock.unlock()
    }

    func getStatus() -> [String: Any] {
        lock.lock()
        var s = status
        s["files"] = filesScanned
        s["bytes"] = bytesScanned
        s["running"] = running
        s["has_results"] = results != nil
        lock.unlock()
        return s
    }

    func tick(_ msg: String, progress: Double? = nil) {
        let now = Date()
        if now.timeIntervalSince(lastTick) > 0.25 {
            lastTick = now
            var kv: [String: Any] = ["message": msg]
            if let p = progress { kv["progress"] = p }
            setStatus(kv)
        }
    }

    func start(_ opts: [String: Any]) -> Bool {
        lock.lock()
        if running { lock.unlock(); return false }
        running = true
        cancel = false
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async {
            self.run(opts)
            self.lock.lock(); self.running = false; self.lock.unlock()
        }
        return true
    }

    func reset() {
        dirSizes = [:]; dirChildren = [:]; dirFiles = [:]; pkgDirs = []; cat = [:]; top = []; topMin = 0
        sizeGroups = [:]; images = []; installers = []; nodeModules = []; seen = []
        filesScanned = 0; bytesScanned = 0; permErrors = 0; permPaths = []
    }

    func run(_ opts: [String: Any]) {
        let t0 = Date()
        reset()
        deleted = []
        var r = (opts["root"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        if r.isEmpty { r = HOME }
        r = ((r as NSString).expandingTildeInPath as NSString).resolvingSymlinksInPath
        if !isDir(r) {
            setStatus(["phase": "error", "message": "Ordner nicht gefunden: " + r])
            return
        }
        root = r
        rootIsHome = r == HOME
        includeLibrary = opts["include_library"] as? Bool ?? false
        let kb = (opts["min_dup_kb"] as? Int) ?? Int((opts["min_dup_kb"] as? Double) ?? 100)
        minDup = Int64(max(1, kb)) * 1024

        setStatus(["phase": "scan", "message": "Durchsuche " + r, "progress": NSNull()])
        let total = walk(r)
        if cancel { setStatus(["phase": "cancelled", "message": "Scan abgebrochen."]); return }

        setStatus(["phase": "apps", "message": "Analysiere Programme …", "progress": NSNull()])
        let apps = scanApps()
        let dups = cancel ? [] : findDuplicates()
        let similarOn = opts["similar"] as? Bool ?? false
        let similar = (similarOn && !cancel) ? findSimilar() : []
        if cancel { setStatus(["phase": "cancelled", "message": "Scan abgebrochen."]); return }

        setStatus(["phase": "tips", "message": "Suche Aufräum-Möglichkeiten …", "progress": NSNull()])
        let tips = makeTips()

        let topSorted = top.sorted { ($0["s"] as! Int64) > ($1["s"] as! Int64) }.prefix(TOP_N)
        let cats = cat.map { ["name": $0.key, "size": $0.value.0, "count": $0.value.1] as [String: Any] }
            .sorted { ($0["size"] as! Int64) > ($1["size"] as! Int64) }
        let dur = Date().timeIntervalSince(t0)
        let res: [String: Any] = [
            "root": r, "root_is_home": rootIsHome, "total": total, "files": filesScanned,
            "duration": (dur * 10).rounded() / 10, "perm_errors": permErrors, "perm_paths": Array(permPaths.prefix(15)),
            "categories": cats, "top_files": Array(topSorted), "apps": apps, "dups": dups, "similar": similar,
            "similar_enabled": similarOn, "tips": tips,
            "installers": Array(installers.sorted { ($0["s"] as! Int64) > ($1["s"] as! Int64) }.prefix(200)),
            "scanned_at": Date().timeIntervalSince1970,
        ]
        lock.lock(); results = res; lock.unlock()
        setStatus(["phase": "done", "message": String(format: "Fertig in %.0f Sekunden.", dur), "progress": NSNull()])
    }

    // ---------- Dateisystem durchlaufen ----------

    struct Frame {
        var path: String
        var level: Int
        var zone: String?
        var size: Int64 = 0
        var direct: Int64 = 0
        var directN = 0
        var files = 0
        var inNM: Bool
        var isNM: Bool
        var pkgCat: String?
        var inPkg: Bool
        var mtime: Int
    }

    func addCat(_ c: String, _ size: Int64, _ n: Int) {
        let o = cat[c] ?? (0, 0)
        cat[c] = (o.0 + size, o.1 + n)
    }

    func addTop(_ size: Int64, _ path: String, _ mtime: Int, _ c: String, pkg: Bool = false) {
        if top.count >= TOP_N && size <= topMin { return }
        top.append(["p": path, "s": size, "m": mtime, "c": c, "pkg": pkg])
        if top.count >= TOP_N * 2 {
            top.sort { ($0["s"] as! Int64) > ($1["s"] as! Int64) }
            top.removeLast(top.count - TOP_N)
            topMin = top.last?["s"] as? Int64 ?? 0
        }
    }

    func recordDir(_ path: String, _ level: Int, _ size: Int64, _ direct: Int64, _ directN: Int, pkg: Bool) {
        guard level <= MAX_DIR_DEPTH else { return }
        dirSizes[path] = size
        dirFiles[path] = (direct, directN)
        if pkg { pkgDirs.insert(path) }
        if level > 0 { dirChildren[parentDir(path), default: []].append(path) }
    }

    func dupZoneOK(_ zone: String?) -> Bool {
        guard let z = zone else { return true }
        if z == CAT_TRASH { return false }
        return includeLibrary
    }

    func walk(_ rootPath: String) -> Int64 {
        var stack = [Frame]()
        var rootTotal: Int64 = 0
        let skip: Set<String> = ["/Volumes", "/System/Volumes", "/dev", "/private/var/vm", "/cores"]
        ftsWalk(rootPath) { fts, ent in
            if self.cancel { return false }
            let info = Int32(ent.pointee.fts_info)
            let level = Int(ent.pointee.fts_level)
            switch info {
            case FTS_D:
                let path = String(cString: ent.pointee.fts_path)
                if level > 0 && skip.contains(path) { _ = fts_set(fts, ent, FTS_SKIP); return true }
                self.tick(path)
                let par = stack.last
                var zone = par?.zone
                let name = baseName(path)
                if level == 1 && self.rootIsHome { zone = zoneForTop(name) }
                let parentInPkg = par?.inPkg ?? false
                var pkgCat: String? = nil
                if !parentInPkg && level > 0, let pc = PACKAGE_EXT[fileExt(name)] { pkgCat = zone ?? pc }
                let isNM = name == "node_modules"
                let mt = Int(ent.pointee.fts_statp?.pointee.st_mtimespec.tv_sec ?? 0)
                stack.append(Frame(path: path, level: level, zone: zone, inNM: (par?.inNM ?? false) || isNM, isNM: isNM,
                                   pkgCat: pkgCat, inPkg: parentInPkg || pkgCat != nil, mtime: mt))
            case FTS_DP, FTS_DNR, FTS_ERR:
                let path = String(cString: ent.pointee.fts_path)
                if info != FTS_DP {
                    self.permErrors += 1
                    if self.permPaths.count < 50 { self.permPaths.append(path) }
                }
                guard let f = stack.last, f.path == path else { return true }
                stack.removeLast()
                if let pc = f.pkgCat {
                    self.addCat(pc, f.size, 1)
                    self.addTop(f.size, path, f.mtime, pc, pkg: true)
                    self.recordDir(path, level, f.size, f.size, f.files, pkg: true)
                } else if !f.inPkg {
                    self.recordDir(path, level, f.size, f.direct, f.directN, pkg: false)
                    if f.isNM && !(stack.last?.inNM ?? false) && f.size > 0 {
                        self.nodeModules.append(["p": path, "s": f.size])
                    }
                }
                if stack.isEmpty { rootTotal = f.size } else {
                    stack[stack.count - 1].size += f.size
                    stack[stack.count - 1].files += f.files
                }
            case FTS_F:
                guard !stack.isEmpty, let st = ent.pointee.fts_statp?.pointee else { return true }
                if st.st_nlink > 1 {
                    let k = FileKey(dev: st.st_dev, ino: st.st_ino)
                    if self.seen.contains(k) { return true }
                    self.seen.insert(k)
                }
                let du = Int64(st.st_blocks) * 512
                self.filesScanned += 1
                self.bytesScanned += du
                let li = stack.count - 1
                stack[li].size += du
                stack[li].files += 1
                if stack[li].inPkg { return true }
                stack[li].direct += du
                stack[li].directN += 1
                let path = String(cString: ent.pointee.fts_path)
                let name = baseName(path)
                let e = fileExt(name)
                var z = stack[li].zone
                if level == 1 && self.rootIsHome && name.hasPrefix(".") { z = CAT_HID }
                let c = z ?? EXT_CAT[e] ?? CAT_OTHER
                let mt = Int(st.st_mtimespec.tv_sec)
                self.addCat(c, du, 1)
                self.addTop(du, path, mt, c)
                if INSTALLER_EXT.contains(e) && du >= 1_000_000 && z != CAT_TRASH {
                    self.installers.append(["p": path, "s": du, "m": mt, "c": CAT_ARC, "pkg": false])
                }
                let dataless = (st.st_flags & SF_DATALESS) != 0 || (st.st_blocks == 0 && st.st_size > 0)
                if !dataless && !stack[li].inNM && self.dupZoneOK(z) {
                    let logical = Int64(st.st_size)
                    if logical >= self.minDup { self.sizeGroups[logical, default: []].append((path, mt)) }
                    if IMAGE_EXT.contains(e) && logical >= 20 * 1024 { self.images.append((path, logical)) }
                }
            default:
                break
            }
            return true
        }
        return rootTotal
    }

    // ---------- Programme ----------

    func lookupSize(_ p: String) -> Int64 {
        if let s = dirSizes[p] { return s }
        if isDir(p) { return diskSize(p).0 }
        var st = stat()
        return lstat(p, &st) == 0 ? Int64(st.st_blocks) * 512 : 0
    }

    func scanApps() -> [[String: Any]] {
        var cands = [String]()
        let fm = FileManager.default
        for r in ["/Applications", joinPath(HOME, "Applications")] {
            guard let names = try? fm.contentsOfDirectory(atPath: r) else { continue }
            for n in names {
                let p = joinPath(r, n)
                var st = stat()
                guard lstat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
                if n.hasSuffix(".app") { cands.append(p) }
                else if let sub = try? fm.contentsOfDirectory(atPath: p) {
                    for s in sub where s.hasSuffix(".app") && isDir(joinPath(p, s)) { cands.append(joinPath(p, s)) }
                }
            }
        }
        let lib = joinPath(HOME, "Library")
        var apps = [[String: Any]?](repeating: nil, count: cands.count)
        let resLock = NSLock()
        var done = 0
        DispatchQueue.concurrentPerform(iterations: cands.count) { i in
            if self.cancel { return }
            let app = cands[i]
            let info = NSDictionary(contentsOfFile: joinPath(app, "Contents/Info.plist")) as? [String: Any] ?? [:]
            let bid = info["CFBundleIdentifier"] as? String ?? ""
            let fallback = String(baseName(app).dropLast(4))
            let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? fallback
            let size = self.dirSizes[app] ?? diskSize(app, cancel: { self.cancel }).0
            var last: Any = NSNull()
            if let item = MDItemCreate(kCFAllocatorDefault, app as CFString),
               let d = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date {
                last = Int(d.timeIntervalSince1970)
            }
            var related = [[String: Any]]()
            if !bid.isEmpty && !bid.hasPrefix("com.apple.") {
                var cand = [String]()
                for n in [bid, name, fallback] {
                    cand += [joinPath(lib, "Application Support/" + n), joinPath(lib, "Caches/" + n), joinPath(lib, "Logs/" + n)]
                }
                cand += [joinPath(lib, "Containers/" + bid), joinPath(lib, "Preferences/" + bid + ".plist"),
                         joinPath(lib, "Saved Application State/" + bid + ".savedState"),
                         joinPath(lib, "HTTPStorages/" + bid), joinPath(lib, "WebKit/" + bid)]
                var seenP = Set<String>()
                for p in cand where !seenP.contains(p) && lexists(p) {
                    seenP.insert(p)
                    related.append(["p": p, "s": self.lookupSize(p)])
                }
            }
            let rs = related.reduce(Int64(0)) { $0 + ($1["s"] as! Int64) }
            let entry: [String: Any] = [
                "p": app, "name": name, "id": bid, "s": size,
                "version": info["CFBundleShortVersionString"] as? String ?? "",
                "store": exists(joinPath(app, "Contents/_MASReceipt")),
                "apple": bid.hasPrefix("com.apple."), "last": last, "related": related, "rs": rs,
            ]
            resLock.lock()
            apps[i] = entry
            done += 1
            let d = done
            resLock.unlock()
            self.setStatus(["message": "Programme: \(d) / \(cands.count)", "progress": Double(d) / Double(max(1, cands.count))])
        }
        return apps.compactMap { $0 }.sorted {
            (($0["s"] as! Int64) + ($0["rs"] as! Int64)) > (($1["s"] as! Int64) + ($1["rs"] as! Int64))
        }
    }

    // ---------- Duplikate ----------

    struct Cancelled: Error {}

    func hashFile(_ path: String, limit: Int?) throws -> String {
        guard let fh = FileHandle(forReadingAtPath: path) else { throw Cancelled() }
        defer { try? fh.close() }
        var h = SHA256()
        var read = 0
        while true {
            if cancel { throw Cancelled() }
            let n = limit == nil ? (1 << 20) : min(1 << 20, limit! - read)
            if n <= 0 { break }
            let chunk: Data? = try autoreleasepool { try fh.read(upToCount: n) }
            guard let d = chunk, !d.isEmpty else { break }
            h.update(data: d)
            read += d.count
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func findDuplicates() -> [[String: Any]] {
        let groups = sizeGroups.filter { $0.value.count > 1 }.sorted { $0.key > $1.key }
        let work = groups.reduce(Int64(0)) { $0 + $1.key * Int64($1.value.count) }
        setStatus(["phase": "dups", "message": "Suche doppelte Dateien …", "progress": 0.0])
        var done: Int64 = 0
        let PART = 64 * 1024
        func prog(_ n: Int64, _ p: String) {
            done += n
            tick(p, progress: min(1.0, Double(done) / Double(max(1, work))))
        }
        var result = [[String: Any]]()
        for (size, files) in groups {
            if cancel { break }
            var byPart = [String: [(String, Int)]]()
            for (p, m) in files {
                guard let k = try? hashFile(p, limit: PART) else { continue }
                byPart[k, default: []].append((p, m))
                prog(min(size, Int64(PART)), p)
            }
            for sub in byPart.values where sub.count >= 2 {
                var final = [String: [(String, Int)]]()
                if size <= Int64(PART) { final["x"] = sub } else {
                    for (p, m) in sub {
                        guard let k = try? hashFile(p, limit: nil) else { continue }
                        final[k, default: []].append((p, m))
                        prog(size - Int64(PART), p)
                    }
                }
                for same in final.values where same.count > 1 {
                    let e = fileExt(same[0].0)
                    result.append([
                        "size": size, "c": EXT_CAT[e] ?? CAT_OTHER, "waste": size * Int64(same.count - 1),
                        "files": same.sorted { $0.1 < $1.1 }.map { ["p": $0.0, "m": $0.1] },
                    ])
                }
            }
        }
        result.sort { ($0["waste"] as! Int64) > ($1["waste"] as! Int64) }
        return Array(result.prefix(3000))
    }

    // ---------- Ähnliche Bilder ----------

    func findSimilar() -> [[String: Any]] {
        let imgs = Array(images.prefix(30000))
        setStatus(["phase": "similar", "message": "Vergleiche Bilder …", "progress": 0.0])
        var hashes = [UInt64?](repeating: nil, count: imgs.count)
        let l = NSLock()
        var done = 0
        DispatchQueue.concurrentPerform(iterations: imgs.count) { i in
            if self.cancel { return }
            let h = autoreleasepool { imageDHash(imgs[i].0) }
            l.lock()
            hashes[i] = h
            done += 1
            let d = done
            l.unlock()
            if d % 25 == 0 { self.setStatus(["message": imgs[i].0, "progress": Double(d) / Double(max(1, imgs.count))]) }
        }
        var list = [(String, Int64, UInt64)]()
        for (i, h) in hashes.enumerated() {
            if let v = h, v != 0, v != UInt64.max { list.append((imgs[i].0, imgs[i].1, v)) }
        }
        return groupSimilar(list)
    }

    // ---------- Aufräum-Tipps ----------

    func childrenSizes(_ path: String, limit: Int = 12) -> [[String: Any]] {
        var out = [[String: Any]]()
        if let kids = dirChildren[path] {
            for k in kids { out.append(["p": k, "s": dirSizes[k] ?? 0]) }
        } else if let names = try? FileManager.default.contentsOfDirectory(atPath: path) {
            for n in names {
                let p = joinPath(path, n)
                var st = stat()
                if lstat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK { continue }
                out.append(["p": p, "s": lookupSize(p)])
            }
        }
        out.sort { ($0["s"] as! Int64) > ($1["s"] as! Int64) }
        return Array(out.prefix(limit))
    }

    func makeTips() -> [[String: Any]] {
        let L = joinPath(HOME, "Library")
        var tips = [[String: Any]]()
        let MB: Int64 = 1_000_000
        func add(_ id: String, _ title: String, _ path: String?, _ text: String, kind: String = "info", children: Bool = false,
                 cmd: String? = nil, size: Int64? = nil, items: [[String: Any]]? = nil, minSize: Int64 = 0, open: String? = nil) {
            if let p = path, !exists(p) { return }
            let s = size ?? (path.map { lookupSize($0) } ?? 0)
            if s < minSize { return }
            var t: [String: Any] = ["id": id, "title": title, "p": nul(path), "s": s, "text": text, "kind": kind, "cmd": nul(cmd)]
            if children, let p = path { t["items"] = childrenSizes(p) }
            if let it = items { t["items"] = it }
            if let o = open { t["open"] = o }
            tips.append(t)
        }
        add("trash", "Papierkorb", joinPath(HOME, ".Trash"), "Dateien im Papierkorb belegen weiterhin Platz, bis du ihn leerst.", kind: "trash")
        add("downloads", "Downloads-Ordner", joinPath(HOME, "Downloads"),
            "Hier sammeln sich oft alte Installer, ZIPs und doppelte Dateien. Unten die größten Einträge.", kind: "items", children: true)
        if !installers.isEmpty {
            let sorted = installers.sorted { ($0["s"] as! Int64) > ($1["s"] as! Int64) }
            add("installers", "Installationsdateien (.dmg / .pkg / .iso)", nil,
                "Nach der Installation eines Programms wird die Installationsdatei nicht mehr gebraucht.",
                kind: "items", size: sorted.reduce(Int64(0)) { $0 + ($1["s"] as! Int64) }, items: Array(sorted.prefix(15)))
        }
        add("caches", "App-Caches (~/Library/Caches)", joinPath(L, "Caches"),
            "Zwischenspeicher von Programmen. Kann gelöscht werden – die Apps legen ihn bei Bedarf neu an. Am besten vorher die betroffene App beenden. Nach dem Löschen kann eine App beim ersten Start etwas langsamer sein.",
            kind: "items", children: true, minSize: 50 * MB)
        add("logs", "Protokolldateien (~/Library/Logs)", joinPath(L, "Logs"),
            "Log-Dateien von Programmen. Werden meist nicht mehr gebraucht.", kind: "items", children: true, minSize: 50 * MB)
        add("ios-backup", "iPhone-/iPad-Backups", joinPath(L, "Application Support/MobileSync/Backup"),
            "Lokale Geräte-Backups können sehr groß sein. Verwalte sie am sichersten im Finder: iPhone in der Seitenleiste wählen → „Backups verwalten…“. Lösche nur Backups von Geräten, die du nicht mehr hast oder die per iCloud gesichert sind.",
            kind: "reveal", minSize: 1)
        add("xcode-derived", "Xcode DerivedData", joinPath(L, "Developer/Xcode/DerivedData"),
            "Build-Zwischenergebnisse von Xcode. Kann komplett gelöscht werden.", kind: "items", children: true, minSize: 1)
        add("xcode-archives", "Xcode Archives", joinPath(L, "Developer/Xcode/Archives"),
            "Alte App-Archive. Nur behalten, was du noch für Symbolisierung/Releases brauchst.", kind: "items", children: true, minSize: 1)
        add("xcode-devsupport", "Xcode iOS DeviceSupport", joinPath(L, "Developer/Xcode/iOS DeviceSupport"),
            "Debug-Symbole für ältere iOS-Versionen. Alte Versionen können weg.", kind: "items", children: true, minSize: 1)
        add("simulators", "iOS-Simulatoren", joinPath(L, "Developer/CoreSimulator"),
            "Simulator-Geräte. Nicht mehr verfügbare löschst du sicher mit:", kind: "cmd", cmd: "xcrun simctl delete unavailable", minSize: 500 * MB)
        add("mail-dl", "Mail-Anhänge (Mail Downloads)", joinPath(L, "Containers/com.apple.mail/Data/Library/Mail Downloads"),
            "Geöffnete Mail-Anhänge werden hier zwischengespeichert und können gelöscht werden.", kind: "items", children: true, minSize: 10 * MB)
        add("mail", "Apple Mail Postfächer", joinPath(L, "Mail"),
            "Mails mit großen Anhängen belegen viel Platz. In Mail: große Mails suchen und Anhänge entfernen (E-Mail → Anhänge entfernen). Diesen Ordner NICHT manuell löschen.",
            kind: "info", minSize: 500 * MB)
        add("brew", "Homebrew-Cache", joinPath(L, "Caches/Homebrew"),
            "Heruntergeladene Pakete von Homebrew. Aufräumen mit:", kind: "cmd", cmd: "brew cleanup --prune=all", minSize: 1)
        for (p, t, c) in [(joinPath(HOME, ".npm"), "npm-Cache", "npm cache clean --force"),
                          (joinPath(L, "Caches/Yarn"), "Yarn-Cache", "yarn cache clean"),
                          (joinPath(L, "Caches/pip"), "pip-Cache", "pip cache purge"),
                          (joinPath(HOME, ".gradle/caches"), "Gradle-Cache", "rm -rf ~/.gradle/caches"),
                          (joinPath(L, "Caches/CocoaPods"), "CocoaPods-Cache", "pod cache clean --all")] {
            add("dev-" + t, t, p, "Entwickler-Cache, wird bei Bedarf neu geladen. Aufräumen mit:", kind: "cmd", cmd: c, minSize: 100 * MB)
        }
        add("docker", "Docker-Daten", joinPath(L, "Containers/com.docker.docker"),
            "Docker-Images und Container. Ungenutzte Daten entfernen mit:", kind: "cmd", cmd: "docker system prune -a", minSize: 1000 * MB)
        if !nodeModules.isEmpty {
            let nm = nodeModules.sorted { ($0["s"] as! Int64) > ($1["s"] as! Int64) }
            add("node_modules", "node_modules-Ordner (JavaScript-Projekte)", nil,
                "Abhängigkeiten von JavaScript-Projekten. Lassen sich jederzeit mit „npm install“ wiederherstellen – bei alten Projekten löschen.",
                kind: "items", size: nm.reduce(Int64(0)) { $0 + ($1["s"] as! Int64) }, items: Array(nm.prefix(15)), minSize: 200 * MB)
        }
        for p in ["/Library/Application Support/GarageBand", "/Library/Application Support/Logic", "/Library/Audio/Apple Loops"] {
            add("gb-" + p, "Musik-Sounds: " + baseName(p), p,
                "Zusatz-Sounds von GarageBand/Logic. Wenn du die Apps nicht nutzt: App löschen und diesen Ordner (braucht Admin-Passwort) im Finder entfernen.",
                kind: "reveal", minSize: 500 * MB)
        }
        for it in top where (it["p"] as! String).hasSuffix(".photoslibrary") {
            let p = it["p"] as! String
            add("photos-" + p, "Fotos-Mediathek", p,
                "Die Fotos-App findet Duplikate selbst: Fotos → Seitenleiste „Duplikate“. Mit iCloud-Fotos kannst du unter Fotos → Einstellungen → iCloud „Mac-Speicher optimieren“ wählen – dann bleiben nur kleine Vorschauen lokal.",
                kind: "reveal", size: it["s"] as? Int64)
        }
        let snaps = runTool("/usr/bin/tmutil", ["listlocalsnapshots", "/"]).split(separator: "\n").filter { $0.contains("com.apple") }
        if !snaps.isEmpty {
            tips.append(["id": "snapshots", "title": "Lokale Time-Machine-Schnappschüsse", "p": NSNull(), "s": 0, "kind": "cmd",
                         "cmd": "tmutil thinlocalsnapshots / 999999999999 4",
                         "text": "\(snaps.count) lokale Schnappschüsse gefunden. macOS löscht sie automatisch, wenn Platz knapp wird – sie können aber die Anzeige „belegt“ aufblähen. Manuell ausdünnen (im Terminal) mit:"])
        }
        tips.append(["id": "icloud", "title": "iCloud Drive: Mac-Speicher optimieren", "p": NSNull(), "s": 0, "kind": "settings", "cmd": NSNull(),
                     "text": "Systemeinstellungen → Apple-ID → iCloud → iCloud Drive → „Mac-Speicher optimieren“. Selten genutzte Dateien bleiben dann nur in der Cloud.",
                     "open": "icloud"])
        tips.append(["id": "storage", "title": "macOS-Speicherverwaltung", "p": NSNull(), "s": 0, "kind": "settings", "cmd": NSNull(),
                     "text": "Apples eigene Übersicht: Systemeinstellungen → Allgemein → Speicher. Dort kannst du u. a. „Papierkorb automatisch leeren“ aktivieren.",
                     "open": "storage"])
        tips.sort { (($0["s"] as? Int64) ?? Int64(($0["s"] as? Int) ?? 0)) > (($1["s"] as? Int64) ?? Int64(($1["s"] as? Int) ?? 0)) }
        return tips
    }

    // ---------- Ansichten für die Oberfläche ----------

    func isDeleted(_ p: String) -> Bool {
        if deleted.isEmpty { return false }
        var cur = p
        while true {
            if deleted.contains(cur) { return true }
            let par = parentDir(cur)
            if par == cur || par.isEmpty { return false }
            cur = par
        }
    }

    func filteredResults() -> [String: Any] {
        lock.lock()
        let r0 = results
        lock.unlock()
        guard var r = r0 else { return [:] }
        if deleted.isEmpty { return r }
        let nd: ([String: Any]) -> Bool = { !self.isDeleted($0["p"] as! String) }
        r["top_files"] = (r["top_files"] as! [[String: Any]]).filter(nd)
        r["installers"] = (r["installers"] as! [[String: Any]]).filter(nd)
        r["apps"] = (r["apps"] as! [[String: Any]]).filter(nd).map { a -> [String: Any] in
            var a = a
            a["related"] = (a["related"] as! [[String: Any]]).filter(nd)
            return a
        }
        for key in ["dups", "similar"] {
            var groups = [[String: Any]]()
            for g in r[key] as! [[String: Any]] {
                let files = (g["files"] as! [[String: Any]]).filter(nd)
                if files.count > 1 {
                    var g2 = g
                    g2["files"] = files
                    if let size = g["size"] as? Int64 { g2["waste"] = size * Int64(files.count - 1) }
                    groups.append(g2)
                }
            }
            r[key] = groups
        }
        r["tips"] = (r["tips"] as! [[String: Any]]).map { t -> [String: Any] in
            var t = t
            if let items = t["items"] as? [[String: Any]] { t["items"] = items.filter(nd) }
            if let p = t["p"] as? String, let s = dirSizes[p] { t["s"] = s }
            return t
        }
        return r
    }

    func folderView(_ p0: String) -> [String: Any] {
        let p = p0.isEmpty ? root : p0
        guard let size = dirSizes[p] else { return ["path": p, "missing": true] }
        var kids = [[String: Any]]()
        for k in dirChildren[p] ?? [] where !deleted.contains(k) {
            kids.append(["p": k, "s": dirSizes[k] ?? 0, "pkg": pkgDirs.contains(k),
                         "deep": dirChildren[k] == nil && !pkgDirs.contains(k)])
        }
        kids.sort { ($0["s"] as! Int64) > ($1["s"] as! Int64) }
        var files = top.filter { parentDir($0["p"] as! String) == p && !($0["pkg"] as! Bool) && !deleted.contains($0["p"] as! String) }
        files.sort { ($0["s"] as! Int64) > ($1["s"] as! Int64) }
        let direct = dirFiles[p] ?? (0, 0)
        return ["path": p, "size": size, "children": kids, "files": Array(files.prefix(30)),
                "direct": ["s": direct.0, "n": direct.1], "parent": p == root ? (NSNull() as Any) : (parentDir(p) as Any), "root": root]
    }

    func knownSize(_ p: String) -> Int64 {
        if let s = dirSizes[p] { return s }
        var st = stat()
        guard lstat(p, &st) == 0 else { return 0 }
        if (st.st_mode & S_IFMT) == S_IFDIR { return diskSize(p).0 }
        return Int64(st.st_blocks) * 512
    }

    func subtractSize(_ p: String, _ size: Int64) {
        dirSizes.removeValue(forKey: p)
        var par = parentDir(p)
        if var kids = dirChildren[par], let i = kids.firstIndex(of: p) {
            kids.remove(at: i)
            dirChildren[par] = kids
        } else if let f = dirFiles[par] {
            dirFiles[par] = (max(0, f.0 - size), max(0, f.1 - 1))
        }
        while !par.isEmpty && par != parentDir(par) {
            if let s = dirSizes[par] { dirSizes[par] = max(0, s - size) }
            par = parentDir(par)
        }
        if let s = dirSizes[par] { dirSizes[par] = max(0, s - size) }
    }
}

// MARK: - System / Leistung

func systemInfo() -> [String: Any] {
    var info: [String: Any] = ["mac": true]
    if let v = try? URL(fileURLWithPath: HOME).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
       let total = v.volumeTotalCapacity, let free = v.volumeAvailableCapacityForImportantUsage {
        info["disk"] = ["total": Int64(total), "used": Int64(total) - free, "free": free]
    }
    let pi = ProcessInfo.processInfo
    info["cpus"] = pi.activeProcessorCount
    var loads = [Double](repeating: 0, count: 3)
    if getloadavg(&loads, 3) == 3 { info["load"] = loads }
    let v = pi.operatingSystemVersion
    info["os"] = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    info["mem_total"] = Int64(pi.physicalMemory)

    let vm = runTool("/usr/bin/vm_stat", [])
    var ps: Int64 = 4096
    if let r = vm.range(of: "page size of "), let end = vm[r.upperBound...].firstIndex(of: " ") {
        ps = Int64(vm[r.upperBound..<end]) ?? 4096
    }
    var pages = [String: Int64]()
    for line in vm.split(separator: "\n").dropFirst() {
        let parts = line.split(separator: ":", maxSplits: 1)
        if parts.count == 2 {
            let val = parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if let n = Int64(val) { pages[parts[0].trimmingCharacters(in: .whitespaces)] = n * ps }
        }
    }
    info["mem"] = [
        "wired": pages["Pages wired down"] ?? 0, "active": pages["Pages active"] ?? 0,
        "inactive": pages["Pages inactive"] ?? 0, "compressed": pages["Pages occupied by compressor"] ?? 0,
        "free": (pages["Pages free"] ?? 0) + (pages["Pages speculative"] ?? 0),
    ]
    var sw = xsw_usage()
    var swSize = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &sw, &swSize, nil, 0) == 0 { info["swap_used"] = Int64(sw.xsu_used) }
    let mp = runTool("/usr/bin/memory_pressure", ["-Q"])
    if let r = mp.range(of: "free percentage:") {
        let rest = mp[r.upperBound...].trimmingCharacters(in: .whitespaces)
        if let n = Int(rest.prefix { $0.isNumber }) { info["mem_free_pct"] = n }
    }
    var tv = timeval()
    var tvSize = MemoryLayout<timeval>.size
    if sysctlbyname("kern.boottime", &tv, &tvSize, nil, 0) == 0 && tv.tv_sec > 0 {
        info["uptime"] = Date().timeIntervalSince1970 - Double(tv.tv_sec)
    }

    // Prozesse – nach App zusammengefasst
    var apps = [String: (cpu: Double, rss: Int64, n: Int)]()
    var nproc = 0
    for line in runTool("/bin/ps", ["-Ao", "pid=,pcpu=,rss=,comm="]).split(separator: "\n") {
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count == 4, let cpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")), let rss = Int64(parts[2]) else { continue }
        let comm = String(parts[3])
        var app = baseName(comm)
        if let r = comm.range(of: ".app/") {
            app = baseName(String(comm[..<r.lowerBound]))
        }
        let o = apps[app] ?? (0, 0, 0)
        apps[app] = (o.cpu + cpu, o.rss + rss * 1024, o.n + 1)
        nproc += 1
    }
    let al: [[String: Any]] = apps.map { ["app": $0.key, "cpu": ($0.value.cpu * 10).rounded() / 10, "rss": $0.value.rss, "n": $0.value.n] }
    info["by_cpu"] = Array(al.sorted { ($0["cpu"] as! Double) > ($1["cpu"] as! Double) }.prefix(15))
    info["by_mem"] = Array(al.sorted { ($0["rss"] as! Int64) > ($1["rss"] as! Int64) }.prefix(15))
    info["nproc"] = nproc

    var agents = [[String: Any]]()
    for (d, scope) in [(joinPath(HOME, "Library/LaunchAgents"), "Benutzer"), ("/Library/LaunchAgents", "Alle Benutzer"), ("/Library/LaunchDaemons", "System-Dienst")] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
        for n in names.sorted() where n.hasSuffix(".plist") {
            let p = joinPath(d, n)
            var item: [String: Any] = ["p": p, "scope": scope, "label": String(n.dropLast(6)), "prog": "", "disabled": false]
            if let pl = NSDictionary(contentsOfFile: p) as? [String: Any] {
                if let l = pl["Label"] as? String { item["label"] = l }
                if let prog = pl["Program"] as? String { item["prog"] = prog }
                else if let args = pl["ProgramArguments"] as? [String], let f = args.first { item["prog"] = f }
                item["disabled"] = pl["Disabled"] as? Bool ?? false
            }
            agents.append(item)
        }
    }
    info["agents"] = agents
    return info
}

// MARK: - Dateiaktionen

let PROTECTED: Set<String> = {
    var s: Set<String> = [HOME, "/Applications"]
    for d in ["Library", "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Applications", ".Trash",
              "Public", "Library/Mobile Documents", "Library/CloudStorage"] { s.insert(joinPath(HOME, d)) }
    return s
}()

func pathAllowed(_ p0: String) -> Bool {
    let p = (p0 as NSString).standardizingPath
    if PROTECTED.contains(p) { return false }
    if !(p.hasPrefix(HOME + "/") || p.hasPrefix("/Applications/")) { return false }
    let lib = joinPath(HOME, "Library") + "/"
    if p.hasPrefix(lib) && !p.dropFirst(lib.count).contains("/") { return false }
    return true
}

func appleScriptString(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

/// Legt Dateien über den Finder in den Papierkorb (dann funktioniert „Zurücklegen“).
/// Muss im Haupt-Thread laufen.
func moveToTrash(_ paths: [String]) -> ([String], [[String: Any]]) {
    var ok = [String](), failed = [[String: Any]](), todo = [String]()
    for p0 in paths {
        let p = (p0 as NSString).standardizingPath
        if !pathAllowed(p) { failed.append(["p": p, "err": "Geschützter Ort – wird aus Sicherheitsgründen nicht gelöscht."]) }
        else if !lexists(p) { ok.append(p) }
        else { todo.append(p) }
    }
    var i = 0
    while i < todo.count {
        let chunk = todo[i..<min(i + 100, todo.count)]
        let list = chunk.map(appleScriptString).joined(separator: ", ")
        let src = """
        set L to {\(list)}
        repeat with p in L
          try
            tell application "Finder" to delete ((POSIX file (contents of p)) as alias)
          end try
        end repeat
        """
        var err: NSDictionary?
        _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
        i += 100
    }
    for p in todo {
        if !lexists(p) { ok.append(p); continue }
        // Ersatzweg, falls der Finder nicht gesteuert werden darf
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)
            ok.append(p)
        } catch {
            failed.append(["p": p, "err": error.localizedDescription])
        }
    }
    return (ok, failed)
}

func thumbnailJPEG(_ path: String) -> Data? {
    guard IMAGE_EXT.contains(fileExt(path)),
          let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 320,
        kCGImageSourceCreateThumbnailWithTransform: true,
    ]
    guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return data as Data
}

// MARK: - Schnittstelle zur Oberfläche

let SCANNER = Scanner()
let thumbCache = NSCache<NSString, NSData>()

func queryItems(_ path: String) -> (String, [String: String]) {
    guard let comps = URLComponents(string: "x://x" + path) else { return (path, [:]) }
    var q = [String: String]()
    for it in comps.queryItems ?? [] { q[it.name] = it.value ?? "" }
    return (comps.path, q)
}

/// Beantwortet einen Aufruf der Oberfläche. `reply` wird im Haupt-Thread aufgerufen.
func handleAPI(_ fullPath: String, _ body: [String: Any], reply: @escaping (Any) -> Void) {
    let (path, q) = queryItems(fullPath)
    let onMain: Set<String> = ["/api/trash", "/api/reveal", "/api/open", "/api/empty-trash", "/api/quit"]
    let work: () -> Any = {
        switch path {
        case "/api/ping": return ["ok": true, "app": true]
        case "/api/status": return SCANNER.getStatus()
        case "/api/results": return SCANNER.filteredResults()
        case "/api/folder": return SCANNER.folderView(q["p"] ?? "")
        case "/api/system": return systemInfo()
        case "/api/scan": return ["started": SCANNER.start(body)]
        case "/api/cancel": SCANNER.cancel = true; return ["ok": true]
        case "/api/trash":
            let paths = (body["paths"] as? [Any] ?? []).compactMap { $0 as? String }
            var sizes = [String: Int64]()
            for p in paths { sizes[(p as NSString).standardizingPath] = SCANNER.knownSize(p) }
            let (ok, failed) = moveToTrash(paths)
            var freed: Int64 = 0
            for p in ok {
                SCANNER.deleted.insert(p)
                freed += sizes[p] ?? 0
                SCANNER.subtractSize(p, sizes[p] ?? 0)
            }
            return ["ok": ok, "failed": failed, "freed": freed]
        case "/api/reveal":
            if let p = body["path"] as? String, lexists(p) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
            }
            return ["ok": true]
        case "/api/open":
            let what = body["what"] as? String ?? ""
            let urls: [String: String] = [
                "storage": "x-apple.systempreferences:com.apple.settings.Storage",
                "loginitems": "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
                "icloud": "x-apple.systempreferences:com.apple.preferences.AppleIDPrefPane",
            ]
            if what == "activity" {
                for p in ["/System/Applications/Utilities/Activity Monitor.app", "/Applications/Utilities/Activity Monitor.app"] where exists(p) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: p)); break
                }
            } else if what == "trash" {
                NSWorkspace.shared.open(URL(fileURLWithPath: joinPath(HOME, ".Trash")))
            } else if let u = urls[what], let url = URL(string: u) {
                NSWorkspace.shared.open(url)
            }
            return ["ok": true]
        case "/api/empty-trash":
            var err: NSDictionary?
            _ = NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(&err)
            return ["ok": err == nil]
        case "/api/quit":
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return ["ok": true]
        default:
            return ["__error": "unbekannter Aufruf: " + path]
        }
    }
    if onMain.contains(path) {
        DispatchQueue.main.async { reply(work()) }
    } else {
        DispatchQueue.global(qos: .userInitiated).async {
            let r = work()
            DispatchQueue.main.async { reply(r) }
        }
    }
}

final class Bridge: NSObject, WKScriptMessageHandlerWithReply, WKURLSchemeHandler, WKUIDelegate, WKNavigationDelegate {
    var active = Set<ObjectIdentifier>()

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let d = message.body as? [String: Any], let path = d["path"] as? String else {
            replyHandler(toJSON(["__error": "ungültiger Aufruf"]), nil)
            return
        }
        let body = d["body"] as? [String: Any] ?? [:]
        handleAPI(path, body) { result in replyHandler(toJSON(result), nil) }
    }

    // Liefert die Oberfläche und Vorschaubilder aus (Adresse aufraeumer://app/...)
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task as AnyObject)
        active.insert(id)
        guard let url = task.request.url else { return }
        let (path, q) = queryItems(url.path + (url.query.map { "?" + $0 } ?? ""))
        func finish(_ status: Int, _ data: Data, _ type: String) {
            guard self.active.contains(id) else { return }
            self.active.remove(id)
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": type, "Content-Length": "\(data.count)", "Cache-Control": "no-store"])!
            task.didReceive(resp)
            task.didReceive(data)
            task.didFinish()
        }
        if path == "/api/thumb" {
            let p = q["p"] ?? ""
            if let cached = thumbCache.object(forKey: p as NSString) { finish(200, cached as Data, "image/jpeg"); return }
            DispatchQueue.global(qos: .utility).async {
                let data = thumbnailJPEG(p)
                DispatchQueue.main.async {
                    if let d = data { thumbCache.setObject(d as NSData, forKey: p as NSString); finish(200, d, "image/jpeg") }
                    else { finish(404, Data(), "text/plain") }
                }
            }
            return
        }
        if let html = Bundle.main.url(forResource: "oberflaeche", withExtension: "html"), let data = try? Data(contentsOf: html) {
            finish(200, data, "text/html; charset=utf-8")
        } else {
            finish(404, Data("Oberfläche fehlt".utf8), "text/plain; charset=utf-8")
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        active.remove(ObjectIdentifier(task as AnyObject))
    }

    // Nur die eigene Oberfläche anzeigen – fremde Links (falls je vorhanden) im Standard-Browser öffnen
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let u = action.request.url, u.scheme != "aufraeumer" && u.scheme != "about" {
            NSWorkspace.shared.open(u)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Abbrechen")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    let bridge = Bridge()

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(bridge, forURLScheme: "aufraeumer")
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "api")
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 860), configuration: config)
        webView.uiDelegate = bridge
        webView.navigationDelegate = bridge
        webView.autoresizingMask = [.width, .height]

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Mac-Aufräumer"
        window.minSize = NSSize(width: 760, height: 520)
        window.contentView = webView
        window.center()
        window.setFrameAutosaveName("Hauptfenster")
        window.makeKeyAndOrderFront(nil)
        webView.load(URLRequest(url: URL(string: "aufraeumer://app/index.html")!))
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ note: Notification) { SCANNER.cancel = true }

    @objc func reload(_ sender: Any?) { webView.reload() }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Über Mac-Aufräumer", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Mac-Aufräumer ausblenden", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: "Andere ausblenden", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Mac-Aufräumer beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Bearbeiten")
        edit.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let view = NSMenu(title: "Darstellung")
        let rl = view.addItem(withTitle: "Neu laden", action: #selector(reload(_:)), keyEquivalent: "r")
        rl.target = self
        viewItem.submenu = view

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let win = NSMenu(title: "Fenster")
        win.addItem(withTitle: "Im Dock ablegen", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Zoomen", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(withTitle: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

// Selbsttest ohne Fenster (für den automatischen Build): Mac-Aufraeumer --selbsttest ORDNER
let cliArgs = CommandLine.arguments
if cliArgs.count >= 3 && cliArgs[1] == "--selbsttest" {
    SCANNER.run(["root": cliArgs[2], "similar": true, "include_library": true, "min_dup_kb": 1])
    let r = SCANNER.filteredResults()
    let dups = (r["dups"] as? [[String: Any]]) ?? []
    let sim = (r["similar"] as? [[String: Any]]) ?? []
    let top = ((r["top_files"] as? [[String: Any]]) ?? []).prefix(5).map { "\($0["s"] ?? 0) \($0["c"] ?? "") \($0["p"] ?? "")" }
    print("STATUS:", toJSON(SCANNER.getStatus()))
    print("DATEIEN:", r["files"] ?? -1, "GESAMT:", r["total"] ?? -1)
    print("KATEGORIEN:", toJSON(r["categories"] ?? []))
    print("TOP:", top.joined(separator: " | "))
    print("DUPLIKATE:", dups.count, toJSON(dups.map { ($0["files"] as? [[String: Any]] ?? []).map { $0["p"] ?? "" } }))
    print("AEHNLICH:", sim.count, toJSON(sim.map { ($0["files"] as? [[String: Any]] ?? []).map { $0["p"] ?? "" } }))
    print("APPS:", ((r["apps"] as? [Any]) ?? []).count, "TIPPS:", ((r["tips"] as? [Any]) ?? []).count)
    print("ORDNER:", toJSON(SCANNER.folderView(cliArgs[2])["children"] ?? []).prefix(300))
    let sys = systemInfo()
    print("SYSTEM:", toJSON(["disk": sys["disk"] ?? NSNull(), "mem": sys["mem"] ?? NSNull(), "mem_free_pct": sys["mem_free_pct"] ?? NSNull(),
                             "swap": sys["swap_used"] ?? NSNull(), "uptime": sys["uptime"] ?? NSNull(), "nproc": sys["nproc"] ?? NSNull(),
                             "agents": (sys["agents"] as? [Any])?.count ?? -1, "top_mem": (sys["by_mem"] as? [Any])?.prefix(3).map { $0 } ?? []]))
    if let img = cliArgs.dropFirst(3).first {
        print("VORSCHAU:", thumbnailJPEG(img)?.count ?? -1, "Bytes, DHASH:", imageDHash(img).map { String($0, radix: 16) } ?? "nil")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
