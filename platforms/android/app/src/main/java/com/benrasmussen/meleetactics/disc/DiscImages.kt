// SPDX-License-Identifier: GPL-3.0-or-later
// Melee's own art off the player's disc, for the menus the app draws itself:
// files from the disc's root directory, the data section of an HSD archive,
// GameCube palette images (CI4, CI8) as Bitmaps, the stock icons (IfAll) and
// the character select screen's icons and portraits (MnSlChr). The twin of the
// iOS app's DiscImages.swift, StockIcons.swift and SelectScreenArt.swift.
package com.benrasmussen.meleetactics.disc

import android.graphics.Bitmap
import java.io.File
import java.io.RandomAccessFile

/** The data section of an HSD archive (a .dat/.usd file), read big-endian. */
class HSDData private constructor(private val b: ByteArray) {
    val count get() = b.size

    fun u16(o: Int): Int = if (o < 0 || o + 2 > b.size) 0 else (b[o].u shl 8) or b[o + 1].u
    fun u32(o: Int): Int =
        if (o < 0 || o + 4 > b.size) 0 else (b[o].u shl 24) or (b[o + 1].u shl 16) or (b[o + 2].u shl 8) or b[o + 3].u

    fun isPointer(p: Int) = p > 0 && p < b.size && p % 4 == 0

    /** An image descriptor's width, height and format (HSD_ImageDesc). */
    fun shape(desc: Int) = Triple(u16(desc + 4), u16(desc + 6), u32(desc + 8))

    /** A palette (CI4 or CI8) image from its image and palette descriptors. */
    fun paletteImage(desc: Int, tlut: Int): Bitmap? {
        val (w, h, format) = shape(desc)
        val pixels = u32(desc)
        val lut = u32(tlut)
        val lutFormat = u32(tlut + 4)
        val ci8 = format == 9
        if ((format != 8 && !ci8) || w <= 0 || h <= 0 || w % 8 != 0 || h % (if (ci8) 4 else 8) != 0 ||
            pixels + (if (ci8) w * h else w * h / 2) > b.size || !isPointer(lut)
        ) return null
        val argb = IntArray(w * h)
        fun put(x: Int, y: Int, index: Int) {
            argb[y * w + x] = colour(u16(lut + index * 2), lutFormat)
        }
        if (ci8) {
            // 8x4 tiles, a byte a pixel.
            for (ty in 0 until h / 4) for (tx in 0 until w / 8) {
                val tile = pixels + (ty * (w / 8) + tx) * 32
                for (p in 0 until 32) put(tx * 8 + p % 8, ty * 4 + p / 8, b[tile + p].u)
            }
        } else {
            // 8x8 tiles, two pixels a byte.
            for (ty in 0 until h / 8) for (tx in 0 until w / 8) {
                val tile = pixels + (ty * (w / 8) + tx) * 32
                for (p in 0 until 64) {
                    val v = b[tile + (p shr 1)].u
                    put(tx * 8 + (p and 7), ty * 8 + (p shr 3), if (p and 1 != 0) v and 15 else v shr 4)
                }
            }
        }
        return Bitmap.createBitmap(argb, w, h, Bitmap.Config.ARGB_8888)
    }

    companion object {
        fun from(file: ByteArray): HSDData? {
            if (file.size <= 0x20) return null
            val size = ((file[4].u shl 24) or (file[5].u shl 16) or (file[6].u shl 8) or file[7].u)
            if (size <= 0 || 0x20 + size > file.size) return null
            return HSDData(file.copyOfRange(0x20, 0x20 + size))
        }

        // A GX palette entry as ARGB.
        private fun colour(v: Int, format: Int): Int {
            fun c(x: Int, max: Int) = x * 255 / max
            val (r, g, bl, a) = when (format) {
                2 -> if (v and 0x8000 != 0) listOf(c((v shr 10) and 31, 31), c((v shr 5) and 31, 31), c(v and 31, 31), 255)
                else listOf(((v shr 8) and 15) * 17, ((v shr 4) and 15) * 17, (v and 15) * 17, c((v shr 12) and 7, 7))
                1 -> listOf(c(v shr 11, 31), c((v shr 5) and 63, 63), c(v and 31, 31), 255)
                else -> listOf(v and 255, v and 255, v and 255, v shr 8)
            }
            return (a shl 24) or (r shl 16) or (g shl 8) or bl
        }
    }
}

private val Byte.u get() = toInt() and 0xff

object DiscFiles {
    /** A file in the disc's root directory, by name (the first that exists),
     *  from a plain image; null for a compressed one, which needs nod. */
    fun read(disc: File, names: List<String>): ByteArray? {
        if (disc.extension.lowercase() !in listOf("iso", "gcm")) return null
        return runCatching {
            RandomAccessFile(disc, "r").use { f ->
                fun read(offset: Long, length: Int): ByteArray {
                    val out = ByteArray(length)
                    f.seek(offset)
                    f.readFully(out)
                    return out
                }
                fun u32(b: ByteArray, o: Int) =
                    ((b[o].u.toLong() shl 24) or (b[o + 1].u.toLong() shl 16) or (b[o + 2].u.toLong() shl 8) or b[o + 3].u.toLong())
                val header = read(0x424, 8)
                val fst = read(u32(header, 0), u32(header, 4).toInt())
                val count = u32(fst, 8).toInt()
                val strings = count * 12
                for (want in names) {
                    for (i in 1 until count) {
                        val e = i * 12
                        if (fst[e].toInt() != 0) continue // a directory
                        var at = strings + (u32(fst, e) and 0xffffff).toInt()
                        val name = StringBuilder()
                        while (at < fst.size && fst[at].toInt() != 0) name.append(fst[at++].u.toChar())
                        if (name.toString() == want) return@use read(u32(fst, e + 4), u32(fst, e + 8).toInt())
                    }
                }
                null
            }
        }.getOrNull()
    }
}

