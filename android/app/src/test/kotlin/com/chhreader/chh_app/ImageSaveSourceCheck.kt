package com.chhreader.chh_app

import java.io.File
import java.nio.file.Files

/** Standalone JVM boundary check; no Android runtime or filesystem permissions. */
fun main() {
    val root = Files.createTempDirectory("image-save-check-").toFile()
    try {
        val cache = File(root, "cache").apply { mkdirs() }
        val codeCache = File(root, "code_cache").apply { mkdirs() }
        fun allowed(file: File?) = ImageBridge.isSaveSource(file, cache, codeCache)
        fun image(parent: File, name: String = "source") =
            File(parent, name).apply { parent.mkdirs(); writeText("fixture") }
        check(allowed(image(cache)))
        check(allowed(image(File(codeCache, "chher-image-lease-1"))))
        check(!allowed(null))
        check(!allowed(codeCache))
        check(!allowed(File(cache, "missing")))
        val outside = image(File(root, "files"))
        check(!allowed(outside))
        check(!allowed(image(File(root, "cache-other"))))
        check(!allowed(File(cache, "../files/source")))
        val escape = File(codeCache, "escape")
        Files.createSymbolicLink(escape.toPath(), outside.toPath())
        check(!allowed(escape))

        val files = File(root, "files")
        val drafts = File(files, "thread-drafts-v1")
        val forum = File(drafts, "123")
        val photos = File(forum, "photos")
        fun draftSource(file: File?) = ImageBridge.isDraftSource(file, files)
        val photo = image(photos, "photo.jpg")
        val metadata = image(forum, "draft.json")
        check(draftSource(photo))
        check(!allowed(photo))
        check(!draftSource(null))
        check(!draftSource(photos))
        check(!draftSource(File(photos, "missing.jpg")))
        check(!draftSource(metadata))
        check(draftSource(image(File(drafts, "reply-123-0/photos"), "photo.jpg")))
        check(draftSource(image(File(drafts, "reply-123-456/photos"), "photo.gif")))
        check(!draftSource(image(File(drafts, "reply-123-/photos"), "photo.jpg")))
        check(!draftSource(image(File(drafts, "reply-abc-456/photos"), "photo.jpg")))
        check(!draftSource(image(File(drafts, "board/photos"), "photo.jpg")))
        check(!draftSource(image(File(drafts, "１２３/photos"), "photo.jpg")))
        check(!draftSource(image(File(photos, "nested"), "photo.jpg")))
        check(!draftSource(image(File(files, "thread-drafts-v1-copy/123/photos"), "photo.jpg")))
        val draftEscape = File(photos, "escape.jpg")
        Files.createSymbolicLink(draftEscape.toPath(), outside.toPath())
        check(!draftSource(draftEscape))
        val otherForum = File(root, "other/456")
        val otherPhoto = image(File(otherForum, "photos"), "photo.jpg")
        val linkedForum = File(drafts, "456")
        Files.createSymbolicLink(linkedForum.toPath(), otherForum.toPath())
        check(!draftSource(File(linkedForum, "photos/${otherPhoto.name}")))
        println("Image export and draft-open boundary checks passed")
    } finally {
        root.deleteRecursively()
    }
}
