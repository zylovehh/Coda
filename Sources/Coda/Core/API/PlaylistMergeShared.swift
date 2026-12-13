import Foundation

/// What one merge run did, shared by every platform merger. `notFound`
/// lists the local tracks no song could be found for on that platform,
/// so the user knows exactly what did not make it.
struct PlaylistMergeOutcome {
    let added: Int
    let skippedDuplicate: Int
    let notFound: [Track]
    let targetName: String
}

enum PlaylistMergeMatching {
    /// Second chance when the strict matcher rejects everything: the title
    /// and the first artist still have to match exactly, only the duration
    /// is allowed to drift (pressings of one song often differ by seconds).
    /// Returns the closest-duration candidate, or nil.
    static func looseMatch<Payload>(_ query: AudioSourceQuery, in candidates: [AudioSourceCandidate<Payload>]) -> Payload? {
        let wantedTitle = RecordingMatcher.normalized(query.title)
        let wantedBase = RecordingTitle(query.title).base
        let primary = query.artists.first.map(RecordingMatcher.normalized) ?? ""
        guard !primary.isEmpty else { return nil }
        return candidates
            .filter { candidate in
                RecordingMatcher.normalized(candidate.title) == wantedTitle
                    || RecordingTitle(candidate.title).base == wantedBase
            }
            .filter { RecordingMatcher.normalized($0.artist).contains(primary) }
            .min { abs($0.durationMS - query.durationMS) < abs($1.durationMS - query.durationMS) }?
            .payload
    }
}

/// The merge itself, once for every platform. Platforms are plugins now:
/// each request runs inside the target platform's scope through
/// `MusicLibrary`, and playlists and songs are named by their Coda IDs,
/// so one engine serves NetEase, QQ, Kugou and Qishui alike. A local
/// playlist mixes songs from several platforms, while a platform playlist
/// can only hold that platform's songs, so every track is first resolved
/// to a song on the target platform: a track that already came from there
/// is used as-is, any other track is searched there by title + artist +
/// duration. Songs already in the target playlist are skipped, and a song
/// that appears several times in the local playlist is only added once.
/// The local playlist itself is not changed, and the active platform and
/// playback are never touched.
@MainActor
enum PlaylistMergeEngine {
    /// The platforms a local playlist can be merged into.
    static let mergeProviders: [MusicProvider] = [.netease, .qq, .kugou, .qishui]

    /// Whether a saved account exists for the platform, active or not.
    static func hasAccount(_ provider: MusicProvider) -> Bool {
        AccountStore.shared.isLoggedIn(on: provider)
            || MusicAccountManager.shared.accounts.contains {
                $0.provider == provider && !$0.credentials.isEmpty
            }
    }

    /// Readies a platform that is not the active one: restores its saved
    /// session and lets it renew an expiring key, the way aggregate
    /// loading does, so merging works no matter which platform the app is
    /// currently showing.
    static func prepareSession(for provider: MusicProvider) async {
        guard provider != AccountStore.shared.provider else { return }
        MusicAccountManager.shared.restoreInactiveSessions()
        let platform = provider.platform
        let before = platform.sessionCredentials
        await platform.prepareSession()
        if platform.sessionCredentials != before {
            MusicAccountManager.shared.syncLiveSession(of: provider)
        }
    }

    /// The user's own playlists on `provider` that can receive songs.
    /// Collected lists belong to someone else, the liked-songs list is not
    /// a real playlist, and radios cannot take new songs, so all three
    /// are left out.
    static func ownedPlaylists(on provider: MusicProvider) async throws -> [ProviderPlaylist] {
        await prepareSession(for: provider)
        let uid = Int(AggregateMode.shared.userID(of: provider) ?? "") ?? 0
        return try await MusicProviderContext.scope(provider) {
            try await MusicLibrary.userPlaylists(uid: uid)
                .filter { isReceivable($0, on: provider) }
                .map {
                    ProviderPlaylist(id: $0.id, name: $0.name,
                                     coverURL: $0.coverURL.flatMap(URL.init(string:)),
                                     trackCount: $0.trackCount, source: provider)
                }
        }
    }

    private static func isReceivable(_ summary: PlaylistSummary, on provider: MusicProvider) -> Bool {
        guard !summary.isLikedSongsList, !summary.subscribed else { return false }
        // Radios carry no mark in the summary; the catalog entry behind it
        // still knows. An entry the catalog cannot name is kept: it cannot
        // be proven a radio, and adding to it fails loudly if it is one.
        if let item = try? PlatformCatalogStore.shared.catalogPlaylist(summary.id),
           item.qq?.isRadio == true || item.qishui?.radio != nil
            || item.reference.pluginData?[PluginModels.kindKey]?.string == "radio" {
            return false
        }
        // Qishui's own lists are the ones that are not subscribed. For the
        // others the creator must be the account in use; when no profile
        // is cached to compare with, the subscribed flag above is trusted.
        if provider == .qishui { return true }
        guard let accountID = PlatformCatalogStore.account(on: provider)?.userId else { return true }
        return summary.creator?.userId == accountID
    }