/** The fighters' stock icons: the 24x24 CI4 images of IfAll.dat's stock icon
 *  texture animation; image N is the default costume of icon slot N. */
object StockIcons {
    fun load(disc: File): Map<Int, Bitmap>? {
        val data = DiscFiles.read(disc, listOf("IfAll.usd", "IfAll.dat"))?.let(HSDData::from) ?: return null
        var at = 0
        while (at + 0x18 <= data.count) {
            val here = at
            at += 4
            val images = data.u16(here + 0x14)
            if (images < 26 || images != data.u16(here + 0x16) || data.u32(here + 4) > 8) continue
            val imageTable = data.u32(here + 0xc)
            val tlutTable = data.u32(here + 0x10)
            if (!data.isPointer(imageTable) || !data.isPointer(tlutTable)) continue
            val first = data.u32(imageTable)
            if (!data.isPointer(first) || data.shape(first) != Triple(24, 24, 8)) continue
            return (0 until 26).mapNotNull { kind ->
                // gm_80168B34: Zelda and Sheik are split by the fighter, and
                // every kind after Sheik is one down.
                val slot = if (kind == 19) 25 else if (kind > 19) kind - 1 else kind
                data.paletteImage(data.u32(imageTable + slot * 4), data.u32(tlutTable + slot * 4))?.let { kind to it }
            }.toMap()
        }
        return null
    }
}

/** Melee's character select screen art (MnSlChr.usd): the grid icons with
 *  their name plates (the first 25 64x56 CI8 textures, in iconOrder; Sheik has
 *  none) and the portraits (a texture animation of 118 136x188 CI8 images,
 *  costume by costume, the first 25 every fighter's default by kind, Sheik
 *  left out). Empty maps when the disc does not have them where expected. */
class SelectScreenArt(val icons: Map<Int, Bitmap> = emptyMap(), val portraits: Map<Int, Bitmap> = emptyMap()) {
    companion object {
        private val iconOrder = listOf(8, 7, 5, 12, 17, 1, 0, 2, 11, 14, 4, 16, 18, 6, 13, 15, 10, 3, 9, 23, 24, 21, 20, 25, 22)
        private const val SHEIK = 19

        fun load(disc: File): SelectScreenArt? {
            val data = DiscFiles.read(disc, listOf("MnSlChr.usd", "MnSlChr.dat"))?.let(HSDData::from) ?: return null
            val art = SelectScreenArt(icons(data), portraits(data))
            return if (art.icons.isEmpty() && art.portraits.isEmpty()) null else art
        }

        // Texture objects (HSD_TObjDesc) carry their image and palette
        // descriptors at 0x4C and 0x50; the grid icons are the 64x56 CI8 ones.
        private fun icons(data: HSDData): Map<Int, Bitmap> {
            val seen = HashSet<Int>()
            val found = ArrayList<Bitmap>()
            var at = 0
            while (at + 0x58 <= data.count && found.size < iconOrder.size) {
                val desc = data.u32(at + 0x4c)
                val tlut = data.u32(at + 0x50)
                at += 4
                if (!data.isPointer(desc) || !data.isPointer(tlut) || data.shape(desc) != Triple(64, 56, 9) ||
                    data.u32(tlut + 4) > 2 || !seen.add(data.u32(desc))
                ) continue
                data.paletteImage(desc, tlut)?.let(found::add)
            }
            return if (found.size == iconOrder.size) iconOrder.zip(found).toMap() else emptyMap()
        }

        // The portrait texture animation (HSD_TexAnim: image and palette tables
        // at 0xC and 0x10, their lengths at 0x14 and 0x16).
        private fun portraits(data: HSDData): Map<Int, Bitmap> {
            var at = 0
            while (at + 0x18 <= data.count) {
                val here = at
                at += 4
                val images = data.u16(here + 0x14)
                if (images < 25 || images != data.u16(here + 0x16) || data.u32(here + 4) > 32) continue
                val imageTable = data.u32(here + 0xc)
                val tlutTable = data.u32(here + 0x10)
                if (!data.isPointer(imageTable) || !data.isPointer(tlutTable)) continue
                val first = data.u32(imageTable)
                if (!data.isPointer(first) || data.shape(first) != Triple(136, 188, 9)) continue
                return (0 until 26).filter { it != SHEIK }.mapNotNull { kind ->
                    val index = if (kind > SHEIK) kind - 1 else kind
                    data.paletteImage(data.u32(imageTable + index * 4), data.u32(tlutTable + index * 4))?.let { kind to it }
                }.toMap()
            }
            return emptyMap()
        }
    }
}
