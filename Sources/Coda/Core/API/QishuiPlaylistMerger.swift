import Foundation

/// Merges a local playlist into one of the user's own Qishui playlists.
/// The work itself is `PlaylistMergeEngine`'s, shared by every platform;
/// this names Qishui as the target.
enum QishuiPlaylistMerger {
    /// What a merge run did; see `PlaylistMergeOutcome`.
    typealias Outcome = PlaylistMergeOutcome

    /// The user's own Qishui playlists that can receive songs. Radios
    /// cannot take new songs and the favorites list is not a real
    /// playlist, so both are left out.
    @MainActor
    static func ownedQishuiPlaylists() async throws -> [ProviderPlaylist] {
        try await PlaylistMergeEngine.ownedPlaylists(on: .qishui)
    }

    @MainActor
    static func createQishuiPlaylist(name: String) async throws -> ProviderPlaylist {
        try await PlaylistMergeEngine.createPlaylist(on: .qishui, name: name, platformName: "汽水音乐")
    }

    /// Resolves every track to a Qishui song, skips what is already in
    /// the target, and adds the rest in batches of 100.
    /// `onProgress` reports resolved tracks, so the UI can show "12 / 269".
    @MainActor
    static func merge(_ playlist: LocalPlaylist, into target: ProviderPlaylist,
                      onProgress: @escaping @MainActor (Int, Int) -> Void) async throws -> Outcome {
        try await PlaylistMergeEngine.merge(playlist, into: target, on: .qishui,
                                            platformName: "汽水音乐", onProgress: onProgress)
    }
}
