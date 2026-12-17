package com.adas.longshot_pro.stitch

import android.graphics.Bitmap
import kotlin.math.abs

/**
 * 行哈希精确拼接内核（Kotlin 版）。
 *
 * 原理：截图是无损像素，两张连续截图重叠区域的行在像素上逐行完全一致。
 * 我们不对每一行做完整像素比较（太慢），而是把行压缩成 120 个采样点后
 * 算 64 位 FNV-1a 哈希。真重叠会产生连续几百行的哈希精确命中，
 * 而"看起来相似"的假位置命中数几乎为 0 —— 这就是精确匹配比"色差相似度"稳的原因。
 *
 * 参考思路来自 MIT 项目 offzt/auto-longshot，此处为独立重写实现。
 */
object RowHashStitcher {

    // 行哈希的横向采样列数：压缩到 120 列，既能区分内容又够快
    private const val SAMPLE_COLS = 120

    // 参与打分的重叠范围（像素行）：太小易误判，太大浪费算力
    private const val MIN_OVERLAP = 24
    private const val MAX_OVERLAP_RATIO = 0.92f

    // 灰度波动小于等于该值的行视为"空白行"（纯色背景），不参与打分
    // 因为空白行在任何偏移下哈希都一样，是假峰的根源
    private const val BLANK_ROW_SPREAD = 8

    // 判定为有效重叠所需的最小命中比例
    private const val MIN_HIT_RATIO = 0.60f

    // 滚动条通常位于最右侧 3%，屏蔽掉以免随滚动移动污染哈希
    private const val RIGHT_MASK_RATIO = 0.03f

    /** 一条边的匹配结果 */
    data class Match(
        val overlap: Int,          // 重叠行数，0 表示无重叠（直接首尾相接）
        val hitRows: Int,          // 精确命中的内容行数
        val confidence: Float,     // 0~1 置信度
        val deltaY: Int            // 位移：正数=新帧内容向下推进，负数=向上推进
    ) {
        val ok: Boolean get() = confidence >= MIN_HIT_RATIO && hitRows >= 8
    }

    /** 单行特征：哈希 + 是否为空白行 */
    private data class RowSig(val hash: Long, val blank: Boolean)

    // FNV-1a 64 位常量
    private const val FNV_OFFSET = -3750763034362895579L   // 0xcbf29ce484222325 的有符号表示
    private const val FNV_PRIME = 1099511628211L           // 0x100000001b3

    /**
     * 计算一张 Bitmap 从 startY 到 endY 每一行的行特征。
     * 直接读像素数组，避免逐像素 getPixel 的开销。
     */
    private fun rowSignatures(bmp: Bitmap, startY: Int, endY: Int): Array<RowSig> {
        val w = bmp.width
        val maskCols = (w * RIGHT_MASK_RATIO).toInt().coerceAtLeast(2)
        val usableW = w - maskCols
        val step = (usableW / SAMPLE_COLS).coerceAtLeast(1)
        val pixels = IntArray(w * (endY - startY))
        bmp.getPixels(pixels, 0, w, 0, startY, w, endY - startY)

        val out = Array(endY - startY) { RowSig(FNV_OFFSET, true) }
        var idx = 0
        for (y in startY until endY) {
            var hash = FNV_OFFSET
            var minV = 255
            var maxV = 0
            var col = 0
            while (col < usableW) {
                val p = pixels[idx + col]
                val r = (p shr 16) and 0xFF
                val g = (p shr 8) and 0xFF
                val b = p and 0xFF
                // 亮度：整数近似 (0.299R + 0.587G + 0.114B)
                val luma = (r * 77 + g * 150 + b * 29) shr 8
                if (luma < minV) minV = luma
                if (luma > maxV) maxV = luma
                hash = (hash xor luma.toLong()) * FNV_PRIME
                col += step
            }
            out[y - startY] = RowSig(hash, (maxV - minV) <= BLANK_ROW_SPREAD)
            idx += w
        }
        return out
    }

