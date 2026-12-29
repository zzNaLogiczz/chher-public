package com.chhreader.chh_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.LocaleList
import android.os.Looper
import android.util.Log
import android.window.BackEvent
import android.view.Display
import android.view.Surface
import android.view.SurfaceHolder
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.text.ProcessTextPlugin
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/** A per-window preference. Battery saver, user settings and OEM policy still win. */
class MainActivity : FlutterActivity() {
    private val maxRefreshHz = 120f
    private var resumed = false
    private var requestedMode: Display.Mode? = null
    private var flutterSurface: FlutterSurfaceView? = null
    private var channel: MethodChannel? = null
    private var sessionChannel: MethodChannel? = null
    private var formattingGestureChannel: MethodChannel? = null
    private var editorTouchBridge: EditorTouchBridge? = null
    private var composerBackBridge: ComposerBackBridge? = null
    private var updateBridge: UpdateBridge? = null
    private var imageBridge: ImageBridge? = null
    private var filesBridge: FilesBridge? = null
    private var notificationBridge: NotificationBridge? = null
    private var accountsBridge: AccountsBridge? = null
    private var motionBridge: MotionBridge? = null
    private var supportBridge: SupportBridge? = null
    private var processTextHandler: CachedProcessTextHandler? = null
    private var processTextLocales: LocaleList? = null
    private var surfaceVoteHz = 0f
    private var lastError: String? = null
    private var originalModeId = 0
    private var originalRefreshRate = 0f
    private var backProgressEvents = 0
    private var lastBackProgress = 0f