    static func createPlaylist(on provider: MusicProvider, name: String,
                               platformName: String) async throws -> ProviderPlaylist {
        await prepareSession(for: provider)
        let id = try await MusicProviderContext.scope(provider) {
            try await MusicLibrary.createPlaylist(name: name, isPrivate: false)
        }
        guard let id, id != 0 else {
            throw ProviderRequestError.unknown("\(platformName)没有返回新歌单编号，请刷新歌单列表")
        }
        AccountStore.shared.invalidateLibrary()
        return ProviderPlaylist(id: id, name: name, coverURL: nil, trackCount: 0, source: provider)
    }

    /// Resolves every track to a song on `provider`, skips what is already
    /// in the target, and adds the rest in batches of 100.
    /// `onProgress` reports resolved tracks, so the UI can show "12 / 269".
    static func merge(_ playlist: LocalPlaylist, into target: ProviderPlaylist,
                      on provider: MusicProvider, platformName: String,
                      onProgress: @escaping @MainActor (Int, Int) -> Void) async throws -> PlaylistMergeOutcome {
        await prepareSession(for: provider)
        return try await MusicProviderContext.scope(provider) {
            let detail = try await MusicLibrary.playlistDetail(id: target.id).playlist
            let existingIDs = Set(detail.trackIds.map(\.id)).union(detail.tracks.map(\.id))
            // The target says it has songs but we could read none: dedup
            // would be blind, so stop instead of risking duplicates.
            guard target.trackCount <= 0 || !existingIDs.isEmpty else {
                throw ProviderRequestError.unknown(
                    "读不到「\(target.name)」里现有的歌，没法去重，先去\(platformName)里确认一下再合并")
            }
            var seenIDs = Set<Int>()
            var toAdd: [Int] = []
            var skipped = 0
            var notFound: [Track] = []
            let total = playlist.tracks.count
            for (index, track) in playlist.tracks.enumerated() {
                try Task.checkCancellation()
                onProgress(index + 1, total)
                guard let songID = await resolve(track, on: provider) else {
                    notFound.append(track)
                    continue
                }
                if existingIDs.contains(songID) || seenIDs.contains(songID) {
                    skipped += 1
                    continue
                }
                seenIDs.insert(songID)
                toAdd.append(songID)
            }
            var offset = 0
            while offset < toAdd.count {
                try Task.checkCancellation()
                let chunk = Array(toAdd[offset..<min(offset + 100, toAdd.count)])
                try await MusicLibrary.playlistTracks(op: "add", playlistID: target.id, trackIDs: chunk)
                offset += chunk.count
            }
            AccountStore.shared.invalidateLibrary()
            return PlaylistMergeOutcome(added: toAdd.count, skippedDuplicate: skipped,
                                        notFound: notFound, targetName: target.name)
        }
    }

    /// The song ID on `provider` for one local track, or nil when that
    /// platform has no match. A track that already came from there is
    /// used as-is, as long as the catalog still knows it; anything else
    /// is searched there and picked by the same strict matcher the
    /// playback sources use, with the loose second chance after it.
    private static func resolve(_ track: Track, on provider: MusicProvider) async -> Int? {
        if !track.isLocalMusic, track.provider == provider, track.id != 0,
           (try? PlatformCatalogStore.shared.song(track.id)) != nil {
            return track.id
        }
        let query = AudioSourceQuery(track: track)
        let songs = await searchSongs(query, on: provider)
        return match(query, in: songs)?.id
    }

    /// One search page on `provider`; a failed search is an empty page,
    /// never a fatal error, so one bad lookup cannot sink a whole merge
    /// or import.
    static func searchSongs(_ query: AudioSourceQuery, on provider: MusicProvider) async -> [Track] {
        let songs = try? await MusicProviderContext.scope(provider) {
            try await MusicLibrary.search(query.keyword, type: .songs,
                                          limit: AudioSourceTrackMatcher.candidateLimit).songs
        }
        return songs ?? []
    }

    static func candidates(_ songs: [Track]) -> [AudioSourceCandidate<Track>] {
        songs.map {
            AudioSourceCandidate(title: $0.name, artist: $0.artistNames, album: $0.album.name,
                                 durationMS: $0.durationMS, payload: $0)
        }
    }

    /// The strict match first, then the loose second chance.
    static func match(_ query: AudioSourceQuery, in songs: [Track]) -> Track? {
        let candidates = candidates(songs)
        if let best = AudioSourceTrackMatcher.best(query, in: candidates) { return best }
        return PlaylistMergeMatching.looseMatch(query, in: candidates)
    }
}
