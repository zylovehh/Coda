import Foundation

/// Merges a local playlist into one of the user's own QQ playlists. The
/// work itself is `PlaylistMergeEngine`'s, shared by every platform;
/// this names QQ as the target.
enum QQPlaylistMerger {
    /// What a merge run did; see `PlaylistMergeOutcome`.
    typealias Outcome = PlaylistMergeOutcome

    /// The user's own QQ playlists that can receive songs. Collected lists
    /// belong to someone else, "我的喜欢" is not a real playlist, and
    /// radios cannot take new songs.
    @MainActor
    static func ownedQQPlaylists() async throws -> [ProviderPlaylist] {
        try await PlaylistMergeEngine.ownedPlaylists(on: .qq)
    }

    @MainActor
    static func createQQPlaylist(name: String) async throws -> ProviderPlaylist {
        try await PlaylistMergeEngine.createPlaylist(on: .qq, name: name, platformName: "QQ 音乐")
    }

    /// Resolves every track to a QQ song, skips what is already in the
    /// target, and adds the rest in batches of 100.
    /// `onProgress` reports resolved tracks, so the UI can show "12 / 269".
    @MainActor
    static func merge(_ playlist: LocalPlaylist, into target: ProviderPlaylist,
                      onProgress: @escaping @MainActor (Int, Int) -> Void) async throws -> Outcome {
        try await PlaylistMergeEngine.merge(playlist, into: target, on: .qq,
                                            platformName: "QQ 音乐", onProgress: onProgress)
    }
}
