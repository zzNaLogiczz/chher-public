package com.chhreader.chh_app

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.util.zip.CRC32

fun main() {
    fun stripped(bytes: ByteArray, png: Boolean): ByteArray = ByteArrayOutputStream().use {
        ImageOutputMetadata.strip(bytes.inputStream(), it, png)
        it.toByteArray()
    }

    fun png(vararg chunks: String): ByteArray = ByteArrayOutputStream().use { bytes ->
        DataOutputStream(bytes).use { output ->
            output.writeLong(0x89504e470d0a1a0aUL.toLong())
            for (chunk in chunks) {
                val type = chunk.toByteArray()
                val payload = if (chunk == "IDAT") ByteArray(DEFAULT_BUFFER_SIZE + 1) else byteArrayOf()
                val crc = CRC32().apply { update(type); update(payload) }
                output.writeInt(payload.size)
                output.write(type)
                output.write(payload)
                output.writeInt(crc.value.toInt())
            }
        }
        bytes.toByteArray()
    }
    val cleanPng = png("IHDR", "sRGB", "tRNS", "IDAT", "IEND")
    check(stripped(png("IHDR", "eXIf", "iCCP", "tEXt", "sBIT", "sRGB", "tRNS", "IDAT", "IEND"), true)
        .contentEquals(cleanPng))

    fun jpeg(vararg markers: Int): ByteArray = ByteArrayOutputStream().use { bytes ->
        DataOutputStream(bytes).use { output ->
            output.writeShort(0xffd8)
            for (marker in markers) {
                output.writeShort(0xff00 or marker)
                output.writeShort(3)
                output.writeByte(0x42)
            }
            output.writeLong(0xffda00030023ffd9UL.toLong())
        }
        bytes.toByteArray()
    }
    check(stripped(jpeg(0xe0, 0xe1, 0xe2, 0xed, 0xfe, 0xc0, 0xdb), false)
        .contentEquals(jpeg(0xe0, 0xc0, 0xdb)))
    println("PNG and fallback JPEG metadata removal passed")
}