    /**
     * 在 prev 的尾部与 next 的头部之间寻找重叠（向下滚动场景）。
     * 逐候选重叠长度扫描，统计"内容行精确命中数"，取命中最多的峰。
     */
    fun matchDown(prev: Bitmap, next: Bitmap): Match {
        val prevH = prev.height
        val nextH = next.height
        val prevSigs = rowSignatures(prev, 0, prevH)
        val nextSigs = rowSignatures(next, 0, nextH)

        val maxOverlap = minOf((prevH * MAX_OVERLAP_RATIO).toInt(), nextH)
        if (maxOverlap < MIN_OVERLAP) return Match(0, 0, 0f, prevH)

        var bestOverlap = 0
        var bestHits = 0
        var bestTotal = 0

        for (ov in MIN_OVERLAP..maxOverlap) {
            var hits = 0
            var contentRows = 0
            for (i in 0 until ov) {
                val a = prevSigs[prevH - ov + i]
                if (a.blank) continue          // 空白行不打分
                contentRows++
                if (a.hash == nextSigs[i].hash) hits++
            }
            if (contentRows == 0) continue
            // 用"命中数 - 惩罚"作为分数，抑制过长的伪峰
            val score = hits - (contentRows - hits) * 0.15f
            if (score > bestHits) {
                bestHits = score.toInt()
                bestOverlap = ov
                bestTotal = contentRows
            }
        }

        if (bestTotal == 0) return Match(0, 0, 0f, prevH)
        val ratio = bestHits.toFloat() / bestTotal
        return Match(bestOverlap, bestHits, ratio, prevH - bestOverlap)
    }

    /**
     * 向上滚动 / 回退场景：在 prev 的头部与 next 的尾部之间找重叠。
     * 折返时新帧内容出现在画布上方，用这个方法判断它落在已采集区的哪个位置。
     */
    fun matchUp(prev: Bitmap, next: Bitmap): Match {
        val prevH = prev.height
        val nextH = next.height
        val prevSigs = rowSignatures(prev, 0, prevH)
        val nextSigs = rowSignatures(next, 0, nextH)

        val maxOverlap = minOf((prevH * MAX_OVERLAP_RATIO).toInt(), nextH)
        if (maxOverlap < MIN_OVERLAP) return Match(0, 0, 0f, -prevH)

        var bestOverlap = 0
        var bestHits = 0
        var bestTotal = 0
        for (ov in MIN_OVERLAP..maxOverlap) {
            var hits = 0
            var contentRows = 0
            for (i in 0 until ov) {
                val a = prevSigs[i]
                if (a.blank) continue
                contentRows++
                if (a.hash == nextSigs[nextH - ov + i].hash) hits++
            }
            if (contentRows == 0) continue
            val score = hits - (contentRows - hits) * 0.15f
            if (score > bestHits) {
                bestHits = score.toInt()
                bestOverlap = ov
                bestTotal = contentRows
            }
        }
        if (bestTotal == 0) return Match(0, 0, 0f, -prevH)
        val ratio = bestHits.toFloat() / bestTotal
        return Match(bestOverlap, bestHits, ratio, -(prevH - bestOverlap))
    }

    /**
     * 双向判断：同时试 matchDown / matchUp，返回置信度更高且有效的一个。
     * 用于"来回滚动"——自动判断这帧是往下走、往上走，还是回到旧位置。
     */
    fun matchAny(prev: Bitmap, next: Bitmap): Match {
        val down = matchDown(prev, next)
        val up = matchUp(prev, next)
        return when {
            down.ok && (!up.ok || down.confidence >= up.confidence) -> down
            up.ok -> up
            else -> if (down.confidence >= up.confidence) down else up
        }
    }

    /**
     * 检测固定的顶部/底部 UI 栏：若两帧顶部若干行像素完全一致，说明是状态栏/导航栏，
     * 后续拼接应把这段裁掉，否则它会重复出现在长图中间。
     * 返回 pair(topCut, bottomCut)。
     */
    fun detectFixedBars(prev: Bitmap, next: Bitmap, maxCheck: Int = 160): Pair<Int, Int> {
        val h = minOf(prev.height, next.height, maxCheck)
        val a = rowSignatures(prev, 0, h)
        val b = rowSignatures(next, 0, h)
        var top = 0
        for (i in 0 until h) {
            if (a[i].hash == b[i].hash) top = i + 1 else break
        }
        val pa = rowSignatures(prev, prev.height - h, prev.height)
        val pb = rowSignatures(next, next.height - h, next.height)
        var bottom = 0
        for (i in h - 1 downTo 0) {
            if (pa[i].hash == pb[i].hash) bottom++ else break
        }
        // 留一点余量，避免把真正内容误裁
        return Pair(top.coerceAtMost(120), bottom.coerceAtMost(120))
    }

    /**
     * 判断两帧是否"基本静止"：重叠极大且命中极高，说明画面没动（到底了 / 用户停手）。
     * 这是自动滚动的停止信号之一，避免无限拼接同一屏。
     */
    fun isStatic(prev: Bitmap, next: Bitmap): Boolean {
        val m = matchDown(prev, next)
        return m.ok && m.overlap > prev.height * 0.9f && abs(m.deltaY) < 12
    }
}
