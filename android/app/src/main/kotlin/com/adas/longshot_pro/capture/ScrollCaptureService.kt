package com.adas.longshot_pro.capture

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Path
import android.graphics.Rect
import android.hardware.HardwareBuffer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import com.adas.longshot_pro.stitch.RowHashStitcher
import java.io.File

/// 自动滚动采集：无障碍服务注入慢速手势 + 逐屏截图 + 中途换向。
/// 要求 Android 11+（API 30，takeScreenshot 的最低版本）。
///
/// 三个关键坑（参考 MIT 项目 garregusev/android-scroll-capture）：
/// 1. 单次快滑会让列表 fling，下一帧抓到运动中画面拼不上 → "先停再抬"两段式手势；
/// 2. takeScreenshot 服务刚绑定时首次调用偶发失败 → 重试 2~3 次；
/// 3. 结果是 HardwareBuffer，必须复制到软件 Bitmap 并 close，否则泄漏显存。
class ScrollCaptureService : AccessibilityService() {

    private val handler = Handler(Looper.getMainLooper())
    private val stitcher = RowHashStitcher
    private var direction = Direction.DOWN
    private var running = false
    private var paused = false
    private var lastFrame: Bitmap? = null
    private var staticCount = 0
    private val frames = mutableListOf<Bitmap>()

