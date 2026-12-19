package com.brockbit.homecinema.rn.media

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import androidx.media.MediaBrowserServiceCompat
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.ReactContext
import com.facebook.react.bridge.WritableMap
import com.facebook.react.modules.core.DeviceEventManagerModule
import org.json.JSONArray
import org.json.JSONObject

/**
 * Holds the live MediaSession + queue / browse JSON pushed from RN.
 * Prefer [applySessionJson] from [HomeCinemaMediaModule]; also accepts
 * [ACTION_UPDATE] broadcasts for robustness.
 */
object HomeCinemaMediaSessionHub {
  const val ACTION_UPDATE = "com.brockbit.homecinema.rn.MEDIA_SESSION_UPDATE"
  const val EXTRA_JSON = "json"
  const val PREFS = "homecinema_media_session"
  const val KEY_SESSION = "session_json"
  const val KEY_QUEUE = "queue_json"
  const val KEY_BROWSE = "browse_json"
  const val KEY_RECENT = "recent_json"

  @Volatile
  private var sessionRef: MediaSessionCompat? = null

  @Volatile
  private var browserRef: MediaBrowserServiceCompat? = null

  @Volatile
  private var reactContextRef: ReactContext? = null

  @Volatile
  private var lastDurationMs: Long = 0

  @Volatile
  var queueJson: String = "[]"
    private set

  @Volatile
  var browseJson: String = "{}"
    private set

  @Volatile
  var recentJson: String = "[]"
    private set

  @Volatile
  var nowPlayingMediaId: String? = null
    private set

  @Volatile
  var nowPlayingTitle: String = "Home Cinema Music"
    private set

  @Volatile
  var nowPlayingArtist: String = "Home Cinema"
    private set

  @Volatile
  var nowPlayingArtwork: String = ""
    private set

  fun attachSession(session: MediaSessionCompat) {
    sessionRef = session
  }

  fun attachBrowser(service: MediaBrowserServiceCompat) {
    browserRef = service
  }

  fun attachReactContext(ctx: ReactContext?) {
    reactContextRef = ctx
  }

  fun detachSession(session: MediaSessionCompat) {
    if (sessionRef === session) sessionRef = null
  }

  fun detachBrowser(service: MediaBrowserServiceCompat) {
    if (browserRef === service) browserRef = null
  }

