package com.adas.longshot_pro.stitch

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import java.io.File
import kotlin.math.max
import kotlin.math.min

/**
 * 长图画布管理：把每一帧拼进一张"逻辑长图"，但不让整张长图一直占用内存。
 *
 * 做法：
 * - 内存里只保留"尾部活动区"（最近若干屏），新帧只跟活动区比对；
 * - 确认过的部分按条带落盘成瓦片（PNG），导出时逐行读，不生成超大 Bitmap；
 * - 回滑（折返）时用行哈希判断新帧是否落在已采集区，是则丢弃，不重复拼入。
 */
class FrameStore(
    private val tileDir: File,
    private val memoryBudgetBytes: Long = 96L * 1024 * 1024,
    private val maxCanvasHeight: Int = 120_000
) {
    private var tail: Bitmap? = null              // 尾部活动区
    private var tailTopY = 0                      // 活动区在整张长图中的起始行
    private var canvasHeight = 0                  // 逻辑长图总高度
    private var tileIndex = 0
    private val tileFiles = mutableListOf<File>()

    /** 当前逻辑画布高度 */
    fun height(): Int = canvasHeight

    /** 取尾部活动区（供匹配用） */
    fun tailBitmap(): Bitmap? = tail

    /**
     * 追加一帧到画布底部（向下滚动 / 折返后继续往下）。
     * @param frame 新帧
     * @param overlap 与上一帧的重叠行数（0 表示直接接在后面）
     * @return 是否成功写入
     */
    fun appendDown(frame: Bitmap, overlap: Int): Boolean {
        val fresh = frame.height - min(overlap, frame.height)
        if (fresh <= 0) return false               // 完全重复，丢弃
        if (canvasHeight + fresh > maxCanvasHeight) return false

        val dst = Bitmap.createBitmap(frame.width, fresh, Bitmap.Config.ARGB_8888)
        val c = Canvas(dst)
        c.drawBitmap(frame, 0f, -overlap.toFloat(), null)

        // 如果当前没有活动区，直接作为首块
        if (tail == null) {
            tail = dst
            tailTopY = 0
            canvasHeight = fresh
            flushTailIfNeeded(force = false)
            return true
        }

        val old = tail!!
        val mergedH = old.height + fresh
        // 超过内存预算就把旧活动区落盘，只保留新帧作为活动区
        if (estimateBytes(frame.width, mergedH) > memoryBudgetBytes) {
            flushTail()
            tail = dst
            tailTopY = canvasHeight
            canvasHeight += fresh
            return true
        }

        val merged = Bitmap.createBitmap(frame.width, mergedH, Bitmap.Config.ARGB_8888)
        val mc = Canvas(merged)
        mc.drawBitmap(old, 0f, 0f, null)
        mc.drawBitmap(dst, 0f, old.height.toFloat(), null)
        tail = merged
        canvasHeight += fresh
        flushTailIfNeeded(force = false)
        return true
    }

    /**
     * 折返向上时，把新帧暴露的新行插到画布顶部。
     * 由于顶部插入代价高，这里把它记为"待前置区"，导出时按序输出。
     * （V1 简化实现：向上折返的内容若与已有画布无重叠，则作为新块前置。）
     */
    fun prependUp(frame: Bitmap, overlap: Int): Boolean {
        val fresh = frame.height - min(overlap, frame.height)
        if (fresh <= 0) return false
        val slice = Bitmap.createBitmap(frame, 0, 0, frame.width, fresh)
        val f = File(tileDir, "tile_prepend_${tileIndex++}.png")
        slice.compress(Bitmap.CompressFormat.PNG, 100, f.outputStream())
        tileFiles.add(0, f)                        // 插到最前，导出时先输出
        canvasHeight += fresh
        return true
    }

    /** 把活动区落盘成瓦片 */
    private fun flushTail() {
        val b = tail ?: return
        val f = File(tileDir, "tile_${tileIndex++}.png")
        b.compress(Bitmap.CompressFormat.PNG, 100, f.outputStream())
        tileFiles.add(f)
        tailTopY += b.height
        b.recycle()
        tail = null
    }

    private fun flushTailIfNeeded(force: Boolean) {
        val b = tail ?: return
        if (force || estimateBytes(b.width, b.height) > memoryBudgetBytes / 2) flushTail()
    }

    private fun estimateBytes(width: Int, height: Int): Long = width.toLong() * height * 4L

    /**
     * 导出：按内容顺序逐块绘制到一个大 Bitmap。
     * 注意：超长图（>30000px）时调用方应改走分段导出，见 docs/TROUBLESHOOT.md。
     */
    fun export(): Bitmap {
        flushTail()
        val first = tileFiles.firstOrNull() ?: return tail ?: Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
        val firstBmp = BitmapFactoryDecode(first)
        val w = firstBmp.width
        firstBmp.recycle()
        val out = Bitmap.createBitmap(w, canvasHeight, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        var y = 0
        for (f in tileFiles) {
            val bmp = BitmapFactoryDecode(f)
            c.drawBitmap(bmp, 0f, y.toFloat(), null)
            y += bmp.height
            bmp.recycle()
        }
        return out
    }

    private fun BitmapFactoryDecode(f: File): Bitmap =
        android.graphics.BitmapFactory.decodeFile(f.absolutePath)

    fun close() {
        tail?.recycle()
        tail = null
    }
}
