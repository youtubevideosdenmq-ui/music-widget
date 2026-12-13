import Cocoa
import SwiftUI

// MARK: - Music bridge (AppleScript)
enum Src: String { case music, spotify }

final class MusicBridge {
    /// "auto" | "music" | "spotify" — chosen in the menu bar
    static var pref: String { get { UserDefaults.standard.string(forKey: "source") ?? "auto" } set { UserDefaults.standard.set(newValue, forKey: "source") } }
    static var source: Src = .music
    static var appName: String { source == .spotify ? "Spotify" : "Music" }
    static let spotifyInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
    static let q = DispatchQueue(label: "music.applescript", qos: .userInitiated)
    static func run(_ src: String) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        let r = NSAppleScript(source: src)?.executeAndReturnError(&err)
        return err == nil ? r : nil
    }
    static func cmd(_ c: String) { _ = run("tell application \"\(appName)\" to \(c)") }
    static func infoMusic() -> TrackInfo? {
        let src = """
        if application "Music" is not running then return ""
        tell application "Music"
          if player state is stopped then return "stopped"
          set t to current track
          set r to (player state as string) & "~#~" & (name of t) & "~#~" & (artist of t) & "~#~" & (album of t) & "~#~" & ((duration of t) as string) & "~#~" & ((player position) as string)
          try
            set cp to current playlist
            set ix to index of t
            set nt to track (ix + 1) of cp
            set r to r & "~#~" & (name of nt) & "~#~" & (artist of nt) & "~#~" & (album of nt) & "~#~" & ((duration of nt) as string)
          end try
          return r
        end tell
        """
        guard let str = run(src)?.stringValue, !str.isEmpty, str != "stopped" else { return nil }
        let p = str.components(separatedBy: "~#~")
        guard p.count >= 6 else { return nil }
        let num = { (x: String) in Double(x.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        var ti = TrackInfo(state: p[0], name: p[1], artist: p[2], album: p[3], dur: num(p[4]), pos: num(p[5]), next: nil)
        if p.count >= 10 { ti.next = (p[6], p[7], p[8], num(p[9])) }
        return ti
    }
    static func infoSpotify() -> TrackInfo? {
        guard spotifyInstalled else { return nil }
        let src = """
        if application "Spotify" is not running then return ""
        tell application "Spotify"
          if player state is stopped then return "stopped"
          set t to current track
          return (player state as string) & "~#~" & (name of t) & "~#~" & (artist of t) & "~#~" & (album of t) & "~#~" & (((duration of t) / 1000) as string) & "~#~" & ((player position) as string)
        end tell
        """
        guard let str = run(src)?.stringValue, !str.isEmpty, str != "stopped" else { return nil }
        let p = str.components(separatedBy: "~#~")
        guard p.count >= 6 else { return nil }
        let num = { (x: String) in Double(x.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return TrackInfo(state: p[0], name: p[1], artist: p[2], album: p[3], dur: num(p[4]), pos: num(p[5]), next: nil)
    }
    /// Picks the player: the one chosen in the menu, or (auto) whichever is playing right now.
    static func info() -> TrackInfo? {
        switch pref {
        case "music": source = .music; return infoMusic()
        case "spotify": source = .spotify; return infoSpotify()
        default:
            let m = infoMusic(), sp = infoSpotify()
            if sp?.state == "playing" && m?.state != "playing" { source = .spotify; return sp }
            if m?.state == "playing" { source = .music; return m }
            if source == .spotify, let sp { return sp }
            if let m { source = .music; return m }
            if let sp { source = .spotify; return sp }
            return nil
        }
    }
    static func list(_ src: String) -> [String] {
        guard let d = run(src) else { return [] }
        if d.numberOfItems == 0 { return d.stringValue.map { [$0] } ?? [] }
        return (1...d.numberOfItems).map { d.atIndex($0)?.stringValue ?? "" }
    }
    static func playlists() -> [(id: String, name: String)] {
        let ids = list("tell application \"Music\" to get persistent ID of every user playlist whose special kind is none")
        let names = list("tell application \"Music\" to get name of every user playlist whose special kind is none")
        return Array(zip(ids, names)).map { (id: $0.0, name: $0.1) }
    }
    static func tracks(_ pid: String) -> [(name: String, artist: String)] {
        let pl = "(first user playlist whose persistent ID is \"\(pid)\")"
        let n = list("tell application \"Music\" to get name of every track of \(pl)")
        let a = list("tell application \"Music\" to get artist of every track of \(pl)")
        return n.indices.map { (name: n[$0], artist: $0 < a.count ? a[$0] : "") }
    }
    static func play(_ pid: String, _ i: Int) {
        cmd("play track \(i + 1) of (first user playlist whose persistent ID is \"\(pid)\")")
    }
    static func mosaic(_ pid: String) -> NSImage? {
        let pl = "(first user playlist whose persistent ID is \"\(pid)\")"
        let cnt = min(40, Int(run("tell application \"Music\" to get count of tracks of \(pl)")?.int32Value ?? 0))
        guard cnt > 0 else { return nil }
        let albums = cnt == 1 ? [""] : list("tell application \"Music\" to get album of tracks 1 thru \(cnt) of \(pl)")
        var seen = Set<String>(), idx: [Int] = []
        for (i, a) in albums.enumerated() where !seen.contains(a) { seen.insert(a); idx.append(i + 1); if idx.count == 4 { break } }
        let imgs = idx.compactMap { i in run("tell application \"Music\" to get raw data of artwork 1 of track \(i) of \(pl)").flatMap { NSImage(data: $0.data) } }
        guard let first = imgs.first else { return nil }
        if imgs.count < 4 { return first.thumb(240) }
        let px: CGFloat = 240, h = px / 2
        let r = NSImage(size: NSSize(width: px, height: px)); r.lockFocus()
        for (n, im) in imgs.prefix(4).enumerated() {
            im.draw(in: NSRect(x: CGFloat(n % 2) * h, y: CGFloat(1 - n / 2) * h, width: h, height: h))
        }
        r.unlockFocus(); return r
    }
    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
    static func searchLibrary(_ q: String) -> [LibHit] {
        let src = """
        tell application "Music"
          set res to search library playlist 1 for "\(esc(q))" only songs
          set out to ""
          set n to 0
          repeat with t in res
            set n to n + 1
            if n > 40 then exit repeat
            set out to out & (name of t) & "~#~" & (artist of t) & "~#~" & (album of t) & "~#~" & (persistent ID of t) & "~##~"
          end repeat
          return out
        end tell
        """
        guard let str = run(src)?.stringValue else { return [] }
        return str.components(separatedBy: "~##~").compactMap { r in
            let f = r.components(separatedBy: "~#~"); return f.count == 4 ? LibHit(name: f[0], artist: f[1], album: f[2], id: f[3]) : nil }
    }
    static func playID(_ id: String) { cmd("play (first track of library playlist 1 whose persistent ID is \"\(id)\")") }
    static func artwork() -> NSImage? {
        if source == .spotify {
            guard let u = run("tell application \"Spotify\" to get artwork url of current track")?.stringValue,
                  let url = URL(string: u), let d = try? Data(contentsOf: url) else { return nil }
            return NSImage(data: d)
        }
        guard let d = run("tell application \"Music\" to get raw data of artwork 1 of current track")?.data else { return nil }
        return NSImage(data: d)
    }
}

// MARK: - Lyrics (LRCLIB)
struct Line: Identifiable { let id = UUID(); let t: Double; let text: String }

enum Lyrics {
    static func parse(_ lrc: String) -> [Line] {
        var out: [Line] = []
        let re = try! NSRegularExpression(pattern: "\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]")
        for raw in lrc.components(separatedBy: "\n") {
            let ns = raw as NSString
            let ms = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = ms.last else { continue }
            let text = ns.substring(from: last.range.upperBound).trimmingCharacters(in: .whitespaces)
            for m in ms {
                let t = Double(ns.substring(with: m.range(at: 1)))! * 60 + Double(ns.substring(with: m.range(at: 2)))!
                out.append(Line(t: t, text: text.isEmpty ? "♪" : text))
            }
        }
        return out.sorted { $0.t < $1.t }
    }
    static func get(_ path: String, _ q: [URLQueryItem]) async -> Any? {
        var c = URLComponents(string: "https://lrclib.net/api/\(path)")!; c.queryItems = q
        var r = URLRequest(url: c.url!, timeoutInterval: 8); r.setValue("MusicWidget/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }
    static func fetch(name: String, artist: String, album: String, dur: Double) async -> (synced: [Line], plain: String?, raw: String?) {
        async let exact = get("get", [.init(name: "track_name", value: name), .init(name: "artist_name", value: artist),
                                      .init(name: "album_name", value: album), .init(name: "duration", value: String(Int(dur)))])
        async let byArtist = get("search", [.init(name: "track_name", value: name), .init(name: "artist_name", value: artist)])
        async let byName = get("search", [.init(name: "track_name", value: name)])
        let e = await exact as? [String: Any]
        let a = (await byArtist as? [[String: Any]]) ?? []
        let n = (await byName as? [[String: Any]]) ?? []
        let artists = artist.components(separatedBy: CharacterSet(charactersIn: "&,")).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let near = { (r: [String: Any]) in abs(((r["duration"] as? Double) ?? 0) - dur) < 8 }
        let hasSync = { (r: [String: Any]) in (r["syncedLyrics"] as? String) != nil }
        let artistOK = { (r: [String: Any]) in artists.contains { ((r["artistName"] as? String) ?? "").lowercased().contains($0) } }
        var obj: [String: Any]? = nil
        if let e, hasSync(e) { obj = e }
        if obj == nil { obj = a.first { hasSync($0) && near($0) } }
        if obj == nil { obj = a.first(where: hasSync) }
        if obj == nil { obj = n.first { hasSync($0) && near($0) && artistOK($0) } }
        if obj == nil { obj = n.first { hasSync($0) && near($0) } }
        if obj == nil { obj = e ?? a.first ?? n.first(where: artistOK) }
        let raw = obj?["syncedLyrics"] as? String
        return (raw.map(parse) ?? [], obj?["plainLyrics"] as? String, raw)
    }
    static var dir: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MusicWidgetLyrics")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }()
    static func file(_ k: String) -> URL { dir.appendingPathComponent(String(k.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }) + ".json") }
    static func diskGet(_ k: String) -> LyrRes? {
        guard let d = try? Data(contentsOf: file(k)), let o = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { return nil }
        return LyrRes(synced: o["s"].map(parse) ?? [], plain: o["p"])
    }
    static func diskPut(_ k: String, _ s: String?, _ p: String?) {
        var o: [String: String] = [:]; o["s"] = s; o["p"] = p
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: file(k)) }
    }
}

enum Catalog {
    static func search(_ q: String) async -> [CatHit] {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: q), .init(name: "entity", value: "song"), .init(name: "limit", value: "30"),
                        .init(name: "country", value: Locale.current.region?.identifier ?? "US")]
        guard let (d, _) = try? await URLSession.shared.data(from: c.url!),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { return [] }
        return rs.compactMap { r in
            guard let n = r["trackName"] as? String, let u = (r["trackViewUrl"] as? String).flatMap(URL.init(string:)) else { return nil }
            let art = (r["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100", with: "160x160")
            return CatHit(name: n, artist: r["artistName"] as? String ?? "", album: r["collectionName"] as? String ?? "", url: u, art: art.flatMap(URL.init(string:)))
        }
    }
}

// MARK: - Model
struct LibHit: Hashable { var name, artist, album, id: String }
struct CatHit: Hashable { var name, artist, album: String; var url: URL; var art: URL? }
struct LyrRes { var synced: [Line]; var plain: String? }
struct TrackInfo { var state, name, artist, album: String; var dur, pos: Double; var next: (name: String, artist: String, album: String, dur: Double)? }

@MainActor final class Player: ObservableObject {
    @Published var running = false
    @Published var playing = false
    @Published var name = ""
    @Published var artist = ""
    @Published var art: NSImage?
    @Published var dur = 1.0
    @Published var pos = 0.0          // for slider (low rate)
    @Published var cur: Int?          // current lyric line
    @Published var lines: [Line] = []
    @Published var plain: String?
    @Published var loading = false
    @Published var source: Src = .music
    @Published var browsing = false { didSet { adjustSize() } }
    @Published var searching = false { didSet { adjustSize() } }
    private var savedH: CGFloat?
    func adjustSize() {
        guard let w = NSApp.windows.first(where: { $0 is Win }) else { return }
        let f = w.frame, open = browsing || searching
        if open, f.height < 380 {
            savedH = f.height
            w.setFrame(NSRect(x: f.minX, y: f.maxY - 460, width: f.width, height: 460), display: true, animate: true)
        } else if !open, let h = savedH {
            savedH = nil
            w.setFrame(NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h), display: true, animate: true)
        }
    }
    @Published var query = "" { didSet { scheduleSearch() } }
    @Published var libHits: [LibHit] = []
    @Published var catHits: [CatHit] = []
    @Published var searchBusy = false
    private var searchGen = 0
    @Published var lyricOffset: CGFloat = 0
    @Published var userScroll: CGFloat = 0
    var contentH: CGFloat = 0, viewH: CGFloat = 0
    var lastScroll = Date.distantPast
    @Published var pls: [(id: String, name: String)] = []
    @Published var sel: (id: String, name: String)?
    @Published var trs: [(name: String, artist: String)] = []
    private var key = ""
    private var basePos = 0.0, baseDate = Date()
    private var cache: [String: LyrRes] = [:], pending: Set<String> = []
    private var polling = false

    func now(_ d: Date = Date()) -> Double { playing ? min(dur, basePos + d.timeIntervalSince(baseDate)) : basePos }

    init() {
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in Task { @MainActor in self.poll() } }
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in Task { @MainActor in self.tick() } }
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in Task { @MainActor in
            if self.playing { self.pos = self.now() } } }
        poll()
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, !self.browsing, !self.searching, !self.lines.isEmpty else { return e }
            let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 12
            let total = self.lyricOffset + self.userScroll + dy
            let maxT = self.viewH * 0.38 - 12
            let minT = self.viewH * 0.38 - self.contentH + 12
            self.userScroll = min(maxT, max(min(minT, maxT), total)) - self.lyricOffset
            self.lastScroll = Date()
            return nil
        }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in Task { @MainActor in
            if self.userScroll != 0 && Date().timeIntervalSince(self.lastScroll) > 3 {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) { self.userScroll = 0 }
            } } }
    }
    func tick() {
        guard !lines.isEmpty else { if cur != nil { cur = nil }; return }
        let t = now() + 0.15
        let c = lines.lastIndex { $0.t <= t }
        if c != cur { cur = c }
    }
    func poll() {
        guard !polling else { return }
        polling = true
        MusicBridge.q.async {
            let i = MusicBridge.info()
            DispatchQueue.main.async { self.apply(i); self.polling = false }
        }
    }
    private func apply(_ i: TrackInfo?) {
        guard let i else { running = false; playing = false; return }
        running = true
        if source != MusicBridge.source { source = MusicBridge.source; browsing = false }
        let wasPlaying = playing
        playing = i.state == "playing"
        let predicted = now()
        if !playing || !wasPlaying || abs(predicted - i.pos) > 0.25 { basePos = i.pos; baseDate = Date() }
        if !playing { pos = i.pos }
        dur = max(i.dur, 1)
        let k = i.name + "|" + i.artist
        if k != key {
            key = k; name = i.name; artist = i.artist; userScroll = 0
            basePos = i.pos; baseDate = Date(); pos = i.pos
            MusicBridge.q.async { let a = MusicBridge.artwork(); DispatchQueue.main.async { if self.key == k { self.art = a } } }
            if let r = cache[k] { lines = r.synced; plain = r.plain; loading = false }
            else { lines = []; plain = nil; loading = true; load(k, i.name, i.artist, i.album, i.dur) }
            tick()
        }
        if let n = i.next { load(n.name + "|" + n.artist, n.name, n.artist, n.album, n.dur) }   // prefetch next song
    }
    private func load(_ k: String, _ n: String, _ a: String, _ al: String, _ d: Double) {
        guard cache[k] == nil, !pending.contains(k) else { return }
        if let disk = Lyrics.diskGet(k) { cache[k] = disk; if key == k { lines = disk.synced; plain = disk.plain; loading = false; tick() }; return }
        pending.insert(k)
        Task {
            let r = await Lyrics.fetch(name: n, artist: a, album: al, dur: d)
            let res = LyrRes(synced: r.synced, plain: r.plain)
            self.pending.remove(k); self.cache[k] = res
            if !r.synced.isEmpty || r.plain != nil { Lyrics.diskPut(k, r.raw, r.plain) }
            if self.key == k { self.lines = res.synced; self.plain = res.plain; self.loading = false; self.tick() }
        }
    }
    func lineProgress(_ i: Int, at d: Date) -> Double {
        guard i < lines.count else { return 0 }
        let st = lines[i].t, en = i + 1 < lines.count ? lines[i + 1].t : st + 4
        let len = min(max(en - st, 0.5), 8) * 0.88
        return min(1, max(0, (now(d) + 0.15 - st) / len))
    }
    var current: Int? { cur }
    func act(_ c: String) { MusicBridge.q.async { MusicBridge.cmd(c); DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.poll() } } }
    func seek(_ t: Double) {
        basePos = t; baseDate = Date(); pos = t; tick()
        MusicBridge.q.async { MusicBridge.cmd("set player position to \(t)") }
    }
    func scheduleSearch() {
        searchGen += 1; let g = searchGen, q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { libHits = []; catHits = []; searchBusy = false; return }
        searchBusy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard g == self.searchGen else { return }
            if self.source == .music {
                MusicBridge.q.async { let r = MusicBridge.searchLibrary(q); DispatchQueue.main.async { if g == self.searchGen { self.libHits = r } } }
            } else { self.libHits = [] }
            Task {
                let r = await Catalog.search(q)
                if g == self.searchGen { self.catHits = r; self.searchBusy = false }
            }
        }
    }
    func playLib(_ h: LibHit) { searching = false; MusicBridge.q.async { MusicBridge.playID(h.id); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.poll() } } }
    func openCat(_ h: CatHit) {
        if source == .spotify {
            let q = (h.name + " " + h.artist).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            if let u = URL(string: "spotify:search:" + q) { NSWorkspace.shared.open(u) }
            return
        }
        var c = URLComponents(url: h.url, resolvingAgainstBaseURL: false)!; c.scheme = "music"
        NSWorkspace.shared.open(c.url ?? h.url)
    }
    func loadPlaylists() { MusicBridge.q.async { let r = MusicBridge.playlists(); DispatchQueue.main.async { self.pls = r } } }
    func open(_ pl: (id: String, name: String)) {
        sel = pl; trs = []
        MusicBridge.q.async { let r = MusicBridge.tracks(pl.id); DispatchQueue.main.async { if self.sel?.id == pl.id { self.trs = r } } }
    }
    func play(_ pid: String, _ i: Int) { MusicBridge.q.async { MusicBridge.play(pid, i); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.poll() } } }
}

