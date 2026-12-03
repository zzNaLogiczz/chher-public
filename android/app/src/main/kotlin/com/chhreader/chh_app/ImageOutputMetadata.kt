package com.chhreader.chh_app

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.InputStream
import java.io.OutputStream

/** Keep the generated raster and its format markers, regardless of platform encoder metadata. */
internal object ImageOutputMetadata {
    fun strip(input: InputStream, output: OutputStream, png: Boolean) {
        val source = DataInputStream(input)
        val target = DataOutputStream(output)
        val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
        if (png) {
            source.readFully(buffer, 0, 8)
            target.write(buffer, 0, 8)
            val type = ByteArray(4)
            while (true) {
                val size = source.readInt()
                check(size in 0..Int.MAX_VALUE - 4)
                source.readFully(type)
                val chunk = type.toString(Charsets.US_ASCII)
                val keep = (type[0].toInt() and 0x20) == 0 || chunk == "sRGB" || chunk == "tRNS"
                if (keep) {
                    target.writeInt(size)
                    target.write(type)
                }
                transfer(source, target, buffer, size + 4, keep)
                if (chunk == "IEND") return
            }
        }

        check(source.readUnsignedShort() == 0xffd8)
        target.writeShort(0xffd8)
        while (true) {
            check(source.readUnsignedByte() == 0xff)
            val marker = source.readUnsignedByte()
            if (marker == 0xda) {
                target.writeShort(0xffda)
                source.copyTo(target)
                return
            }
            val size = source.readUnsignedShort()
            check(size >= 2)
            val keep = marker !in 0xe1..0xef && marker != 0xfe
            if (keep) {
                target.writeShort(0xff00 or marker)
                target.writeShort(size)
            }
            transfer(source, target, buffer, size - 2, keep)
        }
    }

    private fun transfer(
        source: DataInputStream, target: DataOutputStream, buffer: ByteArray,
        bytes: Int, keep: Boolean,
    ) {
        var remaining = bytes
        while (remaining > 0) {
            val count = minOf(remaining, buffer.size)
            source.readFully(buffer, 0, count)
            if (keep) target.write(buffer, 0, count)
            remaining -= count
        }
    }
}