    private val textProcessorPackageChanges = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            processTextHandler?.invalidate()
        }
    }

    // Observe the embedding's existing callback, without registering a competing
    // callback. One start/end summary distinguishes missing native progress from
    // a Dart route declining the stream; never log or allocate on every update.
    override fun startBackGesture(backEvent: BackEvent) {
        backProgressEvents = 0
        lastBackProgress = backEvent.progress
        val touch = when {
            backEvent.touchX.isNaN() || backEvent.touchY.isNaN() -> "missing"
            backEvent.touchX == 0f && backEvent.touchY == 0f -> "zero"
            else -> "present"
        }
        Log.i("ChherBack", "start api=${Build.VERSION.SDK_INT} touch=$touch progress=$lastBackProgress edge=${backEvent.swipeEdge}")
        super.startBackGesture(backEvent)
    }

    override fun updateBackGestureProgress(backEvent: BackEvent) {
        backProgressEvents++
        lastBackProgress = backEvent.progress
        super.updateBackGestureProgress(backEvent)
    }

    override fun commitBackGesture() {
        Log.i("ChherBack", "commit updates=$backProgressEvents progress=$lastBackProgress")
        backProgressEvents = 0
        lastBackProgress = 0f
        super.commitBackGesture()
    }

    override fun cancelBackGesture() {
        Log.i("ChherBack", "cancel updates=$backProgressEvents progress=$lastBackProgress")
        backProgressEvents = 0
        lastBackProgress = 0f
        super.cancelBackGesture()
    }

    private val surfaceCallback = object : SurfaceHolder.Callback {
        override fun surfaceCreated(holder: SurfaceHolder) {
            if (resumed) requestPreferredRefresh()
        }
        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            if (resumed) requestSurfaceRate(holder.surface, requestedMode?.refreshRate ?: 0f)
        }
        override fun surfaceDestroyed(holder: SurfaceHolder) {
            surfaceVoteHz = 0f
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val processText = flutterEngine.processTextChannel
        val plugin = flutterEngine.plugins.get(ProcessTextPlugin::class.java) as? ProcessTextPlugin
        processTextHandler = plugin?.let {
            val handler = CachedProcessTextHandler(it)
            processText.setMethodHandler(handler)
            processText.channel.setMethodCallHandler { call, result ->
                if (call.method == "ProcessText.queryTextActions") {
                    textActionQueries.execute {
                        // PackageManager lookup can block. Reply on the main thread to publish
                        // the plugin's resolved activities before it can launch one.
                        try {
                            val actions = handler.queryTextActions()
                            textActionReplies.post { result.success(actions) }
                        } catch (failure: RuntimeException) {
                            textActionReplies.post { result.error("error", failure.message, null) }
                        }
                    }
                } else {
                    processText.parsingMethodHandler.onMethodCall(call, result)
                }
            }
            handler
        }
        editorTouchBridge?.dispose()
        editorTouchBridge = EditorTouchBridge(this, flutterEngine)
        composerBackBridge?.dispose()
        composerBackBridge = ComposerBackBridge(this, flutterEngine)
        updateBridge?.dispose()
        updateBridge = UpdateBridge(this, flutterEngine)
        imageBridge?.dispose()
        imageBridge = ImageBridge(this, flutterEngine)
        filesBridge?.dispose()
        filesBridge = FilesBridge(this, flutterEngine)
        notificationBridge?.dispose()
        notificationBridge = NotificationBridge(this, flutterEngine)
        accountsBridge?.dispose()
        accountsBridge = AccountsBridge(this, flutterEngine)
        motionBridge?.dispose()
        motionBridge = MotionBridge(this, flutterEngine) {
            currentDisplay()?.rotation ?: Surface.ROTATION_0
        }
        supportBridge?.dispose()
        supportBridge = SupportBridge(this, flutterEngine)
        formattingGestureChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "chh/formatting_edge_gestures"
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method != "setExclusionRects") {
                    result.notImplemented()
                } else if (setFormattingGestureExclusion(call.arguments)) {
                    result.success(null)
                } else {
                    result.error("invalid_rectangles", "Expected up to two editor edge rectangles", null)
                }
            }
        }
        sessionChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chh/session")
        sessionChannel?.setMethodCallHandler { call, result ->
            if (call.method != "flushCookies") {
                result.notImplemented()
            } else {
                // flush performs disk I/O; finish it before reporting login success.
                Thread {
                    try {
                        CookieManager.getInstance().flush()
                        runOnUiThread { result.success(null) }
                    } catch (error: Exception) {
                        runOnUiThread { result.error("cookie_flush_failed", error.javaClass.simpleName, null) }
                    }
                }.start()
            }
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chh/display_refresh")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPreferred" -> {
                    if (resumed) {
                        bindFlutterSurface(window.decorView)
                        requestPreferredRefresh()
                    }
                    result.success(displaySnapshot())
                }
                "read" -> result.success(displaySnapshot())
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        notificationBridge?.onNewIntent(intent)
    }

    private fun setFormattingGestureExclusion(arguments: Any?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        val view = findViewById<FlutterView>(FLUTTER_VIEW_ID) ?: return true
        val rectangles = arguments as? List<*> ?: return false
        if (rectangles.size > 2) return false
        val density = view.resources.displayMetrics.density
        val pixels = rectangles.mapNotNull { entry ->
            val coordinates = entry as? List<*> ?: return false
            if (coordinates.size != 4) return false
            val bounds = coordinates.map {
                val logical = (it as? Number)?.toDouble() ?: return false
                if (!logical.isFinite()) return false
                (logical * density).roundToInt()
            }
            Rect(bounds[0], bounds[1], bounds[2], bounds[3])
                .takeIf { it.intersect(0, 0, view.width, view.height) }
        }
        view.systemGestureExclusionRects = pixels
        return true
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        setFormattingGestureExclusion(emptyList<Any>())
        formattingGestureChannel?.setMethodCallHandler(null)
        formattingGestureChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (notificationBridge?.onRequestPermissionsResult(requestCode) == true) return
        if (supportBridge?.onRequestPermissionsResult(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // 只截下发帖选图的结果；其余请求码照常交给插件
        if (imageBridge?.onActivityResult(requestCode, resultCode, data) == true) return
        if (filesBridge?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (processTextHandler != null) {
            processTextLocales = resources.configuration.locales
            val packageChanges = IntentFilter().apply {
                addAction(Intent.ACTION_PACKAGE_ADDED)
                addAction(Intent.ACTION_PACKAGE_CHANGED)
                addAction(Intent.ACTION_PACKAGE_REMOVED)
                addDataScheme("package")
            }
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(textProcessorPackageChanges, packageChanges, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(textProcessorPackageChanges, packageChanges)
            }
        }
        // FlutterActivity 在旧 Android 上默认写入 0x40000000 状态栏遮罩。
        // 页面已布局到状态栏下方，只移除遮罩，保留现有 inset/键盘处理。
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT < 35) window.statusBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
        }
        originalModeId = window.attributes.preferredDisplayModeId
        originalRefreshRate = window.attributes.preferredRefreshRate
        window.decorView.post { bindFlutterSurface(window.decorView) }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        requestPreferredRefresh()
        window.decorView.post {
            if (resumed) {
                bindFlutterSurface(window.decorView)
                requestPreferredRefresh()
            }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (processTextLocales != newConfig.locales) {
            processTextLocales = newConfig.locales
            processTextHandler?.invalidate()
        }
        window.decorView.post {
            if (resumed) requestPreferredRefresh()
        }
    }

    override fun onPause() {
        resumed = false
        flutterSurface?.holder?.surface?.let { requestSurfaceRate(it, 0f) }
        val attributes = window.attributes
        attributes.preferredDisplayModeId = originalModeId
        attributes.preferredRefreshRate = originalRefreshRate
        window.attributes = attributes
        super.onPause()
    }

    override fun onDestroy() {
        if (processTextHandler != null) unregisterReceiver(textProcessorPackageChanges)
        editorTouchBridge?.dispose()
        editorTouchBridge = null
        composerBackBridge?.dispose()
        composerBackBridge = null
        updateBridge?.dispose()
        updateBridge = null
        imageBridge?.dispose()
        imageBridge = null
        filesBridge?.dispose()
        filesBridge = null
        notificationBridge?.dispose()
        notificationBridge = null
        accountsBridge?.dispose()
        accountsBridge = null
        motionBridge?.dispose()
        motionBridge = null
        supportBridge?.dispose()
        supportBridge = null
        flutterSurface?.holder?.removeCallback(surfaceCallback)
        flutterSurface = null
        channel?.setMethodCallHandler(null)
        channel = null
        sessionChannel?.setMethodCallHandler(null)
        sessionChannel = null
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun currentDisplay(): Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display ?: windowManager.defaultDisplay
        else windowManager.defaultDisplay

    private fun bindFlutterSurface(view: View) {
        // Do not vote on plugin/video surfaces owned by other components.
        if (view is FlutterSurfaceView && flutterSurface !== view) {
            flutterSurface?.holder?.removeCallback(surfaceCallback)
            flutterSurface = view
            view.holder.addCallback(surfaceCallback)
            if (resumed && view.holder.surface.isValid) {
                requestSurfaceRate(view.holder.surface, requestedMode?.refreshRate ?: 0f)
            }
            return
        }
        if (view is ViewGroup) {
            for (index in 0 until view.childCount) bindFlutterSurface(view.getChildAt(index))
        }
    }

    private fun requestPreferredRefresh() {
        val display = currentDisplay() ?: return
        val current = display.mode
        // Keep the current physical resolution; never trade clarity for Hz.
        val candidate = display.supportedModes.filter {
            it.physicalWidth == current.physicalWidth &&
                it.physicalHeight == current.physicalHeight &&
                RefreshRatePolicy.isWithinCap(it.refreshRate, maxRefreshHz)
        }.maxByOrNull { it.refreshRate }
        requestedMode = candidate
        try {
            val attributes = window.attributes
            val modeId = candidate?.modeId ?: 0
            val rate = candidate?.refreshRate ?: 0f
            if (attributes.preferredDisplayModeId != modeId || attributes.preferredRefreshRate != rate) {
                attributes.preferredDisplayModeId = modeId
                attributes.preferredRefreshRate = rate
                window.attributes = attributes
            }
            lastError = null
            flutterSurface?.holder?.surface?.let { requestSurfaceRate(it, rate) }
        } catch (error: RuntimeException) {
            lastError = error.javaClass.simpleName
        }
    }

    private fun requestSurfaceRate(surface: Surface, rate: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || !surface.isValid) return
        try {
            // UI is variable-rate content, not fixed-source video. Never request
            // a disruptive non-seamless switch merely to satisfy this hint.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS)
            } else {
                surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            }
            surfaceVoteHz = rate
        } catch (error: RuntimeException) {
            lastError = error.javaClass.simpleName
        }
    }

    private fun modeSnapshot(mode: Display.Mode): Map<String, Any> = mapOf(
        "id" to mode.modeId,
        "width" to mode.physicalWidth,
        "height" to mode.physicalHeight,
        "refreshRate" to mode.refreshRate.toDouble()
    )

    private fun displaySnapshot(): Map<String, Any?> {
        val display = currentDisplay()
        val supported = display != null
        return mapOf(
            "available" to supported,
            "apiLevel" to Build.VERSION.SDK_INT,
            "foreground" to resumed,
            "maxRequestedHz" to maxRefreshHz.toDouble(),
            "capToleranceHz" to RefreshRatePolicy.CAP_TOLERANCE_HZ.toDouble(),
            "requestedMode" to requestedMode?.let { modeSnapshot(it) },
            "actualMode" to if (supported) modeSnapshot(display.mode) else null,
            "actualRefreshRate" to display?.refreshRate?.toDouble(),
            "supportedModes" to if (supported) display.supportedModes.map { modeSnapshot(it) } else emptyList<Map<String, Any>>(),
            "preferredDisplayModeId" to window.attributes.preferredDisplayModeId,
            "surfaceVoteHz" to surfaceVoteHz.toDouble(),
            "surfaceAvailable" to (flutterSurface?.holder?.surface?.isValid == true),
            "lastError" to lastError
        )
    }

    private companion object {
        val textActionQueries = Executors.newSingleThreadExecutor { Thread(it, "ProcessTextQueries") }
        val textActionReplies = Handler(Looper.getMainLooper())
    }
}
