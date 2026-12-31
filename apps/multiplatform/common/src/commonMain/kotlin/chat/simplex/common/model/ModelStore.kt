package chat.simplex.common.model

import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.snapshots.Snapshot
import chat.simplex.common.platform.Log
import chat.simplex.common.platform.TAG
import chat.simplex.common.platform.chatModelBench
import chat.simplex.common.platform.chatModelBenchBig
import chat.simplex.common.platform.chatModelSwap
import chat.simplex.common.platform.isMainThread
import chat.simplex.common.platform.startModelWake
import java.nio.ByteBuffer
import java.nio.ByteOrder

var startModelWaiter: () -> Unit = ::startModelWake

object FrameBench {
  private var started = false
  private var phase = 0L
  private var rate = 0L
  private var lastCounter = 0L
  private var reads = 0
  private var coalesced = 0L
  private var firstRead = 0L
  private var lastRead = 0L
  private val latencies = ArrayList<Long>()
  private val swaps = ArrayList<Long>()

  fun start() {
    if (started) return
    started = true
    Thread {
      try {
        Thread.sleep(20000)
        val phases = listOf(Triple(11, 1, false), Triple(12, 100, false), Triple(13, 1000, false), Triple(21, 0, false), Triple(22, 0, true))
        var attempt = 0
        var i = 0
        while (i < phases.size && attempt < 10) {
          val (phase, entries, big) = phases[i]
          if (big) chatModelBenchBig(true)
          val s = chatModelBench(100, 3, phase, entries)
          val b = if (big) chatModelBenchBig(false) else null
          Log.e(TAG, "framerate writer phase=$phase rate=100 entries=$entries batches=${s[0]} elapsedMs=${s[1] / 1000000} applyUs median=${s[2] / 1000.0} p95=${s[3] / 1000.0} max=${s[4] / 1000.0} failed=${s[5]}")
          if (b != null) Log.e(TAG, "framerate big writer phase=$phase entries=1000 batches=${b[0]} elapsedMs=${b[1] / 1000000} applyUs median=${b[2] / 1000.0} p95=${b[3] / 1000.0} max=${b[4] / 1000.0} failed=${b[5]}")
          if (s[5] == s[0]) {
            attempt++
            i = 0
            Thread.sleep(5000)
          } else {
            i++
            Thread.sleep(1000)
          }
        }
        chatModelBench(10, 1, 99, 0)
      } catch (e: Throwable) {
        Log.e(TAG, "framerate writer: ${e.stackTraceToString()}")
      }
    }.apply { isDaemon = true; start() }
  }

  fun onSwap(t0: Long, t1: Long) {
    val b = ModelStore.block(ModelLayout.TYPE_SUBS_TOTAL, 1) ?: return
    val p = b.long(0)
    val c = b.long(8)
    if (p != phase) {
      report()
      phase = p
      rate = b.long(24)
      lastCounter = 0
      reads = 0
      coalesced = 0
      latencies.clear()
      swaps.clear()
      firstRead = t1
    }
    swaps.add(t1 - t0)
    if (c != lastCounter) {
      reads++
      coalesced += c - lastCounter - 1
      lastCounter = c
      latencies.add(t1 - b.long(16))
      lastRead = t1
    }
  }

  private fun us(xs: List<Long>, q: Double): String =
    if (xs.isEmpty()) "-" else "%.1f".format(xs.sorted()[minOf(xs.size - 1, (xs.size * q).toInt())] / 1000.0)

  private fun report() {
    if (phase == 0L) return
    val secs = (lastRead - firstRead) / 1e9
    Log.e(TAG, "framerate reader phase=$phase rate=$rate reads=$reads readsPerSec=${if (secs > 0) "%.1f".format(reads / secs) else "-"} coalesced=$coalesced latencyUs median=${us(latencies, 0.5)} p95=${us(latencies, 0.95)} max=${us(latencies, 1.0)} swaps=${swaps.size} swapUs median=${us(swaps, 0.5)} p95=${us(swaps, 0.95)} max=${us(swaps, 1.0)}")
  }
}