  fun registerReceiver(context: Context): BroadcastReceiver {
    val receiver =
      object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
          if (intent?.action != ACTION_UPDATE) return
          val json = intent.getStringExtra(EXTRA_JSON) ?: return
          applySessionJson(ctx ?: return, json)
        }
      }
    val filter = IntentFilter(ACTION_UPDATE)
    if (Build.VERSION.SDK_INT >= 33) {
      context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
    } else {
      @Suppress("DEPRECATION")
      context.registerReceiver(receiver, filter)
    }
    val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    prefs.getString(KEY_QUEUE, null)?.let { queueJson = it }
    prefs.getString(KEY_BROWSE, null)?.let { browseJson = it }
    prefs.getString(KEY_RECENT, null)?.let { recentJson = it }
    prefs.getString(KEY_SESSION, null)?.let { applySessionJson(context, it, persist = false) }
    return receiver
  }

  fun applyQueueJson(context: Context, json: String) {
    queueJson = json
    context
      .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
      .edit()
      .putString(KEY_QUEUE, json)
      .apply()
    notifyBrowse("queue", "now", "recent")
  }

  fun applyBrowseJson(context: Context, json: String) {
    browseJson = json
    context
      .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
      .edit()
      .putString(KEY_BROWSE, json)
      .apply()
    notifyBrowse("root", "artists", "recent")
  }

  fun applyRecentJson(context: Context, json: String) {
    recentJson = json
    context
      .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
      .edit()
      .putString(KEY_RECENT, json)
      .apply()
    notifyBrowse("recent", "root")
  }

  private fun notifyBrowse(vararg ids: String) {
    try {
      val b = browserRef ?: return
      for (id in ids) b.notifyChildrenChanged(id)
    } catch (_: Exception) {
    }
  }

  fun applySessionJson(context: Context, json: String, persist: Boolean = true) {
    if (persist) {
      context
        .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        .edit()
        .putString(KEY_SESSION, json)
        .apply()
    }
    val session = sessionRef ?: return
    try {
      val o = JSONObject(json)
      val cleared = o.optBoolean("cleared", false)
      if (cleared) {
        lastDurationMs = 0
        nowPlayingMediaId = null
        nowPlayingTitle = "Home Cinema Music"
        nowPlayingArtist = "Home Cinema"
        nowPlayingArtwork = ""
        session.isActive = false
        session.setPlaybackState(
          PlaybackStateCompat.Builder()
            .setActions(defaultActions())
            .setState(PlaybackStateCompat.STATE_NONE, 0, 0f)
            .build(),
        )
        return
      }
      val title = o.optString("title", "").ifBlank { "Home Cinema Music" }
      val artist = o.optString("artist", "").ifBlank { "Home Cinema" }
      val album = o.optString("album", "")
      val artwork = o.optString("artworkUri", "")
      val playing = o.optBoolean("playing", false)
      val positionMs = o.optLong("positionMs", 0L).coerceAtLeast(0L)
      var durationMs = o.optLong("durationMs", 0L)
      if (durationMs <= 0L && lastDurationMs > 0L) {
        durationMs = lastDurationMs
      }
      if (durationMs > 0L) {
        lastDurationMs = durationMs
      }
      val mediaId = o.optString("mediaId", "").ifBlank { null }
      nowPlayingMediaId = mediaId
      nowPlayingTitle = title
      nowPlayingArtist = artist
      nowPlayingArtwork = artwork

      val meta =
        MediaMetadataCompat.Builder()
          .putString(MediaMetadataCompat.METADATA_KEY_TITLE, title)
          .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, artist)
          .putString(MediaMetadataCompat.METADATA_KEY_DISPLAY_TITLE, title)
          .putString(MediaMetadataCompat.METADATA_KEY_DISPLAY_SUBTITLE, artist)
      if (album.isNotBlank()) {
        meta.putString(MediaMetadataCompat.METADATA_KEY_ALBUM, album)
      }
      if (artwork.isNotBlank()) {
        meta.putString(MediaMetadataCompat.METADATA_KEY_ART_URI, artwork)
        meta.putString(MediaMetadataCompat.METADATA_KEY_DISPLAY_ICON_URI, artwork)
        meta.putString(MediaMetadataCompat.METADATA_KEY_ALBUM_ART_URI, artwork)
      }
      if (mediaId != null) {
        meta.putString(MediaMetadataCompat.METADATA_KEY_MEDIA_ID, mediaId)
      }
      if (durationMs > 0L) {
        meta.putLong(MediaMetadataCompat.METADATA_KEY_DURATION, durationMs)
      }
      session.setMetadata(meta.build())

      session.setPlaybackState(
        PlaybackStateCompat.Builder()
          .setActions(defaultActions())
          .setState(
            if (playing) PlaybackStateCompat.STATE_PLAYING else PlaybackStateCompat.STATE_PAUSED,
            positionMs,
            if (playing) 1f else 0f,
          )
          .build(),
      )
      if (!session.isActive) {
        session.isActive = true
      }
    } catch (_: Exception) {
      /* malformed JSON from JS */
    }
  }

  fun parseQueueItems(): JSONArray {
    return try {
      JSONArray(queueJson)
    } catch (_: Exception) {
      JSONArray()
    }
  }

  fun parseRecentItems(): JSONArray {
    return try {
      JSONArray(recentJson)
    } catch (_: Exception) {
      JSONArray()
    }
  }

  fun parseBrowseRoot(): JSONObject {
    return try {
      JSONObject(browseJson)
    } catch (_: Exception) {
      JSONObject()
    }
  }

  /**
   * Prefer in-process RN event (no Activity). Falls back to false so caller can deep-link.
   */
  fun emitCommand(command: String, extras: Map<String, String> = emptyMap()): Boolean {
    val ctx = reactContextRef ?: return false
    if (!ctx.hasActiveReactInstance()) return false
    return try {
      val map: WritableMap = Arguments.createMap()
      map.putString("command", command)
      for ((k, v) in extras) map.putString(k, v)
      ctx
        .getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter::class.java)
        .emit("HomeCinemaMediaCommand", map)
      true
    } catch (_: Exception) {
      false
    }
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
}
