package com.brockbit.homecinema.rn.media

import android.content.BroadcastReceiver
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.support.v4.media.MediaBrowserCompat
import android.support.v4.media.MediaDescriptionCompat
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import androidx.media.MediaBrowserServiceCompat
import org.json.JSONArray

/**
 * Android Auto / MediaBrowser entry for Home Cinema music.
 * Transport prefers in-process RN events; deep links are the cold-start fallback.
 */
class HomeCinemaMediaBrowserService : MediaBrowserServiceCompat() {
  private lateinit var session: MediaSessionCompat
  private var updateReceiver: BroadcastReceiver? = null

  override fun onCreate() {
    super.onCreate()
    session = MediaSessionCompat(this, "HomeCinemaMusic")
    HomeCinemaMediaSessionHub.attachSession(session)
    HomeCinemaMediaSessionHub.attachBrowser(this)
    session.setCallback(
      object : MediaSessionCompat.Callback() {
        override fun onPlay() {
          command("play")
        }

        override fun onPause() {
          command("pause")
        }

        override fun onSkipToNext() {
          command("next")
        }

        override fun onSkipToPrevious() {
          command("prev")
        }

        override fun onStop() {
          command("stop")
        }

        override fun onSeekTo(pos: Long) {
          val sec = (pos.coerceAtLeast(0L) / 1000.0)
          command("seek", mapOf("sec" to sec.toString()))
        }

        override fun onPlayFromSearch(query: String?, extras: Bundle?) {
          val q = query?.trim().orEmpty()
          if (q.isBlank()) {
            command("play")
          } else {
            command("search", mapOf("q" to q))
          }
        }

        override fun onPlayFromMediaId(mediaId: String?, extras: Bundle?) {
          if (mediaId.isNullOrBlank()) return
          when {
            mediaId == ID_NOW || mediaId == ID_NOW_PLAY -> command("play")
            mediaId.startsWith("q:") ->
              command("play-id", mapOf("id" to mediaId.removePrefix("q:")))
            mediaId.startsWith("track:") -> {
              val rest = mediaId.removePrefix("track:")
              val colon = rest.indexOf(':')
              if (colon > 0) {
                command(
                  "play-track",
                  mapOf(
                    "root" to rest.substring(0, colon),
                    "path" to rest.substring(colon + 1),
                  ),
                )
              } else {
                command("play-track", mapOf("path" to rest))
              }
            }
          }
        }
      },
    )
    session.isActive = false
    session.setPlaybackState(
      PlaybackStateCompat.Builder()
        .setActions(defaultActions())
        .setState(PlaybackStateCompat.STATE_NONE, 0, 0f)
        .build(),
    )
    session.setMetadata(
      MediaMetadataCompat.Builder()
        .putString(MediaMetadataCompat.METADATA_KEY_TITLE, "Home Cinema Music")
        .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, "Home Cinema")
        .build(),
    )
    sessionToken = session.sessionToken
    updateReceiver = HomeCinemaMediaSessionHub.registerReceiver(this)
  }

  override fun onDestroy() {
    updateReceiver?.let {
      try {
        unregisterReceiver(it)
      } catch (_: Exception) {
      }
    }
    updateReceiver = null
    HomeCinemaMediaSessionHub.detachBrowser(this)
    HomeCinemaMediaSessionHub.detachSession(session)
    session.release()
    super.onDestroy()
  }

  override fun onGetRoot(
    clientPackageName: String,
    clientUid: Int,
    rootHints: Bundle?,
  ): BrowserRoot {
    return BrowserRoot(ROOT, null)
  }

  override fun onLoadChildren(
    parentId: String,
    result: Result<MutableList<MediaBrowserCompat.MediaItem>>,
  ) {
    val items = mutableListOf<MediaBrowserCompat.MediaItem>()
    when {
      parentId == ROOT -> {
        items.add(browsable(ID_NOW, "Now Playing"))
        items.add(browsable(ID_QUEUE, "Queue"))
        items.add(browsable(ID_RECENT, "Recent"))
        items.add(browsable(ID_ARTISTS, "Artists"))
      }
      parentId == ID_NOW -> {
        val title = HomeCinemaMediaSessionHub.nowPlayingTitle
        val artist = HomeCinemaMediaSessionHub.nowPlayingArtist
        val id = HomeCinemaMediaSessionHub.nowPlayingMediaId ?: ID_NOW_PLAY
        items.add(
          playable(
            id,
            title,
            artist,
            HomeCinemaMediaSessionHub.nowPlayingArtwork.ifBlank { null },
          ),
        )
      }
      parentId == ID_QUEUE -> {
        appendPlayableArray(items, HomeCinemaMediaSessionHub.parseQueueItems())
        if (items.isEmpty()) {
          items.add(playable(ID_NOW_PLAY, "No queue — open Music in app", null))
        }
      }
      parentId == ID_RECENT -> {
        appendPlayableArray(items, HomeCinemaMediaSessionHub.parseRecentItems())
        if (items.isEmpty()) {
          items.add(playable(ID_NOW_PLAY, "No recent tracks yet", null))
        }
      }
      parentId == ID_ARTISTS -> {
        val artists = HomeCinemaMediaSessionHub.parseBrowseRoot().optJSONArray("artists")
        if (artists == null || artists.length() == 0) {
          items.add(playable(ID_NOW_PLAY, "Open Music in app to sync library", null))
        } else {
          for (i in 0 until artists.length()) {
            val o = artists.optJSONObject(i) ?: continue
            val id = o.optString("id", "")
            if (id.isBlank()) continue
            items.add(
              browsable(
                "$ID_ARTIST_PREFIX$id",
                o.optString("title", "Artist"),
                o.optString("artworkUri", "").ifBlank { null },
              ),
            )
          }
        }
      }
      parentId.startsWith(ID_ARTIST_PREFIX) -> {
        val artistId = parentId.removePrefix(ID_ARTIST_PREFIX)
        val albums =
          HomeCinemaMediaSessionHub
            .parseBrowseRoot()
            .optJSONObject("albumsByArtist")
            ?.optJSONArray(artistId)
        if (albums == null || albums.length() == 0) {
          items.add(playable(ID_NOW_PLAY, "No albums cached", null))
        } else {
          for (i in 0 until albums.length()) {
            val o = albums.optJSONObject(i) ?: continue
            val id = o.optString("id", "")
            if (id.isBlank()) continue
            items.add(
              browsable(
                "$ID_ALBUM_PREFIX$id",
                o.optString("title", "Album"),
                o.optString("artworkUri", "").ifBlank { null },
              ),
            )
          }
        }
      }
      parentId.startsWith(ID_ALBUM_PREFIX) -> {
        val albumId = parentId.removePrefix(ID_ALBUM_PREFIX)
        val tracks =
          HomeCinemaMediaSessionHub
            .parseBrowseRoot()
            .optJSONObject("tracksByAlbum")
            ?.optJSONArray(albumId)
        if (tracks == null || tracks.length() == 0) {
          items.add(playable(ID_NOW_PLAY, "No tracks cached", null))
        } else {
          appendPlayableArray(items, tracks)
        }
      }
    }
    result.sendResult(items)
  }

  private fun appendPlayableArray(
    items: MutableList<MediaBrowserCompat.MediaItem>,
    arr: JSONArray,
  ) {
    for (i in 0 until arr.length()) {
      val o = arr.optJSONObject(i) ?: continue
      val mediaId =
        o.optString("mediaId", "").ifBlank {
          val root = o.optInt("root", 0)
          val path = o.optString("path", "")
          if (path.isBlank()) "" else "track:$root:$path"
        }
      if (mediaId.isBlank()) continue
      items.add(
        playable(
          mediaId,
          o.optString("title", "Track"),
          o.optString("artist", "").ifBlank { null },
          o.optString("artworkUri", "").ifBlank { null },
        ),
      )
    }
  }

  private fun browsable(
    id: String,
    title: String,
    artworkUri: String? = null,
  ): MediaBrowserCompat.MediaItem {
    val b =
      MediaDescriptionCompat.Builder()
        .setMediaId(id)
        .setTitle(title)
    if (!artworkUri.isNullOrBlank()) {
      b.setIconUri(Uri.parse(artworkUri))
    }
    return MediaBrowserCompat.MediaItem(b.build(), MediaBrowserCompat.MediaItem.FLAG_BROWSABLE)
  }

  private fun playable(
    id: String,
    title: String,
    subtitle: String?,
    artworkUri: String? = null,
  ): MediaBrowserCompat.MediaItem {
    val b =
      MediaDescriptionCompat.Builder()
        .setMediaId(id)
        .setTitle(title)
    if (!subtitle.isNullOrBlank()) b.setSubtitle(subtitle)
    if (!artworkUri.isNullOrBlank()) b.setIconUri(Uri.parse(artworkUri))
    return MediaBrowserCompat.MediaItem(b.build(), MediaBrowserCompat.MediaItem.FLAG_PLAYABLE)
  }

  private fun defaultActions(): Long {
    return PlaybackStateCompat.ACTION_PLAY or
      PlaybackStateCompat.ACTION_PAUSE or
      PlaybackStateCompat.ACTION_PLAY_PAUSE or
      PlaybackStateCompat.ACTION_SKIP_TO_NEXT or
      PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS or
      PlaybackStateCompat.ACTION_STOP or
      PlaybackStateCompat.ACTION_SEEK_TO or
      PlaybackStateCompat.ACTION_PLAY_FROM_SEARCH or
      PlaybackStateCompat.ACTION_PLAY_FROM_MEDIA_ID
  }

  private fun command(cmd: String, extras: Map<String, String> = emptyMap()) {
    if (HomeCinemaMediaSessionHub.emitCommand(cmd, extras)) return
    // Cold start / RN not ready — wake the app via deep link.
    val q =
      if (extras.isEmpty()) {
        ""
      } else {
        "?" + extras.entries.joinToString("&") { (k, v) -> "$k=${Uri.encode(v)}" }
      }
    deepLink("auto/$cmd$q")
  }

  private fun deepLink(pathAndQuery: String) {
    val uri = Uri.parse("homecinema://$pathAndQuery")
    val intent =
      Intent(Intent.ACTION_VIEW, uri).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        setPackage(packageName)
      }
    try {
      startActivity(intent)
    } catch (_: Exception) {
      /* app may be stopped */
    }
  }

  companion object {
    private const val ROOT = "root"
    private const val ID_NOW = "now"
    private const val ID_NOW_PLAY = "now_play"
    private const val ID_QUEUE = "queue"
    private const val ID_RECENT = "recent"
    private const val ID_ARTISTS = "artists"
    private const val ID_ARTIST_PREFIX = "artist:"
    private const val ID_ALBUM_PREFIX = "album:"
  }
}
