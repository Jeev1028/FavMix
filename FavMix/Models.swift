import Foundation

enum Source: String, Codable, Hashable {
    case appleMusic, local
}

struct Track: Identifiable, Codable, Equatable {
    let id: String                 // "am:<persistentID>" or "local:<filename>"
    var title: String
    var artist = ""
    var source: Source
    var persistentID: UInt64? = nil // Apple Music (MPMediaItem) only
    var filename: String? = nil     // local only, inside Documents
    var duration: TimeInterval = 0
}

enum RepeatMode { case off, all, one }

struct TrackGroup: Identifiable {
    let id: String
    var title: String
    var subtitle = ""
    var tracks: [Track]
}

/// File locations (plain enum so background work can use them).
enum Paths {
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let support: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("artwork"), withIntermediateDirectories: true)
        return u
    }()
    static func artwork(_ filename: String) -> URL { support.appendingPathComponent("artwork/\(filename).img") }
}
