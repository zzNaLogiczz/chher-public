package com.chhreader.chh_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** 独立的类名,免得和插件自带的 FileProvider 在清单合并时撞上。 */
class MuseumFileProvider : FileProvider()

/** 馆藏导出的系统交互:分享、存到文件、选备份包。不需要存储权限。 */
internal class FilesBridge(
    private val activity: Activity,
    engine: FlutterEngine,
) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "chh/files")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pendingSave: MethodChannel.Result? = null
    private var saveSource: File? = null
    private var pendingPick: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "share" -> share(
                    call.argument<List<String>>("paths").orEmpty(),
                    call.argument<String>("mime") ?: "*/*",
                    result,
                )
                "saveTo" -> save(
                    call.argument<String>("path"),
                    call.argument<String>("name"),
                    call.argument<String>("mime") ?: "*/*",
                    result,
                )
                "pick" -> pick(result)
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    /** 只交出自己 cache 里的文件。 */
    private fun cached(path: String?): File? {
        val file = File(path ?: return null).canonicalFile
        val root = activity.cacheDir.canonicalPath + File.separator
        return file.takeIf { it.isFile && it.path.startsWith(root) }
    }

    private fun share(paths: List<String>, mime: String, result: MethodChannel.Result) {
        try {
            val uris = ArrayList<Uri>(
                paths.map {
                    FileProvider.getUriForFile(
                        activity, "${activity.packageName}.share", cached(it)!!,
                    )
                },
            )
            require(uris.isNotEmpty())
            val send = Intent(if (uris.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE)
            send.type = mime
            if (uris.size == 1) {
                send.putExtra(Intent.EXTRA_STREAM, uris.first())
            } else {
                send.putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
            }
            val clip = ClipData.newRawUri(null, uris.first())
            uris.drop(1).forEach { clip.addItem(ClipData.Item(it)) }
            send.clipData = clip
            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            activity.startActivity(Intent.createChooser(send, null))
            result.success(null)
        } catch (error: Exception) {
            result.error("share_failed", error.javaClass.simpleName, null)
        }
    }

    private fun save(path: String?, name: String?, mime: String, result: MethodChannel.Result) {
        val file = cached(path)
        if (file == null || name == null || pendingSave != null) {
            result.error("save_failed", null, null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mime)
            .putExtra(Intent.EXTRA_TITLE, name)
        try {
            pendingSave = result
            saveSource = file
            activity.startActivityForResult(intent, REQUEST_SAVE)
        } catch (error: ActivityNotFoundException) {
            pendingSave = null
            saveSource = null
            result.error("save_failed", error.javaClass.simpleName, null)
        }
    }

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("pick_failed", null, null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
        try {
            pendingPick = result
            activity.startActivityForResult(intent, REQUEST_OPEN)
        } catch (error: ActivityNotFoundException) {
            pendingPick = null
            result.error("pick_failed", error.javaClass.simpleName, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
        when (requestCode) {
            REQUEST_SAVE -> {
                val result = pendingSave ?: return true
                val source = saveSource
                pendingSave = null
                saveSource = null
                if (uri == null || source == null) {
                    result.success(false)
                } else {
                    work(result) {
                        activity.contentResolver.openOutputStream(uri, "wt")!!.use { out ->
                            source.inputStream().use { it.copyTo(out) }
                        }
                        true
                    }
                }
            }
            REQUEST_OPEN -> {
                val result = pendingPick ?: return true
                pendingPick = null
                if (uri == null) {
                    result.success(null)
                } else {
                    work(result) {
                        val dir = File(activity.cacheDir, "museum_import")
                        dir.deleteRecursively()
                        dir.mkdirs()
                        val copy = File(dir, "${UUID.randomUUID()}.chhers")
                        activity.contentResolver.openInputStream(uri)!!.use { input ->
                            copy.outputStream().use { input.copyTo(it) }
                        }
                        copy.path
                    }
                }
            }
            else -> return false
        }
        return true
    }

    private fun work(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (error: Exception) {
                main.post { result.error("files_failed", error.javaClass.simpleName, null) }
            }
        }
    }

    private companion object {
        const val REQUEST_SAVE = 0x4350
        const val REQUEST_OPEN = 0x4351
    }
}
