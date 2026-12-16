package com.adas.longshot_pro.capture

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.Image
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.IBinder
import android.util.DisplayMetrics
import android.util.Log
import android.view.WindowManager
import com.adas.longshot_pro.MainActivity
import com.adas.longshot_pro.stitch.RowHashStitcher
import java.io.File
import java.nio.ByteBuffer

/// 手动采集服务：MediaProjection 持续取帧 + 悬浮控制条。
/// 用户自己上下拖动 / 折返；每一帧用行哈希与上一帧匹配，只拼新增区域。
class ManualCaptureService : Service() {

    private var projection: MediaProjection? = null
    private var imageReader: ImageReader? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var overlay: CaptureOverlay? = null
    private var lastFrame: Bitmap? = null
    private val stitcher = RowHashStitcher
    private val frames = mutableListOf<Bitmap>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                startForeground(NOTIF_ID, buildNotification())
                val code = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
                val data = intent.getParcelableExtra<Intent>(EXTRA_RESULT_DATA)
                if (data == null) { stopSelf(); return START_NOT_STICKY }
                initProjection(code, data)
                overlay = CaptureOverlay(this) { action ->
                    when (action) {
                        "finish" -> {
                            finishAndSave()
                            stopSelf()
                        }
                        "reverse" -> { /* 手动模式由用户手指决定方向，忽略 */ }
                    }
                }
                overlay?.show()
            }
            ACTION_STOP -> { finishAndSave(); stopSelf() }
        }
        return START_STICKY
    }

    private fun initProjection(code: Int, data: Intent) {
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        projection = mpm.getMediaProjection(code, data)
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val metrics = DisplayMetrics()
        @Suppress("DEPRECATION")
        wm.defaultDisplay.getMetrics(metrics)
        val w = metrics.widthPixels
        val h = metrics.heightPixels
        val density = metrics.densityDpi

        imageReader = ImageReader.newInstance(w, h, android.graphics.PixelFormat.RGBA_8888, 6)
        imageReader?.setOnImageAvailableListener({ reader ->
            val img = reader.acquireLatestImage() ?: return@setOnImageAvailableListener
            val bmp = imageToBitmap(img, w, h)
            img.close()
            onFrame(bmp)
        }, null)

        virtualDisplay = projection?.createVirtualDisplay(
            "longshot-capture", w, h, density,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            imageReader?.surface, null, null
        )
    }

    private fun imageToBitmap(image: Image, w: Int, h: Int): Bitmap {
        val plane = image.planes[0]
        val buffer: ByteBuffer = plane.buffer
        val pixelStride = plane.pixelStride
        val rowStride = plane.rowStride
        val rowPadding = rowStride - pixelStride * w
        val out = Bitmap.createBitmap(w + rowPadding / pixelStride, h, Bitmap.Config.ARGB_8888)
        out.copyPixelsFromBuffer(buffer)
        return Bitmap.createBitmap(out, 0, 0, w, h)
    }

    /// 每采到一帧：与上一帧匹配，拼进帧列表，推送进度
    private fun onFrame(frame: Bitmap) {
        val prev = lastFrame
        if (prev == null) {
            frames.add(frame)
            lastFrame = frame
        } else {
            val m = stitcher.matchAny(prev, frame)
            if (m.ok) {
                if (m.deltaY >= 0) {
                    // 向下推进：只保留新增部分
                    val fresh = frame.height - m.overlap
                    if (fresh > 8) {
                        val slice = Bitmap.createBitmap(frame, 0, m.overlap, frame.width, fresh)
                        frames.add(slice)
                    }
                } else {
                    // 向上折返：这是回滑，通常与已采区域重复，直接丢弃
                    // V1 简化：不把回滑的新内容前置，只在日志里记录
                    Log.d(TAG, "回滑帧已去重 deltaY=${m.deltaY}")
                }
            } else {
                // 匹配失败：保守起见整帧加入，结果页会给出复核提示
                frames.add(frame)
            }
            lastFrame = frame
        }
        pushStatus()
    }

    /// 把所有帧按顺序拼成一张长图
    private fun finishAndSave() {
        if (frames.isEmpty()) return
        var totalH = frames.sumOf { it.height }
        if (totalH <= 0) return
        // 防御超大图：超过 12 万行时按比例缩小输出高度（避免 OOM）
        val scale = if (totalH > MAX_HEIGHT) MAX_HEIGHT.toFloat() / totalH else 1f
        if (scale < 1f) totalH = MAX_HEIGHT
        val out = Bitmap.createBitmap(frames[0].width, totalH, Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(out)
        var y = 0
        for (f in frames) {
            val fh = (f.height * scale).toInt().coerceAtLeast(1)
            canvas.drawBitmap(f, null,
                android.graphics.Rect(0, y, f.width, y + fh), null)
            y += fh
        }
        val dir = filesDir
        val outFile = File(dir, "manual_result.png")
        outFile.outputStream().use { out.compress(Bitmap.CompressFormat.PNG, 88, it) }
        out.recycle()
        frames.forEach { if (!it.isRecycled) it.recycle() }
        frames.clear()
        lastFrame = null
    }

    private fun pushStatus() {
        frameCount = frames.size
        canvasHeight = frames.sumOf { it.height }
        isRunning = true
        val bridge = com.adas.longshot_pro.bridge.NativeBridge.current
        bridge?.emitSession(mapOf(
            "mode" to "manualCapture",
            "running" to true,
            "frameCount" to frameCount,
            "canvasHeight" to canvasHeight,
            "direction" to "down",
            "startedAt" to System.currentTimeMillis()
        ))
    }

    private fun buildNotification(): Notification {
        val ch = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel(CHANNEL_ID, "长截图采集", NotificationManager.IMPORTANCE_LOW)
                .also { getSystemService(NotificationManager::class.java).createNotificationChannel(it) }
            CHANNEL_ID
        } else "longshot"
        val pi = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, ch)
            .setContentTitle("长截图采集中")
            .setContentText("回到目标页面上下滑动，滑完点悬浮条结束")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    override fun onDestroy() {
        overlay?.hide()
        virtualDisplay?.release()
        imageReader?.close()
        projection?.stop()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "ManualCapture"
        private const val CHANNEL_ID = "longshot_capture"
        private const val NOTIF_ID = 1001
        const val ACTION_START = "start"
        const val ACTION_STOP = "stop"
        const val EXTRA_RESULT_CODE = "code"
        const val EXTRA_RESULT_DATA = "data"
        const val MAX_HEIGHT = 120_000
        var isRunning = false
        var frameCount = 0
        var canvasHeight = 0

        fun requestPermission(activity: Activity) {
            val mpm = activity.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            @Suppress("DEPRECATION")
            activity.startActivityForResult(mpm.createScreenCaptureIntent(), REQ_CODE)
        }

        const val REQ_CODE = 9001

        fun start(activity: Activity) {
            // 授权结果在 MainActivity.onActivityResult 里处理，这里只标记
            isRunning = true
        }

        fun stop(ctx: Context) {
            val i = Intent(ctx, ManualCaptureService::class.java).setAction(ACTION_STOP)
            ctx.startService(i)
            isRunning = false
        }
    }
}