    enum class Direction(val channelValue: String) {
        DOWN("down"), UP("up")
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        Log.d(TAG, "无障碍服务已连接")
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> startCapture()
            ACTION_STOP -> stopCapture()
            ACTION_REVERSE -> reverse()
            ACTION_PAUSE -> { paused = !paused; pushStatus() }
        }
        return START_STICKY
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // 刻意不读取任何界面内容：服务只做手势注入 + 系统截图
    }

    override fun onInterrupt() { running = false }

    private fun startCapture() {
        if (running) return
        running = true
        paused = false
        direction = Direction.DOWN
        staticCount = 0
        frames.clear()
        lastFrame?.let { if (!it.isRecycled) it.recycle() }
        lastFrame = null
        handler.postDelayed({ captureLoop() }, 500)
        pushStatus()
    }

    private fun stopCapture() {
        if (!running && frames.isEmpty()) return
        running = false
        saveResult()
        pushStatus(running = false)
    }

    private fun reverse() {
        direction = if (direction == Direction.DOWN) Direction.UP else Direction.DOWN
        staticCount = 0
        pushStatus()
    }

    /// 主循环：注入滚动 → 等界面稳定 → 系统截图 → 匹配拼接 → 下一轮
    private fun captureLoop() {
        if (!running) return
        if (paused) {
            handler.postDelayed({ captureLoop() }, 300)
            return
        }
        performSlowSwipe(direction)
        handler.postDelayed({ takeShotWithRetry(0) }, SETTLE_MS)
    }

    private fun takeShotWithRetry(attempt: Int) {
        if (!running) return
        // 新版 SDK 的 takeScreenshot 是三参数版本：takeScreenshot(displayId, executor, callback)
        // 需要 Android 14 (API 34) 及以上。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            takeScreenshot(0, mainExecutor, object : TakeScreenshotCallback {
                override fun onSuccess(screenshot: ScreenshotResult) {
                    val hw: HardwareBuffer? = screenshot.hardwareBuffer
                    val soft = hw?.let {
                        Bitmap.wrapHardwareBuffer(it, screenshot.colorSpace)
                            ?.copy(Bitmap.Config.ARGB_8888, false)
                    }
                    hw?.close()
                    if (soft != null) onFrame(soft)
                }

                override fun onFailure(errorCode: Int) {
                    // ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT：截图间隔太短，需要重试
                    if (errorCode == ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT && attempt < 3) {
                        handler.postDelayed({ takeShotWithRetry(attempt + 1) }, 300)
                    } else {
                        Log.w(TAG, "takeScreenshot failed: $errorCode")
                        handler.postDelayed({ captureLoop() }, 400)
                    }
                }
            })
        } else {
            // Android 13 及以下无法用无障碍截图，请改用手动拖动模式
            Log.w(TAG, "自动滚动截图需要 Android 14 及以上")
            running = false
            pushStatus(running = false)
        }
    }

    private fun onFrame(frame: Bitmap) {
        val prev = lastFrame
        if (prev == null) {
            frames.add(frame)
            lastFrame = frame
        } else {
            val m = stitcher.matchDown(prev, frame)
            if (stitcher.isStatic(prev, frame)) {
                staticCount++
                if (staticCount >= 2) {
                    // 连续两帧静止：已到底，自动收尾
                    stopCapture()
                    return
                }
            } else {
                staticCount = 0
                val fresh = frame.height - m.overlap
                when {
                    m.ok && fresh > 8 -> {
                        val slice = Bitmap.createBitmap(frame, 0, m.overlap, frame.width, fresh)
                        if (direction == Direction.DOWN) {
                            frames.add(slice)              // 向下：追加到尾部
                        } else {
                            frames.add(0, slice)           // 向上折返：前置到头部
                        }
                    }
                    !m.ok -> frames.add(frame)             // 匹配失败：保守保留，结果页提示复核
                }
            }
            if (!frame.isRecycled && frame !== lastFrame) frame.recycle()
            lastFrame = frame
        }
        pushStatus()
        handler.postDelayed({ captureLoop() }, CAPTURE_INTERVAL_MS)
    }

    /// 两段式手势：move(willContinue=true) → 零长度 hold，消除列表惯性
    @SuppressLint("WrongConstant")
    private fun performSlowSwipe(dir: Direction) {
        val w = resources.displayMetrics.widthPixels
        val h = resources.displayMetrics.heightPixels
        val x = w / 2f
        // 手指从下往上滑 = 页面内容向下推进；反过来则是向上回看
        val yStart = if (dir == Direction.DOWN) h * 0.78f else h * 0.22f
        val yEnd = if (dir == Direction.DOWN) h * 0.22f else h * 0.78f

        val movePath = Path().apply { moveTo(x, yStart); lineTo(x, yEnd) }
        val move = GestureDescription.StrokeDescription(movePath, 0, SWIPE_MS, true)
        dispatchGesture(
            GestureDescription.Builder().addStroke(move).build(),
            object : GestureResultCallback() {
                override fun onCompleted(gesture: GestureDescription?) {
                    val holdPath = Path().apply { moveTo(x, yEnd); lineTo(x, yEnd) }
                    val hold = move.continueStroke(holdPath, 0, HOLD_MS, false)
                    dispatchGesture(
                        GestureDescription.Builder().addStroke(hold).build(), null, handler)
                }
            },
            handler
        )
    }

    private fun saveResult() {
        if (frames.isEmpty()) return
        val totalH = frames.sumOf { it.height }.coerceAtMost(MAX_HEIGHT)
        val out = Bitmap.createBitmap(frames[0].width, totalH, Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(out)
        var y = 0
        for (f in frames) {
            val fh = f.height.coerceAtLeast(1)
            if (y + fh > totalH) break
            canvas.drawBitmap(f, null, Rect(0, y, f.width, y + fh), null)
            y += fh
        }
        try {
            File(filesDir, "auto_result.png").outputStream().use {
                out.compress(Bitmap.CompressFormat.PNG, 88, it)
            }
        } finally {
            out.recycle()
        }
    }

    private fun pushStatus(running: Boolean = this.running) {
        Companion.running = running
        Companion.frameCount = frames.size
        Companion.canvasHeight = frames.sumOf { it.height }
        Companion.direction = direction.channelValue
        com.adas.longshot_pro.bridge.NativeBridge.current?.emitSession(
            mapOf(
                "mode" to "autoScroll",
                "running" to running,
                "frameCount" to Companion.frameCount,
                "canvasHeight" to Companion.canvasHeight,
                "direction" to Companion.direction,
                "startedAt" to System.currentTimeMillis()
            )
        )
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    companion object {
        private const val TAG = "ScrollCapture"
        private const val SETTLE_MS = 550L
        private const val SWIPE_MS = 600L
        private const val HOLD_MS = 150L
        private const val CAPTURE_INTERVAL_MS = 900L
        private const val MAX_HEIGHT = 120_000
        const val ACTION_START = "com.adas.longshot_pro.START"
        const val ACTION_STOP = "com.adas.longshot_pro.STOP"
        const val ACTION_REVERSE = "com.adas.longshot_pro.REVERSE"
        const val ACTION_PAUSE = "com.adas.longshot_pro.PAUSE"

        @Volatile var running = false
        @Volatile var frameCount = 0
        @Volatile var canvasHeight = 0
        @Volatile var direction = "down"

        private fun send(ctx: Context, action: String) {
            ctx.startService(Intent(ctx, ScrollCaptureService::class.java).setAction(action))
        }

        fun start(ctx: Context) { send(ctx, ACTION_START) }
        fun stop(ctx: Context) { send(ctx, ACTION_STOP); running = false }
        fun reverse(ctx: Context) { send(ctx, ACTION_REVERSE) }
    }
}
