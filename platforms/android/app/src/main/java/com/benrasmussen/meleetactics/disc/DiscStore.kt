// SPDX-License-Identifier: GPL-3.0-or-later
// The player's own Melee disc. The first launch asks for it, the app keeps a
// copy in its own storage (as the page keeps one in the browser's), and later
// launches go straight into the game. Nothing from the disc ships with the
// app or leaves the device. The twin of the iOS app's DiscStore.swift.
package com.benrasmussen.meleetactics.disc

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File
import java.io.IOException
import java.io.InputStream

/** The first n bytes as text (InputStream.readNBytes is API 33). */
private fun InputStream.head(n: Int): String {
    val bytes = ByteArray(n)
    var got = 0
    while (got < n) {
        val r = read(bytes, got, n - got)
        if (r < 0) break
        got += r
    }
    return String(bytes, 0, got, Charsets.ISO_8859_1)
}

object DiscStore {
    /** Plain images are checked here; the compressed ones nod reads are
     *  checked by the game when it opens them. */
    val extensions = listOf("iso", "gcm", "ciso", "rvz", "gcz", "wbfs")

    private fun folder(context: Context) = File(context.filesDir, "disc")

    /** Where a disc can also be dropped by hand (adb push, a file manager):
     *  Android/data/<package>/files. */
    private fun dropFolder(context: Context) = context.getExternalFilesDir(null)

    /** The remembered disc, or one dropped into the app's folder; null when none. */
    fun remembered(context: Context): File? {
        val dir = folder(context)
        val name = File(dir, "done").takeIf { it.exists() }?.readText()?.trim()
        if (name != null) {
            val disc = File(dir, name)
            if (disc.exists() && isMelee(disc) != false) return disc
        }
        return dropFolder(context)?.listFiles()?.firstOrNull {
            it.extension.lowercase() in extensions && isMelee(it) != false
        }
    }

    fun forget(context: Context) {
        folder(context).deleteRecursively()
    }

    /** True for a GALE01 image, false for something else, null when this kind
     *  of file cannot be checked without nod (a compressed image). */
    fun isMelee(file: File): Boolean? {
        if (file.extension.lowercase() !in listOf("iso", "gcm")) return null
        return runCatching { file.inputStream().use { it.head(6) == "GALE01" } }.getOrDefault(false)
    }

    private fun displayName(context: Context, uri: Uri): String {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0) ?: "disc.iso"
        }
        return uri.lastPathSegment ?: "disc.iso"
    }

    /** Copy a disc the player chose into the app's storage, reporting progress
     *  (0..1). Blocking: run it off the main thread. The copy is written whole
     *  before it counts. */
    fun remember(context: Context, uri: Uri, progress: (Float) -> Unit): File {
        val ext = displayName(context, uri).substringAfterLast('.', "iso").lowercase()
        val resolver = context.contentResolver
        val size = resolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
        if (ext in listOf("iso", "gcm")) {
            val head = resolver.openInputStream(uri)?.use { it.head(6) }
            if (head != "GALE01") throw IOException("That is not a Super Smash Bros. Melee (GALE01) disc image.")
        }
        val dir = folder(context)
        if (size > 0 && dir.parentFile!!.usableSpace < size + (64L shl 20)) {
            throw IOException("There is not enough free space on this device for the disc.")
        }
        forget(context)
        dir.mkdirs()
        val name = "melee.$ext"
        val target = File(dir, name)
        resolver.openInputStream(uri)!!.use { input ->
            target.outputStream().use { output ->
                val buffer = ByteArray(8 shl 20)
                var copied = 0L
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    output.write(buffer, 0, n)
                    copied += n
                    if (size > 0) progress(copied.toFloat() / size)
                }
            }
        }
        File(dir, "done").writeText(name)
        return target
    }
}
