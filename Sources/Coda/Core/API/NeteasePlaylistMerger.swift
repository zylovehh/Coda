import Foundation

/// Merges a local playlist into one of the user's own NetEase playlists.
/// The work itself is `PlaylistMergeEngine`'s, shared by every platform;
/// this names NetEase as the target. Requests run in NetEase's scope
/// through its saved account, so merging works no matter which platform
/// the app is currently showing.
enum NeteasePlaylistMerger {
    /// What a merge run did; see `PlaylistMergeOutcome`.
    typealias Outcome = PlaylistMergeOutcome

    /// The user's own NetEase playlists that can receive songs. Collected
    /// lists belong to someone else and "我喜欢的音乐" is not a real
    /// playlist, so both are left out.
    @MainActor
    static func ownedNeteasePlaylists() async throws -> [ProviderPlaylist] {
        try await PlaylistMergeEngine.ownedPlaylists(on: .netease)
    }

    @MainActor
    static func createNeteasePlaylist(name: String) async throws -> ProviderPlaylist {
        try await PlaylistMergeEngine.createPlaylist(on: .netease, name: name, platformName: "网易云音乐")
    }

    /// Resolves every track to a NetEase song, skips what is already in
    /// the target, and adds the rest in batches of 100.
    /// `onProgress` reports resolved tracks, so the UI can show "12 / 269".
    @MainActor
    static func merge(_ playlist: LocalPlaylist, into target: ProviderPlaylist,
                      onProgress: @escaping @MainActor (Int, Int) -> Void) async throws -> Outcome {
        try await PlaylistMergeEngine.merge(playlist, into: target, on: .netease,
                                            platformName: "网易云音乐", onProgress: onProgress)
    }
}
