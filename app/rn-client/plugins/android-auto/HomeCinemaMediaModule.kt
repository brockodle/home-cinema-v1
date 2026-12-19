package com.brockbit.homecinema.rn.media

import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod

/**
 * RN bridge: push now-playing + queue + browse tree into [HomeCinemaMediaSessionHub].
 */
class HomeCinemaMediaModule(
  private val reactContext: ReactApplicationContext,
) : ReactContextBaseJavaModule(reactContext) {
  override fun getName(): String = "HomeCinemaMedia"

  override fun initialize() {
    super.initialize()
    HomeCinemaMediaSessionHub.attachReactContext(reactContext)
  }

  override fun invalidate() {
    HomeCinemaMediaSessionHub.attachReactContext(null)
    super.invalidate()
  }

  @ReactMethod
  fun updateSession(json: String) {
    HomeCinemaMediaSessionHub.applySessionJson(reactContext, json)
  }

  @ReactMethod
  fun updateQueue(json: String) {
    HomeCinemaMediaSessionHub.applyQueueJson(reactContext, json)
  }

  @ReactMethod
  fun updateBrowse(json: String) {
    HomeCinemaMediaSessionHub.applyBrowseJson(reactContext, json)
  }

  @ReactMethod
  fun updateRecent(json: String) {
    HomeCinemaMediaSessionHub.applyRecentJson(reactContext, json)
  }
}