// MARK: - UI
struct WidgetView: View {
    @ObservedObject var p: Player

    var cover: some View {
        Group { if let a = p.art { Image(nsImage: a).resizable() } else { Color.gray.opacity(0.3).overlay(Image(systemName: "music.note").font(.title)) } }
            .aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10))
    }
    var titles: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(p.running ? p.name : "Включите музыку в Apple Music или Spotify").font(.headline).lineLimit(1)
            Text(p.artist).font(.subheadline).opacity(0.75).lineLimit(1)
        }
    }
    var controls: some View {
        HStack(spacing: 18) {
            btn("backward.fill") { p.act("previous track") }
            btn(p.playing ? "pause.fill" : "play.fill", size: 22) { p.act("playpause") }
            btn("forward.fill") { p.act("next track") }
            if p.source == .music {
                btn(p.browsing ? "text.quote" : "music.note.list") {
                    p.searching = false
                    p.browsing.toggle(); if p.browsing && p.pls.isEmpty { p.loadPlaylists() } }
            }
            btn(p.searching ? "text.quote" : "magnifyingglass") {
                p.browsing = false; p.searching.toggle()
                if p.searching { NSApp.activate(ignoringOtherApps: true); NSApp.windows.first { $0 is Win }?.makeKeyAndOrderFront(nil) }
            }
        }
    }
    var slider: some View { Slider(value: Binding(get: { p.pos }, set: { p.seek($0) }), in: 0...p.dur).controlSize(.mini) }
    var panel: some View { Group { if p.searching { search } else if p.browsing { browser } else { lyrics } }.frame(maxHeight: .infinity) }
    var search: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").opacity(0.7)
                TextField("Песня, артист, альбом", text: Binding(get: { p.query }, set: { p.query = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 14))
                if p.searchBusy { ProgressView().controlSize(.small) }
                if !p.query.isEmpty { Button { p.query = "" } label: { Image(systemName: "xmark.circle.fill").opacity(0.6) }.buttonStyle(.plain) }
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.12)))
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if !p.libHits.isEmpty {
                        Text("В медиатеке").font(.caption.bold()).opacity(0.6).padding(.top, 4)
                        ForEach(p.libHits, id: \.self) { h in
                            hitRow(h.name, h.artist + (h.album.isEmpty ? "" : " · " + h.album), icon: "play.fill") {
                                Thumb(key: "lib#" + h.id, src: "artwork 1 of (first track of library playlist 1 whose persistent ID is \"\(h.id)\")", size: 40)
                            } action: { p.playLib(h) }
                        }
                    }
                    if !p.catHits.isEmpty {
                        Text(p.source == .spotify ? "Найти в Spotify" : "Apple Music").font(.caption.bold()).opacity(0.6).padding(.top, 6)
                        ForEach(p.catHits, id: \.self) { h in
                            hitRow(h.name, h.artist + " · " + h.album, icon: "arrow.up.forward.app") {
                                RemoteThumb(url: h.art)
                            } action: { p.openCat(h) }
                        }
                    }
                    if !p.query.isEmpty && !p.searchBusy && p.libHits.isEmpty && p.catHits.isEmpty {
                        Text("Ничего не найдено").opacity(0.6).padding(.top, 10)
                    }
                }
            }
        }
    }
    func hitRow<T: View>(_ t: String, _ sub: String, icon: String, @ViewBuilder thumb: () -> T, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                thumb()
                VStack(alignment: .leading, spacing: 1) {
                    Text(t).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(sub).font(.system(size: 11)).opacity(0.6).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: icon).font(.system(size: 11)).opacity(0.6)
            }
            .padding(6).background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.08))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Group {
                if h < 240 && !p.browsing && !p.searching {
                    // compact: cover + controls only
                    HStack(spacing: 14) {
                        cover.frame(width: h - 32)
                        VStack(alignment: .leading, spacing: 8) { titles; controls; slider }
                    }
                } else if w > h * 1.5 {
                    // wide: big cover left, lyrics right
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            cover.frame(maxWidth: min(h - 140, w * 0.35))
                            titles; controls; slider
                        }.frame(width: min(max(h - 140, 200), w * 0.38))
                        panel
                    }
                } else {
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            cover.frame(width: w > 420 ? 96 : 72)
                            VStack(alignment: .leading, spacing: 3) { titles; controls.padding(.top, 4) }
                            Spacer(minLength: 0)
                        }
                        slider
                        panel
                    }
                }
            }
            .padding(16)
            .frame(width: w, height: h, alignment: .top)
        }
        .overlay(alignment: .top) {
            ZStack {
                DragArea()
                Capsule().fill(.white.opacity(0.35)).frame(width: 40, height: 5).allowsHitTesting(false)
            }.frame(height: 14)
        }
        .background { DragArea() }
        .background {
            ZStack {
                Color.black
                if let a = p.art { Image(nsImage: a).resizable().aspectRatio(contentMode: .fill).blur(radius: 40).opacity(0.7) }
                Color.black.opacity(0.35)
            }.clipped()
        }
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }
    func btn(_ s: String, size: CGFloat = 16, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: s).font(.system(size: size)) }.buttonStyle(.plain)
    }
    @ViewBuilder var browser: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if p.sel != nil { Button { p.sel = nil; p.trs = [] } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain) }
                Text(p.sel?.name ?? "Плейлисты").font(.headline).lineLimit(1)
                Spacer()
            }
            ScrollView(showsIndicators: false) {
                if let s = p.sel {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(p.trs.enumerated()), id: \.offset) { i, t in
                            Button { p.play(s.id, i); p.browsing = false } label: {
                                HStack(spacing: 10) {
                                    Thumb(key: "\(s.id)#\(i)", src: "artwork 1 of track \(i + 1) of (first user playlist whose persistent ID is \"\(s.id)\")", size: 40)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(t.name).font(.system(size: 13, weight: t.name == p.name ? .bold : .medium)).lineLimit(1)
                                        Text(t.artist).font(.system(size: 11)).opacity(0.6).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    if t.name == p.name { Image(systemName: "waveform").opacity(0.8) }
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(t.name == p.name ? 0.18 : 0.08)))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(Array(p.pls.enumerated()), id: \.offset) { _, pl in
                            Button { p.open(pl) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Thumb(key: pl.id, src: "", size: nil, playlist: pl.id)
                                        .aspectRatio(1, contentMode: .fit)
                                    Text(pl.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    if p.pls.isEmpty { Text("Плейлисты не найдены").opacity(0.6) }
                }
            }
        }
    }

    @ViewBuilder var lyrics: some View {
        if !p.lines.isEmpty {
            GeometryReader { g in
                let cur = p.current ?? -1
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(p.lines.enumerated()), id: \.element.id) { i, l in
                        Group {
                            if i == cur {
                                TimelineView(.animation) { ctx in LyricLine(text: l.text, progress: p.lineProgress(i, at: ctx.date), active: true) }
                            } else { LyricLine(text: l.text, progress: i < cur ? 1 : 0, active: false) }
                        }
                            .anchorPreference(key: CurKey.self, value: .bounds) { i == cur ? [$0] : [] }
                            .onTapGesture { p.seek(l.t); withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) { p.userScroll = 0 } }
                    }
                }
                .frame(width: g.size.width, alignment: .leading)
                .background(GeometryReader { cg in Color.clear
                    .onAppear { p.contentH = cg.size.height; p.viewH = g.size.height }
                    .onChange(of: cg.size.height) { _, h in p.contentH = h; p.viewH = g.size.height } })
                .offset(y: p.lyricOffset)
                .animation(.spring(response: 0.6, dampingFraction: 0.85), value: p.lyricOffset)
                .offset(y: p.userScroll)
                .overlayPreferenceValue(CurKey.self) { anchors in
                    GeometryReader { gg in
                        Color.clear.onAppear { update(anchors, gg, g.size.height) }
                            .onChange(of: cur) { _, _ in DispatchQueue.main.async { update(anchors, gg, g.size.height) } }
                            .onChange(of: anchors.count) { _, _ in update(anchors, gg, g.size.height) }
                            .onChange(of: p.name) { _, _ in DispatchQueue.main.async { update(anchors, gg, g.size.height) } }
                            .onChange(of: p.lines.count) { _, _ in DispatchQueue.main.async { update(anchors, gg, g.size.height) } }
                    }
                }
            }
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        } else if let t = p.plain {
            ScrollView(showsIndicators: false) { Text(t).font(.system(size: 14)).opacity(0.85).frame(maxWidth: .infinity, alignment: .leading) }
        } else {
            Text(p.loading ? "Ищу текст…" : (p.running ? "Текст не найден" : "")).opacity(0.6).frame(maxHeight: .infinity)
        }
    }
    func update(_ anchors: [Anchor<CGRect>], _ gg: GeometryProxy, _ h: CGFloat) {
        guard let a = anchors.first else {
            let top = h * 0.38 - 20
            if abs(top - p.lyricOffset) > 1 { DispatchQueue.main.async { p.lyricOffset = top } }
            return
        }
        let r = gg[a]   // frame incl. current offset
        let natural = r.midY - p.lyricOffset
        let target = h * 0.38 - natural
        if abs(target - p.lyricOffset) > 1 { DispatchQueue.main.async { p.lyricOffset = target } }
    }
}

