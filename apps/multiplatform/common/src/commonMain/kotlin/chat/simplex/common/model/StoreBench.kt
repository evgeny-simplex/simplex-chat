package chat.simplex.common.model

import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.snapshots.Snapshot
import chat.simplex.common.platform.*

object StoreBench {
  private class LoadStats {
    val passNs = LongArray(20000)
    @Volatile var passes = 0
    @Volatile var wakes = 0
  }

  private var started = false
  @Volatile private var current: LoadStats? = null
  private val observers = Array(1 + 1000) { mutableIntStateOf(0) }
  private val names = listOf("", "A", "B-all", "B-asked", "B2", "cells")

  fun start() {
    if (started) return
    started = true
    startBenchWake()
    Thread {
      try {
        run()
      } catch (e: Throwable) {
        Log.e(TAG, "storebench: ${e.stackTraceToString()}")
      }
    }.apply { isDaemon = true; start() }
  }

  fun onWake() {
    val s = current ?: return
    s.wakes++
  }

  fun pass(): Boolean {
    val s = current
    val t0 = System.nanoTime()
    val r = benchPass()
    if (r.size > 1) {
      Snapshot.withMutableSnapshot {
        for (i in 1 until r.size) {
          val id = r[i]
          observers[if (id == 1) 0 else id - 1999].intValue++
        }
      }
    }
    if (s != null) {
      val i = s.passes
      if (i < s.passNs.size) {
        s.passNs[i] = System.nanoTime() - t0
        s.passes = i + 1
      }
    }
    return r[0] == 1
  }

  private fun run() {
    Thread.sleep(60000)
    for (scheme in listOf(1, 4, 5)) {
      for (load in 1..3) {
        benchOnMain {}
        benchSetup(scheme, load)
        val s = LoadStats()
        current = s
        val w = benchRun(3)
        Thread.sleep(300)
        current = null
        benchOnMain {}
        report(scheme, load, w, s, benchStats())
        Thread.sleep(500)
      }
    }
    Log.e(TAG, "storebench done")
  }

  private fun us(ns: Long): String = "%.1f".format(ns / 1000.0)

  private fun report(scheme: Int, load: Int, w: LongArray, s: LoadStats, r: LongArray) {
    val name = "storebench scheme=${names[scheme]} load=$load"
    val secs = w[11] / 1e9
    val passes = s.passNs.copyOf(s.passes).sorted()
    fun q(p: Double) = if (passes.isEmpty()) "-" else us(passes[minOf(passes.size - 1, (passes.size * p).toInt())])
    Log.e(TAG, "$name writer1 batches=${w[0]} batchUs p50=${us(w[1])} p95=${us(w[2])} p99=${us(w[3])} max=${us(w[4])}")
    Log.e(TAG, "$name writer2 batches=${w[10]} perSec=${"%.0f".format(w[10] / secs)} batchUs p50=${us(w[6])} p95=${us(w[7])} p99=${us(w[8])} max=${us(w[9])}")
    Log.e(TAG, "$name main wakes=${s.wakes} perSec=${"%.1f".format(s.wakes / secs)} signals=${r[14]} passes=${s.passes} refused=${r[13]} passUs p50=${q(0.5)} p99=${q(0.99)} max=${q(1.0)}")
    Log.e(TAG, "$name reads=${r[1]} readUs p50=${us(r[3])} p95=${us(r[4])} p99=${us(r[5])} max=${us(r[6])}")
    Log.e(TAG, "$name indicator values=${r[7]} lastCounter=${r[17]} coalesced=${r[12]} latencyUs p50=${us(r[8])} p95=${us(r[9])} p99=${us(r[10])} max=${us(r[11])}")
    Log.e(TAG, "$name skips writer1=${r[18]} writer2=${r[19]} waits writer1=${r[22]} p50=${us(r[23])} p99=${us(r[24])} max=${us(r[25])} writer2=${r[26]} p50=${us(r[27])} p99=${us(r[28])} max=${us(r[29])}")
    Log.e(TAG, "$name memory reservedBytes=${r[15]} liveBytes=${r[16]} retiredPeak writer1=${r[20]} writer2=${r[21]}")
    if (scheme == 4) Log.e(TAG, "$name inplace foundR writer1=${r[33]} writer2=${r[34]} readsWaited=${r[30]} waitedAgain=${r[31]} outOfTime=${r[32]}")
    if (scheme == 5) Log.e(TAG, "$name cells refused writer1=${r[33]} writer2=${r[34]} deferredPasses=${r[30]} outOfTime=${r[32]} pauseUs writer1=${us(r[35])} writer2=${us(r[36])} applyUs writer1=${us(r[37])} writer2=${us(r[38])}")
  }
}
