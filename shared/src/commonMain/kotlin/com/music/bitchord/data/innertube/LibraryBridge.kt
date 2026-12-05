package com.music.bitchord.data.innertube

import com.music.bitchord.data.model.HomeFeed
import com.music.bitchord.data.model.HomeShelf
import com.music.bitchord.data.model.Song
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

/**
 * Signed-in library shelves — playlists, albums, artists — matching upstream
 * `LibraryScreen`. Track lists are not drawn as card rows: a run of songs
 * from one album becomes a row of identical sleeves.
 */
object LibraryBridge {

    private const val LIBRARY_SONGS = "FEmusic_liked_videos"

    private val bridgeScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val json = Json { ignoreUnknownKeys = true }

    private val FEEDS = listOf(
        "Playlists" to "FEmusic_liked_playlists",
        "Albums" to "FEmusic_liked_albums",
        "Artists" to "FEmusic_library_corpus_track_artists",
        "Subscriptions" to "FEmusic_library_corpus_artists",
        "Podcasts" to "FEmusic_library_non_music_audio_list",
    )

    fun interface FeedCallback {
        fun onResult(json: String?, message: String?)
    }

    /**
     * Songs explicitly added to the library (`FEmusic_liked_videos`) —
     * distinct from Liked Music, which is a rating, not membership. Same
     * `[Song]` JSON contract as the history bridge, decoded Apple-side into
     * `[YouTubeSong]`.
     */
    fun librarySongs(callback: FeedCallback) {
        val generation = Innertube.sessionGeneration
        bridgeScope.launch {
            try {
                Innertube.checkSession(generation)
                Innertube.ensureSessionScope()
                if (Innertube.cookie == null) {
                    Innertube.checkSession(generation)
                    val empty = json.encodeToString(ListSerializer(Song.serializer()), emptyList())
                    kotlinx.coroutines.withContext(Dispatchers.Main) {
                        callback.onResult(empty, null)
                    }
                    return@launch
                }
                val songs = InnertubeParser.collectSongsDeep(Innertube.browse(LIBRARY_SONGS))
                    .distinctBy { it.videoId }
                Innertube.checkSession(generation)
                val encoded = json.encodeToString(ListSerializer(Song.serializer()), songs)
                kotlinx.coroutines.withContext(Dispatchers.Main) {
                    callback.onResult(encoded, null)
                }
            } catch (e: Throwable) {
                runCatching {
                    kotlinx.coroutines.withContext(Dispatchers.Main) {
                        callback.onResult(null, e.message ?: e.toString())
                    }
                }
            }
        }
    }

    fun library(callback: FeedCallback) {
        val generation = Innertube.sessionGeneration
        var delivered = false
        suspend fun finish(payload: String?, err: String?) {
            if (delivered) return
            delivered = true
            runCatching {
                kotlinx.coroutines.withContext(Dispatchers.Main) {
                    callback.onResult(payload, err)
                }
            }
        }
        bridgeScope.launch {
            try {
                Innertube.checkSession(generation)
                Innertube.ensureSessionScope()
                if (Innertube.cookie == null) {
                    Innertube.checkSession(generation)
                    finish(
                        json.encodeToString(HomeFeed.serializer(), HomeFeed(emptyList())),
                        null,
                    )
                    return@launch
                }
                val shelves = coroutineScope {
                    FEEDS.map { (title, browseId) ->
                        async {
                            val items = try {
                                InnertubeParser.parseLibraryItems(Innertube.browse(browseId))
                            } catch (e: kotlinx.coroutines.CancellationException) {
                                throw e
                            } catch (_: Throwable) {
                                emptyList()
                            }
                            HomeShelf(title, items)
                        }
                    }.awaitAll().filter { it.items.isNotEmpty() }
                }
                Innertube.checkSession(generation)
                val encoded = json.encodeToString(HomeFeed.serializer(), HomeFeed(shelves))
                finish(encoded, null)
            } catch (e: Throwable) {
                finish(null, e.message ?: e.toString())
            }
        }
    }
}