struct CurKey: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}

struct LyricLine: View {
    let text: String; let progress: Double; let active: Bool
    var body: some View {
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let total = max(1, words.reduce(0) { $0 + $1.count + 1 })
        var acc = 0
        var t = Text("")
        for (i, w) in words.enumerated() {
            let start = Double(acc) / Double(total)
            acc += w.count + 1
            let wl = Double(w.count + 1) / Double(total)
            let f = active ? min(1, max(0, (progress - start) / max(wl, 0.0001))) : (progress >= 1 ? 1 : 0)
            let base = active ? 0.45 : 0.3
            t = t + Text(w + (i < words.count - 1 ? " " : ""))
                .foregroundColor(.white.opacity(base + (1 - base) * f))
        }
        return t.font(.system(size: active ? 19 : 17, weight: .bold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shadow(color: .white.opacity(active ? 0.25 : 0), radius: 6)
            .animation(.easeOut(duration: 0.25), value: active)
            .contentShape(Rectangle())
    }
}

struct RemoteThumb: View {
    let url: URL?
    var body: some View {
        AsyncImage(url: url) { i in i.resizable().aspectRatio(contentMode: .fill) } placeholder: { Color.white.opacity(0.12) }
            .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Thumbnails
final class ArtCache {
    static var mem: [String: NSImage] = [:]
    static var q: DispatchQueue { MusicBridge.q }
}
final class ThumbModel: ObservableObject { @Published var img: NSImage? }
struct Thumb: View {
    let key: String; let src: String; let size: CGFloat?
    var playlist: String? = nil
    @StateObject var m = ThumbModel()
    var body: some View {
        ZStack {
            Color.white.opacity(0.12)
            if let i = m.img { Image(nsImage: i).resizable().aspectRatio(contentMode: .fill) }
            else { Image(systemName: "music.note").opacity(0.5) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size == nil ? 8 : 6))
        .onAppear {
            if let c = ArtCache.mem[key] { m.img = c; return }
            let k = key, s = src, pl = playlist
            ArtCache.q.async {
                let img = pl.map(MusicBridge.mosaic) ?? MusicBridge.run("tell application \"Music\" to get raw data of \(s)").flatMap { NSImage(data: $0.data) }?.thumb(160)
                DispatchQueue.main.async { if let img { ArtCache.mem[k] = img; m.img = img } }
            }
        }
    }
}
extension NSImage {
    func thumb(_ px: CGFloat) -> NSImage {
        let r = NSImage(size: NSSize(width: px, height: px))
        r.lockFocus(); draw(in: NSRect(x: 0, y: 0, width: px, height: px)); r.unlockFocus(); return r
    }
}

// MARK: - App
final class DragNSView: NSView {
    var start: NSPoint = .zero, origin: NSPoint = .zero
    override func mouseDown(with e: NSEvent) { start = NSEvent.mouseLocation; origin = window?.frame.origin ?? .zero }
    override func mouseDragged(with e: NSEvent) {
        let m = NSEvent.mouseLocation
        window?.setFrameOrigin(NSPoint(x: origin.x + m.x - start.x, y: origin.y + m.y - start.y))
    }
    override func mouseUp(with e: NSEvent) { window?.saveFrame(usingName: "MusicWidgetFrame2") }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}
struct DragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragNSView() }
    func updateNSView(_ v: NSView, context: Context) {}
}
final class DragHost<V: View>: NSHostingView<V> {
    override var mouseDownCanMoveWindow: Bool { true }
}
final class Win: NSWindow { override var canBecomeKey: Bool { true } }

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var win: Win!, item: NSStatusItem!, player = Player()
    var onTop = UserDefaults.standard.bool(forKey: "onTop")
    func applicationDidFinishLaunching(_ n: Notification) {
        win = Win(contentRect: NSRect(x: 0, y: 0, width: 340, height: 440), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        win.isOpaque = false; win.backgroundColor = .clear; win.hasShadow = true
        win.isMovableByWindowBackground = true
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        win.contentView = DragHost(rootView: WidgetView(p: player))
        win.minSize = NSSize(width: 300, height: 130)
        win.setFrameAutosaveName("MusicWidgetFrame2")
        if !win.setFrameUsingName("MusicWidgetFrame2") { win.setContentSize(NSSize(width: 360, height: 520)); win.center() }
        applyLevel(); win.orderFront(nil)

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        let m = NSMenu()
        m.addItem(withTitle: "Показать/скрыть виджет", action: #selector(toggle), keyEquivalent: "")
        m.addItem(withTitle: "Поверх всех окон", action: #selector(toggleTop), keyEquivalent: "")
        let sizes = NSMenu()
        for (i, t) in ["Маленький — только плеер", "Средний", "Высокий", "Большой", "Широкий", "Широкий большой"].enumerated() {
            let it = sizes.addItem(withTitle: t, action: #selector(setSize(_:)), keyEquivalent: ""); it.tag = i; it.target = self
        }
        let si = NSMenuItem(title: "Размер", action: nil, keyEquivalent: ""); si.submenu = sizes; m.addItem(si)
        let srcs = NSMenu(); srcs.autoenablesItems = false
        for (t, k) in [("Автоматически", "auto"), ("Apple Music", "music"), ("Spotify", "spotify")] {
            let it = srcs.addItem(withTitle: t, action: #selector(setSource(_:)), keyEquivalent: ""); it.representedObject = k; it.target = self
            it.state = MusicBridge.pref == k ? .on : .off
            if k == "spotify" && !MusicBridge.spotifyInstalled { it.isEnabled = false; it.title = "Spotify (не установлен)" }
        }
        let sm = NSMenuItem(title: "Источник", action: nil, keyEquivalent: ""); sm.submenu = srcs; m.addItem(sm)
        m.addItem(.separator())
        m.addItem(withTitle: "Выход", action: #selector(NSApp.terminate), keyEquivalent: "q")
        m.items.forEach { if $0.submenu == nil { $0.target = $0.action == #selector(NSApp.terminate) ? NSApp : self } }
        item.menu = m; m.items[1].state = onTop ? .on : .off
    }
    func applyLevel() {
        win.level = onTop ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }
    @objc func setSource(_ it: NSMenuItem) {
        let k = it.representedObject as? String ?? "auto"
        MusicBridge.q.async { MusicBridge.pref = k }
        it.menu?.items.forEach { $0.state = ($0.representedObject as? String) == k ? .on : .off }
        player.poll()
    }
    @objc func setSize(_ s: NSMenuItem) {
        let z: [NSSize] = [.init(width: 360, height: 140), .init(width: 340, height: 440), .init(width: 340, height: 620),
                           .init(width: 440, height: 680), .init(width: 640, height: 300), .init(width: 820, height: 420)]
        let n = z[s.tag], f = win.frame
        win.setFrame(NSRect(x: f.minX, y: f.maxY - n.height, width: n.width, height: n.height), display: true, animate: true)
        win.saveFrame(usingName: "MusicWidgetFrame2")
    }
    @objc func toggle() { win.isVisible ? win.orderOut(nil) : win.orderFront(nil) }
    @objc func toggleTop(_ s: NSMenuItem) {
        onTop.toggle(); UserDefaults.standard.set(onTop, forKey: "onTop"); s.state = onTop ? .on : .off; applyLevel()
    }
}

let app = NSApplication.shared
let d = MainActor.assumeIsolated { AppDelegate() }
app.delegate = d
app.setActivationPolicy(.accessory)
app.run()
