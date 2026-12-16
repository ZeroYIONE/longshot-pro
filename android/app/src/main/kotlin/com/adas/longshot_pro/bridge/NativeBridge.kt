package com.adas.longshot_pro.bridge

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import com.adas.longshot_pro.capture.ManualCaptureService
import com.adas.longshot_pro.capture.ScrollCaptureService
import com.adas.longshot_pro.stitch.RowHashStitcher

/// Flutter 与 Android 原生之间的统一桥接。
/// 方法名必须与 lib/services/native_bridge.dart 完全一致。
class NativeBridge(
    private val activity: Activity,
    private val getTempDir: () -> File
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private var eventSink: EventChannel.EventSink? = null
    private val stitcher = RowHashStitcher

    fun configure(engine: FlutterEngine) {
        current = this
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler(this)
        val ev = EventChannel(engine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
        ev.setStreamHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // ---------- 相册选图（选图在 Dart 层用 image_picker 完成） ----------
            "inspectImage" -> inspectImage(call, result)
            "stitchPhotos" -> stitchPhotos(call, result)

            // ---------- 权限 ----------
            "hasOverlayPermission" -> result.success(Settings.canDrawOverlays(activity))
            "openOverlaySettings" -> {
                val i = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${activity.packageName}"))
                activity.startActivity(i)
                result.success(null)
            }
            "isAccessibilityEnabled" -> result.success(isAccessibilityEnabled(activity))
            "openAccessibilitySettings" -> {
                activity.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                result.success(null)
            }
            "requestCapturePermission" -> {
                ManualCaptureService.requestPermission(activity)
                result.success(true)
            }

            "startLoopbackServer" -> result.success(false) // 仅 iOS

            // ---------- 采集 ----------
            "startCapture" -> {
                val mode = call.argument<String>("mode") ?: ""
                when (mode) {
                    "manualCapture" -> ManualCaptureService.start(activity)
                    "autoScroll" -> ScrollCaptureService.start(activity)
                    else -> ScrollCaptureService.start(activity)
                }
                result.success(true)
            }
            "stopCapture" -> {
                ManualCaptureService.stop(activity)
                ScrollCaptureService.stop(activity)
                result.success(true)
            }
            "reverseDirection" -> {
                ScrollCaptureService.reverse(activity)
                result.success(true)
            }
            "getSessionStatus" -> result.success(sessionStatus())

            // ---------- 导出 ----------
            "cropLongImage" -> cropLongImage(call, result)
            "saveToGallery" -> saveToGallery(call, result)

            else -> result.notImplemented()
        }
    }

    private fun inspectImage(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: run {
            result.error("NO_PATH", "没有图片路径", null); return
        }
        val bmp = BitmapFactory.decodeFile(path)
        if (bmp == null) {
            result.error("DECODE_FAIL", "无法读取图片", null); return
        }
        result.success(mapOf(
            "width" to bmp.width,
            "height" to bmp.height,
            "createdAt" to File(path).lastModified()
        ))
    }

    /// 核心拼接：读图片 → 两两匹配 → 合成。固定栏裁除交给调用方参数。
    private fun stitchPhotos(call: MethodCall, result: MethodChannel.Result) {
        val paths = call.argument<List<String>>("paths") ?: emptyList()
        val autoSort = call.argument<Boolean>("autoSort") ?: true
        try {
            val bitmaps = mutableListOf<Bitmap>()
            for (p in paths) {
                BitmapFactory.decodeFile(p)?.let { bitmaps.add(it) }
                    ?: Log.w(TAG, "跳过无法解码的图片: $p")
            }
            if (bitmaps.size < 2) {
                result.error("TOO_FEW", "至少需要 2 张可用图片", null); return
            }

            // 图片顺序：UI 层已按时间/拖动排好序，这里保持传入顺序即可。
            // autoSort 参数在 Flutter 侧选图后已经处理，原生只负责按顺序拼。
            val ordered = bitmaps.toList()

            // 检测固定栏：用前两帧估算
            val (topCut, bottomCutRaw) = stitcher.detectFixedBars(ordered[0], ordered[1])
            val bottomCut = bottomCutRaw

            val totalH = ordered.sumOf { it.height } - topCut - bottomCut
            val out = Bitmap.createBitmap(ordered[0].width, totalH, Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(out)
            var y = 0
            var warnings = mutableListOf<String>()
            var prev: Bitmap? = null

            for ((i, bmp) in ordered.withIndex()) {
                val overlap = if (prev == null) 0 else {
                    val m = stitcher.matchDown(prev!!, bmp)
                    if (!m.ok) warnings.add("第 ${i + 1} 帧接缝证据不足，可能错位")
                    m.overlap
                }
                // 首帧裁掉顶部固定栏，末帧裁掉底部固定栏
                val cutTop = if (i == 0) topCut else 0
                val cutBottom = if (i == ordered.size - 1) bottomCut else 0
                val srcH = bmp.height - cutTop - cutBottom
                if (srcH > 0) {
                    canvas.drawBitmap(
                        bmp,
                        android.graphics.Rect(0, cutTop, bmp.width, cutTop + srcH),
                        android.graphics.Rect(0, y, bmp.width, y + srcH),
                        null
                    )
                    y += srcH
                }
                prev = bmp
            }

            val outFile = File(getTempDir(), "stitch_${System.currentTimeMillis()}.png")
            FileOutputStream(outFile).use { out.compress(Bitmap.CompressFormat.PNG, 90, it) }
            out.recycle()

            result.success(mapOf(
                "path" to outFile.absolutePath,
                "width" to ordered[0].width,
                "height" to y,
                "frameCount" to ordered.size,
                "warnings" to warnings
            ))
        } catch (e: Exception) {
            Log.e(TAG, "stitchPhotos failed", e)
            result.error("STITCH_FAIL", e.message ?: "拼接失败", null)
        }
    }

    private fun cropLongImage(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: run {
            result.error("NO_PATH", "没有图片路径", null); return
        }
        val top = call.argument<Int>("top") ?: 0
        val bottom = call.argument<Int>("bottom") ?: 0
        val bmp = BitmapFactory.decodeFile(path) ?: run {
            result.error("DECODE_FAIL", "无法读取图片", null); return
        }
        val h = bmp.height - top - bottom
        if (h <= 0) { result.error("BAD_CROP", "裁剪范围无效", null); return }
        val cropped = Bitmap.createBitmap(bmp, 0, top, bmp.width, h)
        val f = File(getTempDir(), "crop_${System.currentTimeMillis()}.png")
        FileOutputStream(f).use { cropped.compress(Bitmap.CompressFormat.PNG, 90, it) }
        result.success(f.absolutePath)
    }

    private fun saveToGallery(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: run {
            result.error("NO_PATH", "没有图片路径", null); return
        }
        try {
            val src = File(path)
            val values = android.content.ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, "LongShot_${System.currentTimeMillis()}.png")
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Images.Media.RELATIVE_PATH,
                        "${Environment.DIRECTORY_PICTURES}/LongShot")
                }
            }
            val uri = activity.contentResolver.insert(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw Exception("无法创建相册条目")
            activity.contentResolver.openOutputStream(uri)?.use { out ->
                src.inputStream().use { it.copyTo(out) }
            }
            result.success(uri.toString())
        } catch (e: Exception) {
            result.error("SAVE_FAIL", e.message ?: "保存失败", null)
        }
    }

    private fun sessionStatus(): Map<String, Any?> = mapOf(
        "mode" to "manualCapture",
        "running" to (ManualCaptureService.isRunning || ScrollCaptureService.isRunning),
        "frameCount" to maxOf(ManualCaptureService.frameCount, ScrollCaptureService.frameCount),
        "canvasHeight" to maxOf(ManualCaptureService.canvasHeight, ScrollCaptureService.canvasHeight),
        "direction" to ScrollCaptureService.direction.channelValue,
        "startedAt" to System.currentTimeMillis()
    )

    /// 由采集服务调用，推送采集进度给 Flutter
    fun emitSession(map: Map<String, Any?>) {
        eventSink?.success(map)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) { eventSink = null }

    companion object {
        private const val TAG = "NativeBridge"
        const val CHANNEL = "com.adas.longshot/bridge"
        const val EVENT_CHANNEL = "com.adas.longshot/session_events"

        /// 全局实例，供采集服务推送进度
        @Volatile
        var current: NativeBridge? = null

        fun isAccessibilityEnabled(ctx: Context): Boolean {
            val expected = "${ctx.packageName}/${ScrollCaptureService::class.java.name}"
            return try {
                Settings.Secure.getInt(ctx.contentResolver,
                    Settings.Secure.ACCESSIBILITY_ENABLED, 0) == 1 &&
                    Settings.Secure.getString(ctx.contentResolver,
                        Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
                        ?.contains(expected, ignoreCase = true) == true
            } catch (e: Exception) { false }
        }
    }
}