class ModelBlock(private val buffer: ByteBuffer, private val base: Int, val size: Int) {
  fun long(off: Int): Long = buffer.getLong(base + off)
  fun byte(off: Int): Byte = buffer.get(base + off)
}

abstract class ModelRoot<T : Any>(val type: Int, private val recordSize: Int) {
  internal val version = mutableIntStateOf(0)
  private var cachedVersion = -1
  private var cached: T? = null
  init { ModelStore.roots[type] = this }
  protected fun read(decode: (ModelBlock) -> T): T? {
    assert(isMainThread())
    val v = version.intValue
    if (v != cachedVersion) {
      cached = ModelStore.block(type, 0)?.takeIf { it.size >= recordSize }?.let(decode)
      cachedVersion = v
    }
    return cached
  }
}

object SubsTotalModel : ModelRoot<SubsTotal>(ModelLayout.TYPE_SUBS_TOTAL, ModelLayout.SUBS_TOTAL_SIZE) {
  val value: SubsTotal? get() = read { decode(it) }

  fun decode(b: ModelBlock) = SubsTotal(
    subs = SMPServerSubs(ssActive = b.long(ModelLayout.SUBS_ACTIVE).toInt(), ssPending = b.long(ModelLayout.SUBS_PENDING).toInt()),
    hasSession = b.byte(ModelLayout.HAS_SESSION) != 0.toByte(),
  )
}

object ModelStore {
  internal val roots = HashMap<Int, ModelRoot<*>>()
  private class Chunk(val id: Int, val buffer: ByteBuffer)
  private val chunks = arrayOf(ArrayList<Chunk?>(), ArrayList<Chunk?>())
  private var front = -1

  fun attach() {
    swap(attach = true)
    FrameBench.start()
  }

  fun swap(attach: Boolean = false) {
    assert(isMainThread())
    val t0 = System.nanoTime()
    val r = chatModelSwap(ids(0), ids(1), attach) ?: return
    val head = r[0] as LongArray
    front = head[1].toInt()
    val n = head[2].toInt()
    val cs = chunks[front]
    while (cs.size > n) cs.removeAt(cs.size - 1)
    for (i in 0 until n) {
      val id = head[3 + i].toInt()
      val chunk = if (id == 0) null else (r[1 + i] as ByteBuffer?)?.let { Chunk(id, it.order(ByteOrder.nativeOrder())) } ?: cs.getOrNull(i)
      if (i < cs.size) cs[i] = chunk else cs.add(chunk)
    }
    val count = head[3 + n].toInt()
    Snapshot.withMutableSnapshot {
      if (attach) roots.values.forEach { it.version.intValue++ }
      for (j in 0 until count) roots[head[4 + n + 2 * j].toInt()]?.let { it.version.intValue++ }
    }
    FrameBench.onSwap(t0, System.nanoTime())
  }

  private fun ids(v: Int) = IntArray(chunks[v].size) { chunks[v][it]?.id ?: 0 }

  fun block(type: Int, id: Long): ModelBlock? {
    val cs = chunks.getOrNull(front) ?: return null
    val dir = cs.getOrNull(0)?.buffer ?: return null
    if (type >= dir.getInt(0)) return null
    val t = ModelLayout.DIR_TABLES + type * ModelLayout.TABLE_SIZE
    val index = cs.getOrNull(dir.getInt(t))?.buffer ?: return null
    val base = dir.getInt(t + ModelLayout.TABLE_OFF)
    val mask = dir.getInt(t + ModelLayout.TABLE_MASK)
    var slot = ((id * -7046029254386353131L) ushr 32).toInt() and mask
    while (true) {
      val e = base + slot * ModelLayout.ENTRY_SIZE
      if (index.getInt(e + ModelLayout.ENTRY_USED) == 0) return null
      if (index.getLong(e) == id) {
        val b = cs.getOrNull(index.getInt(e + ModelLayout.ENTRY_CHUNK))?.buffer ?: return null
        return ModelBlock(b, index.getInt(e + ModelLayout.ENTRY_OFF), index.getInt(e + ModelLayout.ENTRY_BLOCK_SIZE))
      }
      slot = (slot + 1) and mask
    }
  }
}
