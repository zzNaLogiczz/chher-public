package com.chhreader.chh_app

import io.flutter.embedding.engine.systemchannels.ProcessTextChannel.ProcessTextMethodHandler

/** The engine caches activity resolution, but looks up labels for every query. */
internal class CachedProcessTextHandler(
    private val plugin: ProcessTextMethodHandler,
) : ProcessTextMethodHandler by plugin {
    @Volatile private var revision = 0L
    private var cachedRevision = -1L
    private var actions = emptyMap<String, String>()

    // Queries are serialized by the lookup worker. Only invalidation arrives from the UI thread.
    override fun queryTextActions(): Map<String, String> {
        val currentRevision = revision
        if (cachedRevision != currentRevision) {
            actions = plugin.queryTextActions()
            cachedRevision = currentRevision
        }
        return actions
    }

    fun invalidate() {
        revision++
    }
}
