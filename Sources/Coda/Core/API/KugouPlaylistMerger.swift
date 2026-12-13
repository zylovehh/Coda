import Foundation

/// Merges a local playlist into one of the user's own Kugou playlists.
/// The work itself is `PlaylistMergeEngine`'s, shared by every platform;
/// this names Kugou as the target.
enum KugouPlaylistMerger {
    /// What a merge run did; see `PlaylistMergeOutcome`.
    typealias Outcome = PlaylistMergeOutcome

    /// The user's own Kugou playlists that can receive songs. Collected
    /// lists belong to someone else and "我喜欢" is not a real playlist,
    /// so both are left out.
    @MainActor
    static func ownedKugouPlaylists() async throws -> [ProviderPlaylist] {
        try await PlaylistMergeEngine.ownedPlaylists(on: .kugou)
    }

    @MainActor
    static func createKugouPlaylist(name: String) async throws -> ProviderPlaylist {
        try await PlaylistMergeEngine.createPlaylist(on: .kugou, name: name, platformName: "酷狗音乐")
    }

    /// Resolves every track to a Kugou song, skips what is already in the
    /// target, and adds the rest in batches of 100.
    /// `onProgress` reports resolved tracks, so the UI can show "12 / 269".
    @MainActor
    static func merge(_ playlist: LocalPlaylist, into target: ProviderPlaylist,
                      onProgress: @escaping @MainActor (Int, Int) -> Void) async throws -> Outcome {
        try await PlaylistMergeEngine.merge(playlist, into: target, on: .kugou,
                                            platformName: "酷狗音乐", onProgress: onProgress)
    }
}
