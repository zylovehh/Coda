import AVFoundation
import Foundation

/// The app's own copies of songs the user picked from Files: one folder
/// under Application Support, one file per song. A Track points at its copy
/// with `localFileName`; playback plays that file directly and never asks a
/// platform for it.
enum LocalMusicStore {
    /// Where picked songs live. Application Support, not Documents: these
    /// are app-managed copies, and keeping them out of Documents keeps them
    /// out of iCloud backup and the Files app's user-visible folders.
    static let directory = CodaPaths.applicationSupport
        .appendingPathComponent("LocalMusic", isDirectory: true)

    /// The stored file for a local track, or nil when the song has no file
    /// or its file is gone (deleted outside the playlist).
    static func fileURL(for track: Track) -> URL? {
        guard let name = track.localFileName else { return nil }
        let url = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Stable id for a stored file: FNV-1a over the file name, negated so it
    /// can never collide with a platform song id (those are always positive).
    /// Stable across launches, unlike `hashValue`, so the same file always
    /// maps to the same track.
    static func trackID(for fileName: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in fileName.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        let value = Int(truncatingIfNeeded: hash)
        if value == 0 { return -1 }
        return value < 0 ? value : -value
    }

    /// Copies a picked file into the local music folder and returns the name
    /// it is stored under. A file with the same name is already the same
    /// song, so it is reused instead of copied again.
    static func storeCopy(of url: URL) throws -> String {
        let name = url.lastPathComponent
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: destination.path) { return name }
        try FileManager.default.copyItem(at: url, to: destination)
        return name
    }

    /// Returns the string unless it is nil or blank.
    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    /// Reads a stored song's title, artist and length from its tags. Falls
    /// back to the file name when the tags are empty, and to "本地音乐" when
    /// the file names no artist.
    static func metadata(for url: URL) async -> (title: String, artist: String, durationMS: Int) {
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let asset = AVURLAsset(url: url)
        let durationMS: Int
        if let duration = try? await asset.load(.duration), duration.isValid, duration.seconds.isFinite {
            durationMS = max(0, Int(duration.seconds * 1000))
        } else {
            durationMS = 0
        }
        let items = (try? await asset.load(.commonMetadata)) ?? []
        let title = nonEmpty(AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierTitle)
            .first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)) ?? fallbackTitle
        let artist = nonEmpty(AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtist)
            .first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)) ?? String(localized: "本地音乐")
        return (title: title, artist: artist, durationMS: durationMS)
    }

    /// Builds the playlist track for a stored file.
    static func makeTrack(storedName: String, metadata: (title: String, artist: String, durationMS: Int)) -> Track {
        Track(localID: trackID(for: storedName), localFileName: storedName,
              name: metadata.title, artist: metadata.artist, durationMS: metadata.durationMS)
    }
}
