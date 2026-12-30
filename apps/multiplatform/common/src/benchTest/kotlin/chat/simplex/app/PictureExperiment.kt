package chat.simplex.app

import chat.simplex.common.model.CryptoFileArgs
import chat.simplex.common.model.WriteFileResult
import chat.simplex.common.model.json
import chat.simplex.common.model.readCryptoFile
import chat.simplex.common.platform.ChatCtrl
import chat.simplex.common.platform.PictureOptions
import chat.simplex.common.platform.PictureOrigin
import chat.simplex.common.platform.PrepareImageOptions
import chat.simplex.common.platform.PreparedPicture
import chat.simplex.common.platform.chatBenchConfigure
import chat.simplex.common.platform.chatBenchCurrentCpu
import chat.simplex.common.platform.chatBenchEnergyNj
import chat.simplex.common.platform.chatBenchMasterResizeImageFile
import chat.simplex.common.platform.chatBenchMasterResizeImageFileUri
import chat.simplex.common.platform.chatBenchPeakMemory
import chat.simplex.common.platform.chatBenchProcessCpuNs
import chat.simplex.common.platform.chatBenchResetPeakMemory
import chat.simplex.common.platform.chatBenchSandboxBuild
import chat.simplex.common.platform.chatBenchSandboxCalls
import chat.simplex.common.platform.chatBenchSandboxPlacement
import chat.simplex.common.platform.chatBenchSandboxTotals
import chat.simplex.common.platform.chatBenchSetThread
import chat.simplex.common.platform.chatBenchThreadCpuNs
import chat.simplex.common.platform.chatEncryptFile
import chat.simplex.common.platform.chatMigrateInitKey
import chat.simplex.common.platform.nativeChatImageClose
import chat.simplex.common.platform.nativeChatImageOpen
import chat.simplex.common.platform.nativeChatPrepareImage
import chat.simplex.common.platform.rtsOptions
import chat.simplex.common.views.helpers.DBMigrationResult
import chat.simplex.common.views.helpers.MAX_IMAGE_SIZE
import chat.simplex.common.views.helpers.MigrationConfirmation
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.Base64
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.locks.LockSupport
import kotlin.math.ceil
import kotlin.math.pow
import kotlin.math.sqrt
import kotlin.random.Random

const val EXPERIMENT_SOURCES_DIR = "picture-experiment-sources-2"

const val EXPERIMENT_PREVIEW_MAX_SIZE = 14000L

private const val SIDE_NANOS = 60_000_000_000L

private const val PRECISION = 0.05

private const val Z_975 = 1.959963984540054

private const val MIN_TIMED_BLOCKS = 5

private const val MEMORY_OPERATIONS = 2

private const val THERMAL_WAIT_NANOS = 120_000_000_000L

private const val THERMAL_WAIT_LAUNCH_NANOS = 300_000_000_000L

private const val PLACEMENT_WAIT_NANOS = 10_000_000_000L

private const val IDLE_MILLIS = 3000L

private const val HEADROOM_MARGIN = 0.05f

private const val QOS_CLASS_USER_INTERACTIVE = 0x21

private const val QOS_CLASS_BACKGROUND = 0x09

private const val ANIMATION_FRAMES = 50

private const val ANIMATION_DELAY_CENTISECONDS = 2

private const val EXCLUDED_PLACEMENT = 1

private const val EXCLUDED_FAILED = 2

private const val TIMED = "timed"

private const val ENERGY = "energy"

private val LINUX_PLACED_FIELDS = listOf("policy", "nice", "rt_priority", "util_min", "util_max", "cpus", "cgroup")

private val APPLE_PLACED_FIELDS = listOf("qos")

interface ExperimentNamed {
  val id: String
}

enum class ExperimentSide(override val id: String, val sandboxInstances: Int?) : ExperimentNamed {
  Master("master", null),
  SandboxNew("sandbox-new", 0),
  SandboxReset("sandbox-reset", 1),
  SandboxReuse("sandbox-reuse", 2)
}

enum class ExperimentOperation(override val id: String, val shows: Boolean, val sides: List<ExperimentSide>, val sources: List<String>) : ExperimentNamed {
  Send("send", false, listOf(ExperimentSide.Master, ExperimentSide.SandboxNew), listOf("jpeg-1280x960", "jpeg-4032x3024", "jpeg-8064x6048", "png-1179x2556", "png-4032x3024", "webp-1280x960", "webp-4032x3024")),
  Row("row", true, ExperimentSide.entries, listOf("jpeg-sent", "png-sent", "webp-1600x1200", "jpeg-4032x3024")),
  Full("full", true, ExperimentSide.entries, listOf("jpeg-sent", "png-sent", "webp-1600x1200", "jpeg-4032x3024")),
  Preview("preview", true, ExperimentSide.entries, listOf("jpeg-preview", "png-preview")),
  Anim("anim", true, listOf(ExperimentSide.Master, ExperimentSide.SandboxNew), listOf("gif-480x360", "webp-480x360"));

  val blockNanos: Long get() = if (shows) 3_000_000_000L else 5_000_000_000L
  val minOperations: Int get() = if (shows) 30 else 10
  val maxOperations: Int get() = if (shows) 60 else 20
  val blockOperations: Int get() = minOperations / MIN_TIMED_BLOCKS
}

enum class ExperimentCondition(override val id: String) : ExperimentNamed {
  Main("main"),
  Background("background"),
  Little("little"),
  Big("big")
}

enum class StillFormat(val id: String, val quality: Int) {
  Jpeg("jpeg", 90),
  Png("png", 100),
  Webp("webp", 75)
}

class ExperimentSource(val name: String, val format: String, val width: Int, val height: Int, val frames: Int, val file: File, val input: String, val cryptoArgs: CryptoFileArgs? = null) {
  fun readFile(): ByteArray = cryptoArgs?.let { readCryptoFile(input, it) } ?: file.readBytes()
}

sealed class ExperimentOutcome(val free: () -> Unit) {
  class Shown(val width: Int, val height: Int, val bytes: Long, free: () -> Unit) : ExperimentOutcome(free)
  class Sent(val picture: ByteArray, val preview: String, free: () -> Unit) : ExperimentOutcome(free)
  class Failed(val reason: String, free: () -> Unit = {}) : ExperimentOutcome(free)
}

class PacedFrames {
  private var due = System.nanoTime()

  fun await() {
    while (true) {
      val left = due - System.nanoTime()
      if (left <= 0) return
      LockSupport.parkNanos(left)
    }
  }

  fun shown(durationMs: Long) {
    due += durationMs * 1_000_000
  }
}

fun sandboxFrameDuration(declaredMs: Int): Long = if (declaredMs <= 10) 100L else declaredMs.toLong().coerceAtLeast(20L)

class ThermalState(val status: Int, val headroom: Float)

interface ExperimentPlatform {
  val device: String
  val clock: String
  fun nanos(): Long
  fun <T> onMain(work: () -> T): T
  fun thermal(): ThermalState?
  fun deviceLines(): List<Pair<String, String>>
  fun observedLines(): List<Pair<String, String>>
  fun encodeStill(format: StillFormat, width: Int, height: Int, alpha: Boolean, row: (Int, IntArray) -> Unit): ByteArray
  fun masterSize(operation: ExperimentOperation, source: ExperimentSource): Pair<Int, Int>
  fun masterSide(operation: ExperimentOperation, source: ExperimentSource): (() -> ExperimentOutcome)?
  fun sandboxFrames(image: Long, info: IntArray, frames: Int): ExperimentOutcome
  fun stream(lines: List<String>)
}

class MemoryMeasurement(val operation: ExperimentOperation, val source: String, val side: ExperimentSide)

class ExperimentParameters(
  val operations: List<ExperimentOperation>,
  val conditions: List<ExperimentCondition>,
  val seed: Long,
  val repeat: Double,
  val memory: MemoryMeasurement?,
  val deadline: Long?,
  val encrypted: Boolean,
  val out: File
) {
  companion object {
    fun parse(argument: (String) -> String?): ExperimentParameters? {
      fun value(name: String): String? = argument(name)?.trim()?.takeIf { it.isNotEmpty() }
      val out = value("out") ?: return null
      val repeat = value("repeat")?.toDouble() ?: 0.05
      require(repeat in 0.0..1.0) { "repeat $repeat is outside 0..1" }
      return ExperimentParameters(
        operations = value("operations")?.split(",")?.map { named(it, ExperimentOperation.entries) } ?: ExperimentOperation.entries,
        conditions = value("conditions")?.split(",")?.map { named(it, ExperimentCondition.entries) } ?: ExperimentCondition.entries,
        seed = value("seed")?.toLong() ?: 0L,
        repeat = repeat,
        memory = value("memory")?.let { memoryMeasurement(it) },
        deadline = value("deadline")?.toLong(),
        encrypted = when (val encrypted = value("encrypted")) {
          null, "1" -> true
          "0" -> false
          else -> throw IllegalArgumentException("encrypted $encrypted is neither 0 nor 1")
        },
        out = File(out)
      )
    }

    private fun memoryMeasurement(value: String): MemoryMeasurement {
      val parts = value.split("/")
      require(parts.size == 3) { "memory $value is not operation/source/side" }
      val operation = named(parts[0], ExperimentOperation.entries)
      require(parts[1] in operation.sources) { "${parts[1]} is not a source of ${operation.id}" }
      val side = named(parts[2], ExperimentSide.entries)
      require(side in operation.sides) { "${side.id} is not a side of ${operation.id}" }
      return MemoryMeasurement(operation, parts[1], side)
    }

    private fun <T : ExperimentNamed> named(name: String, entries: List<T>): T =
      entries.firstOrNull { it.id == name.trim() } ?: throw IllegalArgumentException("unknown $name, expected one of ${entries.joinToString { it.id }}")
  }
}

class PictureExperiment(private val platform: ExperimentPlatform, private val parameters: ExperimentParameters, sourcesDir: File) {
  private val results = ExperimentResults(parameters.out, platform)
  private val sources = ExperimentSources(sourcesDir, platform)
  private val threads = HashMap<ExperimentCondition, ExperimentThread>()
  private val placements = LinkedHashMap<ExperimentCondition, Placement>()
  private val outputs = HashSet<String>()
  private val failures = HashSet<String>()
  private val prepareOptions = json.encodeToString(
    PrepareImageOptions.serializer(),
    PrepareImageOptions(picked = true, square = false, picture = PictureOptions(MAX_IMAGE_SIZE.toInt(), "auto"), previewMaxSize = EXPERIMENT_PREVIEW_MAX_SIZE.toInt())
  )
  private var startThermal: ThermalState? = null
  private var thermalWaitLeft = THERMAL_WAIT_LAUNCH_NANOS
  private val apple = System.getProperty("os.name").orEmpty().startsWith("Mac")
  private val deadlineNanos = parameters.deadline?.let { platform.nanos() + it * 1_000_000_000L }

  fun run() {
    try {
      chatBenchConfigure(1, 0)
      val memory = parameters.memory
      resolvePlacements(if (memory == null) parameters.conditions else listOf(ExperimentCondition.Background))
      writeDevice()
      if (memory == null) runGroups() else measureMemory(memory)
    } catch (e: Throwable) {
      results.line("DEVICE", "aborted", e.toString())
      throw e
    } finally {
      results.close()
      threads.values.forEach { it.close() }
    }
  }

  private fun resolvePlacements(conditions: List<ExperimentCondition>) {
    val capacities = if (apple) null else cpuValues("cpu_capacity") ?: cpuValues("cpufreq/cpuinfo_max_freq")
    fun cluster(value: (List<Long>) -> Long): Placement = when {
      capacities == null -> Placement.Unavailable("neither cpu_capacity nor cpuinfo_max_freq is readable")
      capacities.distinct().size < 2 -> Placement.Unavailable("every CPU has the capacity ${capacities.first()}")
      else -> value(capacities).let { selected -> Placement.Dedicated(capacities.foldIndexed(0L) { cpu, mask, capacity -> if (capacity == selected) mask or (1L shl cpu) else mask }, 0) }
    }
    for (condition in conditions) {
      val placement = when (condition) {
        ExperimentCondition.Main -> Placement.MainThread
        ExperimentCondition.Background -> Placement.Dedicated(0, 0)
        ExperimentCondition.Little -> if (apple) Placement.Dedicated(0, QOS_CLASS_BACKGROUND) else cluster { it.min() }
        ExperimentCondition.Big -> if (apple) Placement.Dedicated(0, QOS_CLASS_USER_INTERACTIVE) else cluster { it.max() }
      }
      val applied = if (placement is Placement.Dedicated) {
        val status = awaitPlacement(condition, placement)
        if (status == 0) placement else Placement.Unavailable("chat_bench_set_thread returned $status")
      } else placement
      placements[condition] = if (applied is Placement.Unavailable) applied else workerPlacementFailure(condition)?.let { Placement.Unavailable(it) } ?: applied
    }
  }

  private fun workerPlacementFailure(condition: ExperimentCondition): String? {
    val check = thread(condition).call { chatBenchSandboxPlacement() }
    results.line("DEVICE", "placement_check_${condition.id}", check)
    val placement = json.parseToJsonElement(check).jsonObject
    val caller = placement.getValue("caller").jsonObject
    val worker = placement["worker"] as? JsonObject ?: return "the sandbox's no-op call returned status ${placement["status"]}"
    val differing = (if (apple) APPLE_PLACED_FIELDS else LINUX_PLACED_FIELDS).filter { caller[it] != worker[it] }
    return if (differing.isEmpty()) null else "the sandbox's worker differs from the caller in ${differing.joinToString(", ")}"
  }

  private fun awaitPlacement(condition: ExperimentCondition, placement: Placement.Dedicated): Int {
    val start = platform.nanos()
    while (true) {
      val status = thread(condition).call { chatBenchSetThread(placement.cpuMask, placement.qos) }
      val waited = platform.nanos() - start
      if (status == 0 || waited >= PLACEMENT_WAIT_NANOS) {
        results.line("DEVICE", "placement_${condition.id}", "chat_bench_set_thread(0x%x, 0x%x) returned %d after %d ms".format(placement.cpuMask, placement.qos, status, waited / 1_000_000))
        return status
      }
      Thread.sleep(100)
    }
  }

  private fun thread(condition: ExperimentCondition): ExperimentThread =
    threads.getOrPut(condition) { if (condition == ExperimentCondition.Main) MainExperimentThread(platform) else DedicatedExperimentThread("experiment-${condition.id}") }

  private fun writeDevice() {
    platform.deviceLines().forEach { (key, value) -> results.line("DEVICE", key, value) }
    results.line("DEVICE", "clock", platform.clock)
    results.line("DEVICE", "rts_options", rtsOptions())
    results.line("DEVICE", "operations", parameters.operations.joinToString(",") { it.id })
    results.line("DEVICE", "conditions", parameters.conditions.joinToString(",") { it.id })
    results.line("DEVICE", "seed", parameters.seed)
    results.line("DEVICE", "repeat", parameters.repeat)
    results.line("DEVICE", "memory", parameters.memory?.let { "${it.operation.id}/${it.source}/${it.side.id}" })
    results.line("DEVICE", "deadline", parameters.deadline)
    results.line("DEVICE", "encrypted", if (parameters.encrypted) 1 else 0)
    results.line(
      "DEVICE", "encryption",
      "with encrypted 1, the sources of row, full and anim are stored as chat_encrypt_file writes them, as master's apps store received files by default, " +
        "by a temporary chat controller in background mode, whose agent runs only its subscriber thread"
    )
    results.line("DEVICE", "available_processors", Runtime.getRuntime().availableProcessors())
    cpuValues("cpu_capacity")?.let { results.line("DEVICE", "cpu_capacity", it.joinToString(",")) }
    cpuValues("cpufreq/cpuinfo_max_freq")?.let { results.line("DEVICE", "cpu_max_freq_khz", it.joinToString(",")) }
    procStatus("Cpus_allowed_list")?.let { results.line("DEVICE", "cpus_allowed", it) }
    placements.forEach { (condition, placement) ->
      results.line("DEVICE", "condition_${condition.id}", placement.description)
      if (placement !is Placement.Unavailable) thread(condition).call { threadScheduling() }?.let { results.line("DEVICE", "thread_${condition.id}", it) }
    }
    startThermal = platform.thermal()
    results.line("DEVICE", "thermal_status_start", startThermal?.status)
    results.line("DEVICE", "thermal_headroom_start", startThermal?.headroom)
    if (startThermal != null) results.line(
      "DEVICE", "thermal_wait",
      "after each group's pause, the runner waits until the thermal status is 0 and the thermal headroom at most $HEADROOM_MARGIN above its value at the start, " +
        "read every second, at most ${THERMAL_WAIT_NANOS / 1_000_000_000} s per group and ${THERMAL_WAIT_LAUNCH_NANOS / 1_000_000_000} s over the launch; " +
        "the GROUP line's thermal status and headroom are those when the group starts"
    )
    results.line("DEVICE", "energy_nj_start", chatBenchEnergyNj())
    results.line(
      "DEVICE", "sandbox_placement",
      "chat_bench_configure 1: the worker takes the caller's placement, the host's hint off, and each call's limits are in the worker's processor time, capped at 60 s elapsed"
    )
    results.line("DEVICE", "sandbox_build", chatBenchSandboxBuild())
    results.line(
      "DEVICE", "excluded",
      "$EXCLUDED_PLACEMENT: the caller or a sandbox worker ran on a CPU outside the condition's mask, or a worker did not take the caller's placement, " +
        "$EXCLUDED_FAILED: the operation failed, or the condition's placement failed or differed in the sandbox's worker and the operation did not run"
    )
    results.line("DEVICE", "sample_cpu", "the CPU where the operation ended: the calling thread's for master, the CPU where the sandbox's worker ended its last call for the sandbox")
    results.line("DEVICE", "warm_up", "the first block of each side is written as its BLOCK line only")
    results.line(
      "DEVICE", "timed_blocks",
      "each timed block after a side's first ends after a fifth of the side's minimum of operations, ${ExperimentOperation.Row.blockOperations} for showing and " +
        "${ExperimentOperation.Send.blockOperations} for sending, or after 3 s for showing and 5 s for sending, so that the sides alternate " +
        "and a side with its minimum of operations has at least $MIN_TIMED_BLOCKS timed blocks; once a side of an operation for showing has stopped, " +
        "it runs one operation, without SAMPLE and BLOCK lines, in its place of each later round of the sides that have not, " +
        "so that their blocks follow other sides' operations as in the alternation"
    )
    results.line(
      "DEVICE", "stopping_rule",
      "a side stops at its cap of operations or ${SIDE_NANOS / 1_000_000_000} s, or after its minimum of operations once the 95% interval of its mean, " +
        "by Student's t for n-1 degrees of freedom, is within ${(PRECISION * 100).toInt()}% of the mean"
    )
    results.line("DEVICE", "idle", "a pause of ${IDLE_MILLIS / 1000} s before each group, written as its IDLE line with the process's CPU ns over it")
    results.line(
      "DEVICE", "energy_blocks",
      "after a group's timed blocks, each side of a showing operation with included operations runs 2 blocks of 3 s of repeated operations, in mirrored order of the sides, " +
        "each block one call on the condition's thread: a loop of the operation and its free, with the block's start, end and energy read on that thread, " +
        "written as BLOCK lines of purpose $ENERGY without SAMPLE lines"
    )
    results.line("DEVICE", "animation", "both sides decode each frame of an animation at its frame time, so the wall time of anim is paced, and its sides compare by processor time and energy")
    results.line("DEVICE", "freed", "the bitmaps of each operation are freed after its timer")
    results.line("DEVICE", "instance_ns", "ns creating and freeing sandbox instances, from chat_bench_sandbox_totals")
    results.flush()
  }

  private fun runGroups() {
    val groups = buildGroups()
    writeSources()
    val random = Random(parameters.seed)
    val first = groups.indices.shuffled(random)
    val again = first.shuffled(random).take(ceil(groups.size * parameters.repeat).toInt())
    val planned: List<() -> Unit> =
      first.mapIndexed { order, index -> { runGroup(groups[index], index, order, 1) } } +
        again.mapIndexed { k, index -> { runGroup(groups[index], groups.size + k, first.size + k, 2) } }
    var started = 0
    for (start in planned) {
      if (deadlineNanos != null && platform.nanos() >= deadlineNanos) break
      start()
      started++
    }
    if (started < planned.size) results.line("DEVICE", "deadline_reached", "${planned.size - started} of ${planned.size} groups not started")
    results.line("DEVICE", "sandbox_instances_created", chatBenchSandboxTotals()[0])
    platform.observedLines().forEach { (key, value) -> results.line("DEVICE", key, value) }
    results.line("END", started, results.samples, results.excluded)
  }

  private fun buildGroups(): List<ExperimentGroup> {
    val masterAbsent = LinkedHashSet<String>()
    val groups = parameters.operations.flatMap { operation ->
      operation.sources.flatMap { name ->
        val source = storedSource(operation, name)
        val sides = operation.sides.mapNotNull { side -> sideWork(side, operation, source)?.let { GroupSide(side, it) } }
        if (sides.none { it.side == ExperimentSide.Master }) masterAbsent += "${operation.id}/$name"
        parameters.conditions.filter { operation.shows || it != ExperimentCondition.Main }.map { ExperimentGroup(operation, source, it, sides) }
      }
    }
    results.line("DEVICE", "master_absent", masterAbsent.joinToString(","))
    return groups
  }

  private fun writeSources() {
    sources.made.forEach { results.line("SOURCE", it.name, it.format, it.width, it.height, it.file.length(), sha256(it.file)) }
    results.line("DEVICE", "sources_generated", sources.generated.joinToString(","))
    results.flush()
  }

  private fun sideWork(side: ExperimentSide, operation: ExperimentOperation, source: ExperimentSource): (() -> ExperimentOutcome)? =
    if (side == ExperimentSide.Master) platform.masterSide(operation, source) else when (operation) {
      ExperimentOperation.Send -> sandboxSend(source.input)
      ExperimentOperation.Row, ExperimentOperation.Full -> sandboxShow(source, PictureOrigin.Others, platform.masterSize(operation, source), animation = false)
      ExperimentOperation.Preview -> sandboxShow(source, PictureOrigin.OthersPreview, platform.masterSize(operation, source), animation = false)
      ExperimentOperation.Anim -> sandboxShow(source, PictureOrigin.Others, platform.masterSize(operation, source), animation = true)
    }

  private fun storedSource(operation: ExperimentOperation, name: String): ExperimentSource = when (operation) {
    ExperimentOperation.Row, ExperimentOperation.Full, ExperimentOperation.Anim -> if (parameters.encrypted) sources.encrypted(name) else sources.source(name)
    else -> sources.source(name)
  }

  private fun sandboxSend(path: String): () -> ExperimentOutcome = {
    when (val prepared = json.decodeFromString(PreparedPicture.serializer(), nativeChatPrepareImage(path, -1, prepareOptions))) {
      is PreparedPicture.Prepared -> prepared.picture?.let { ExperimentOutcome.Sent(Base64.getDecoder().decode(it), prepared.preview) {} } ?: ExperimentOutcome.Failed("prepared without a picture")
      is PreparedPicture.Refused -> ExperimentOutcome.Failed("refused: ${prepared.refusal}")
      is PreparedPicture.Transient -> ExperimentOutcome.Failed("transient: ${prepared.failure}")
      else -> ExperimentOutcome.Failed("prepared as ${prepared::class.simpleName}")
    }
  }

  private fun sandboxShow(source: ExperimentSource, origin: PictureOrigin, box: Pair<Int, Int>, animation: Boolean): () -> ExperimentOutcome = {
    val info = IntArray(7)
    val image = nativeChatImageOpen(source.input, source.cryptoArgs?.fileKey, source.cryptoArgs?.fileNonce, origin.code, box.first, box.second, info)
    val status = info[0]
    if (status == 0 || status == 3 || status == 4) {
      try {
        if (animation && status != 4) ExperimentOutcome.Failed("opened with status $status, not as an animation")
        else platform.sandboxFrames(image, info, if (animation) info[3] else 1)
      } finally {
        nativeChatImageClose(image)
      }
    } else ExperimentOutcome.Failed("opened with status $status")
  }

  private fun runGroup(group: ExperimentGroup, id: Int, order: Int, run: Int) {
    val idleStart = platform.nanos()
    val idleCpu = chatBenchProcessCpuNs()
    Thread.sleep(IDLE_MILLIS)
    results.line("IDLE", id, idleStart, platform.nanos(), chatBenchProcessCpuNs() - idleCpu)
    val thermal = awaitThermal()
    results.line("GROUP", id, group.operation.id, group.source.name, group.condition.id, order, thermal?.status, "", thermal?.headroom?.takeUnless { it.isNaN() })
    results.flush()
    val states = group.sides.shuffled(Random(parameters.seed + id)).map(::SideState)
    var forward = true
    while (states.any { !it.done }) {
      for (state in if (forward) states else states.asReversed()) {
        if (!state.done) runBlock(group, id, run, state)
        else if (group.operation.shows && states.any { !it.done }) runUnsampledOperation(group, state)
      }
      forward = !forward
    }
    if (group.operation.shows) {
      val measured = states.filter { it.count > 0 }
      for (state in measured + measured.asReversed()) runEnergyBlock(group, id, state)
    }
  }

  private fun awaitThermal(): ThermalState? {
    val start = startThermal ?: return null
    val waitStart = platform.nanos()
    val deadline = waitStart + minOf(THERMAL_WAIT_NANOS, thermalWaitLeft)
    try {
      while (true) {
        val now = platform.thermal() ?: return null
        val cool = now.status == 0 && (start.headroom.isNaN() || now.headroom <= start.headroom + HEADROOM_MARGIN)
        if (cool || platform.nanos() >= deadline) return now
        Thread.sleep(1000)
      }
    } finally {
      thermalWaitLeft -= platform.nanos() - waitStart
    }
  }

  private fun runBlock(group: ExperimentGroup, id: Int, run: Int, state: SideState) {
    val failure = placementFailure(group.condition)
    if (failure != null) {
      val now = platform.nanos()
      writeSample(group, id, run, state, Measured(ExperimentOutcome.Failed("placement: $failure"), now, 0, 0, 0, 0, 0, -1, -1, SandboxCalls(0, 0, 0, -1)), EXCLUDED_FAILED)
      state.attempts++
      state.done = true
      writeBlock(id, state, now, now, 0, null, TIMED)
      return
    }
    val thread = thread(group.condition)
    val placement = placements.getValue(group.condition)
    state.side.side.sandboxInstances?.let { chatBenchConfigure(1, it) }
    val warmUp = state.blocks == 0
    val energy = chatBenchEnergyNj()
    val start = platform.nanos()
    var operations = 0
    while (true) {
      val measured = thread.call { measure(state.side.work) }
      operations++
      val elapsed = platform.nanos() - start
      if (!warmUp) {
        val excluded = exclusion(measured, placement)
        writeSample(group, id, run, state, measured, excluded)
        state.attempts++
        if (excluded == 0) state.include(measured.wallNanos)
        if (state.stops(group.operation, elapsed)) {
          state.done = true
          break
        }
      }
      if (elapsed >= group.operation.blockNanos || !warmUp && operations >= group.operation.blockOperations) break
    }
    val end = platform.nanos()
    if (!warmUp) state.measuredNanos += end - start
    writeBlock(id, state, start, end, operations, energySince(energy), TIMED)
  }

  private fun runEnergyBlock(group: ExperimentGroup, id: Int, state: SideState) {
    val failure = placementFailure(group.condition)
    if (failure != null) {
      failed(group, state.side.side, "placement before an energy block: $failure")
      return
    }
    state.side.side.sandboxInstances?.let { chatBenchConfigure(1, it) }
    val block = thread(group.condition).call { repeatFor(group.operation.blockNanos, state.side.work) }
    block.failure?.let { failed(group, state.side.side, "in an energy block: $it") }
    writeBlock(id, state, block.start, block.end, block.operations, block.energyNj, ENERGY)
  }

  private fun repeatFor(nanos: Long, work: () -> ExperimentOutcome): EnergyBlock {
    val energy = chatBenchEnergyNj()
    val start = platform.nanos()
    var operations = 0
    var failure: String? = null
    do {
      val outcome = perform(work)
      outcome.free()
      if (failure == null && outcome is ExperimentOutcome.Failed) failure = outcome.reason
      operations++
    } while (platform.nanos() - start < nanos)
    val end = platform.nanos()
    return EnergyBlock(start, end, operations, energySince(energy), failure)
  }

  private fun runUnsampledOperation(group: ExperimentGroup, state: SideState) {
    state.side.side.sandboxInstances?.let { chatBenchConfigure(1, it) }
    val outcome = thread(group.condition).call { perform(state.side.work).also { it.free() } }
    if (outcome is ExperimentOutcome.Failed) failed(group, state.side.side, "between other sides' blocks: ${outcome.reason}")
  }

  private fun placementFailure(condition: ExperimentCondition): String? = when (val placement = placements.getValue(condition)) {
    Placement.MainThread -> null
    is Placement.Unavailable -> placement.reason
    is Placement.Dedicated -> thread(condition).call { chatBenchSetThread(placement.cpuMask, placement.qos) }.takeIf { it != 0 }?.let { "chat_bench_set_thread returned $it" }
  }

  private fun energySince(start: Long): Long? = chatBenchEnergyNj().let { end -> if (start <= 0 || end <= 0) null else end - start }

  private fun writeBlock(id: Int, state: SideState, start: Long, end: Long, operations: Int, energyNj: Long?, purpose: String) {
    results.line("BLOCK", id, state.side.side.id, state.blocks, start, end, operations, energyNj, purpose)
    state.blocks++
    results.flush()
  }

  private fun measure(work: () -> ExperimentOutcome): Measured {
    val totals = chatBenchSandboxTotals()
    chatBenchSandboxCalls()
    val processCpu = chatBenchProcessCpuNs()
    val threadCpu = chatBenchThreadCpuNs()
    val firstCpu = chatBenchCurrentCpu()
    val started = platform.nanos()
    val outcome = perform(work)
    val ended = platform.nanos()
    val lastCpu = chatBenchCurrentCpu()
    val threadCpuEnd = chatBenchThreadCpuNs()
    val processCpuEnd = chatBenchProcessCpuNs()
    val calls = chatBenchSandboxCalls()
    val totalsEnd = chatBenchSandboxTotals()
    outcome.free()
    return Measured(
      outcome = outcome,
      startedNanos = started,
      wallNanos = ended - started,
      threadCpuNanos = threadCpuEnd - threadCpu,
      processCpuNanos = processCpuEnd - processCpu,
      workerCpuNanos = totalsEnd[3] - totals[3],
      instanceNanos = totalsEnd[1] - totals[1] + totalsEnd[2] - totals[2],
      firstCpu = firstCpu,
      lastCpu = lastCpu,
      calls = SandboxCalls(calls[0], calls[1], calls[2], calls[3].toInt())
    )
  }

  private fun exclusion(measured: Measured, placement: Placement): Int = when {
    measured.outcome is ExperimentOutcome.Failed -> EXCLUDED_FAILED
    measured.calls.misplaced > 0 -> EXCLUDED_PLACEMENT
    placement is Placement.Dedicated && placement.cpuMask != 0L &&
      !(placement.allows(measured.firstCpu) && placement.allows(measured.lastCpu) && placement.allowsAll(measured.calls.cpus)) -> EXCLUDED_PLACEMENT
    else -> 0
  }

  private fun writeSample(group: ExperimentGroup, id: Int, run: Int, state: SideState, measured: Measured, excluded: Int) {
    val side = state.side.side
    val output: Triple<Int?, Int?, Long?> = when (val outcome = measured.outcome) {
      is ExperimentOutcome.Shown -> Triple(outcome.width, outcome.height, outcome.bytes)
      is ExperimentOutcome.Sent -> {
        writeOutputs(group, side, outcome)
        val size = stillSize(outcome.picture)
        Triple(size?.first, size?.second, outcome.picture.size.toLong())
      }
      is ExperimentOutcome.Failed -> {
        failed(group, side, outcome.reason)
        Triple(null, null, null)
      }
    }
    results.line(
      "SAMPLE", platform.device, run, id, group.operation.id, group.source.name, group.condition.id, side.id, state.blocks, state.attempts, excluded,
      measured.wallNanos, measured.threadCpuNanos, measured.processCpuNanos, measured.workerCpuNanos, measured.instanceNanos, measured.cpu, "",
      output.first, output.second, output.third, measured.startedNanos
    )
    results.counted(excluded != 0)
  }

  private fun failed(group: ExperimentGroup, side: ExperimentSide, reason: String) {
    val key = "failure:${group.operation.id}:${group.source.name}:${side.id}:${group.condition.id}"
    if (failures.add(key)) results.line("DEVICE", key, reason)
  }

  private fun writeOutputs(group: ExperimentGroup, side: ExperimentSide, sent: ExperimentOutcome.Sent) {
    val key = "output:${group.operation.id}:${group.source.name}:${side.id}"
    if (!outputs.add(key)) return
    val picture = stillSize(sent.picture)
    results.line("SOURCE", "$key:picture", stillFormat(sent.picture), picture?.first, picture?.second, sent.picture.size, sha256(sent.picture))
    val previewBytes = dataUriBytes(sent.preview)
    val preview = stillSize(previewBytes)
    results.line("SOURCE", "$key:preview", stillFormat(previewBytes), preview?.first, preview?.second, sent.preview.length, sha256(sent.preview.toByteArray()))
  }

  private fun measureMemory(memory: MemoryMeasurement) {
    val source = storedSource(memory.operation, memory.source)
    writeSources()
    val work = sideWork(memory.side, memory.operation, source) ?: throw IllegalArgumentException("${memory.operation.id}/${memory.source} has no ${memory.side.id} side here")
    val placement = placements.getValue(ExperimentCondition.Background)
    check(placement is Placement.Dedicated) { "the background condition is ${placement.description}" }
    val thread = thread(ExperimentCondition.Background)
    memory.side.sandboxInstances?.let { chatBenchConfigure(1, it) }
    results.line("DEVICE", "memory_reset", chatBenchResetPeakMemory())
    val afterReset = chatBenchPeakMemory()
    results.line("DEVICE", "memory_after_reset_bytes", afterReset)
    val outcomes = List(MEMORY_OPERATIONS) { thread.call(work).also { it.free() } }
    val peak = chatBenchPeakMemory()
    val afterClose = if (chatBenchResetPeakMemory() == 0) chatBenchPeakMemory() else null
    outcomes.firstNotNullOfOrNull { it as? ExperimentOutcome.Failed }?.let {
      results.line("DEVICE", "failure:${memory.operation.id}:${memory.source}:${memory.side.id}:background", it.reason)
    }
    results.line(
      "DEVICE", "memory_operations",
      "$MEMORY_OPERATIONS consecutive operations on one source; MEMORY: the peak over them, then the resident memory before them " +
        "and after the last one's close, each read as the peak just after its reset"
    )
    results.line("MEMORY", memory.operation.id, memory.source, memory.side.id, peak, afterReset, afterClose)
    platform.observedLines().forEach { (key, value) -> results.line("DEVICE", key, value) }
    results.line("END", 0, 0, 0)
  }
}

fun resizeImageFileToStrSize(path: String, maxDataSize: Long): String? =
  chatBenchMasterResizeImageFileUri(path, maxDataSize.toInt()).ifEmpty { null }

fun resizeImageFileToDataSize(path: String, maxDataSize: Long): ByteArray? =
  chatBenchMasterResizeImageFile(path, maxDataSize.toInt(), -1).ifEmpty { null }?.let { Base64.getDecoder().decode(it) }

private enum class ReceivedImageFileType(val signatures: List<List<Int?>>) {
  JPEG(listOf(listOf(0xFF, 0xD8, 0xFF))),
  PNG(listOf(listOf(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A))),
  GIF(listOf(ascii("GIF87a"), ascii("GIF89a"))),
  WEBP(listOf(ascii("RIFF") + List(4) { null } + ascii("WEBP")));

  fun matches(data: ByteArray): Boolean = signatures.any { signature ->
    data.size >= signature.size && signature.withIndex().all { (i, b) -> b == null || b == data[i].toInt() and 0xFF }
  }
}

fun isImageFile(data: ByteArray): Boolean = ReceivedImageFileType.entries.any { it.matches(data) }

private fun ascii(s: String): List<Int?> = s.map { it.code }

private sealed class Placement {
  object MainThread : Placement()
  class Dedicated(val cpuMask: Long, val qos: Int) : Placement() {
    fun allows(cpu: Int): Boolean = cpu in 0..63 && (cpuMask ushr cpu) and 1L == 1L
    fun allowsAll(cpus: Long): Boolean = (cpus and cpuMask.inv()) == 0L
  }
  class Unavailable(val reason: String) : Placement()

  val description: String get() = when (this) {
    MainThread -> "the main thread"
    is Dedicated -> "a dedicated thread, CPU mask 0x%x, QoS 0x%x".format(cpuMask, qos)
    is Unavailable -> "unavailable: $reason"
  }
}

private interface ExperimentThread : AutoCloseable {
  fun <T> call(work: () -> T): T
}

private class MainExperimentThread(private val platform: ExperimentPlatform) : ExperimentThread {
  override fun <T> call(work: () -> T): T = platform.onMain(work)
  override fun close() {}
}

private class DedicatedExperimentThread(name: String) : ExperimentThread {
  private val executor = Executors.newSingleThreadExecutor { Thread(it, name) }

  override fun <T> call(work: () -> T): T =
    try {
      executor.submit(Callable { work() }).get()
    } catch (e: ExecutionException) {
      throw e.cause ?: e
    }

  override fun close() = executor.shutdown()
}

private class GroupSide(val side: ExperimentSide, val work: () -> ExperimentOutcome)

private class ExperimentGroup(val operation: ExperimentOperation, val source: ExperimentSource, val condition: ExperimentCondition, val sides: List<GroupSide>)

private class SideState(val side: GroupSide) {
  var blocks = 0
  var attempts = 0
  var measuredNanos = 0L
  var done = false
  var count = 0
    private set
  private var mean = 0.0
  private var squares = 0.0

  fun include(wallNanos: Long) {
    count++
    val delta = wallNanos - mean
    mean += delta / count
    squares += delta * (wallNanos - mean)
  }

  fun stops(operation: ExperimentOperation, blockNanos: Long): Boolean =
    attempts >= operation.maxOperations || measuredNanos + blockNanos >= SIDE_NANOS || (count >= operation.minOperations && precise())

  private fun precise(): Boolean = count >= 2 && studentT975(count - 1) * sqrt(squares / (count - 1) / count) <= PRECISION * mean
}

private fun studentT975(degrees: Int): Double = when (degrees) {
  1 -> 12.706204736174698
  2 -> 4.302652729749464
  else -> {
    val z = Z_975
    val terms = listOf(
      (z.pow(3) + z) / 4,
      (5 * z.pow(5) + 16 * z.pow(3) + 3 * z) / 96,
      (3 * z.pow(7) + 19 * z.pow(5) + 17 * z.pow(3) - 15 * z) / 384,
      (79 * z.pow(9) + 776 * z.pow(7) + 1482 * z.pow(5) - 1920 * z.pow(3) - 945 * z) / 92160
    )
    z + terms.withIndex().sumOf { (power, term) -> term / degrees.toDouble().pow(power + 1) }
  }
}

private class Measured(
  val outcome: ExperimentOutcome,
  val startedNanos: Long,
  val wallNanos: Long,
  val threadCpuNanos: Long,
  val processCpuNanos: Long,
  val workerCpuNanos: Long,
  val instanceNanos: Long,
  val firstCpu: Int,
  val lastCpu: Int,
  val calls: SandboxCalls
) {
  val cpu: Int get() = if (calls.count > 0) calls.lastCpu else lastCpu
}

private class SandboxCalls(val count: Long, val misplaced: Long, val cpus: Long, val lastCpu: Int)

private class EnergyBlock(val start: Long, val end: Long, val operations: Int, val energyNj: Long?, val failure: String?)

private fun perform(work: () -> ExperimentOutcome): ExperimentOutcome =
  try {
    work()
  } catch (e: Exception) {
    ExperimentOutcome.Failed(e.toString())
  }

private class ExperimentResults(file: File, private val platform: ExperimentPlatform) {
  private val writer = file.absoluteFile.apply { parentFile?.mkdirs() }.bufferedWriter()
  private val pending = ArrayList<String>()
  var samples = 0
    private set
  var excluded = 0
    private set

  fun line(kind: String, vararg fields: Any?) {
    pending += buildString {
      append(kind)
      for (field in fields) {
        append('\t')
        if (field != null) append(field.toString().replace('\t', ' ').replace('\n', ' '))
      }
    }
  }

  fun counted(excludedSample: Boolean) {
    samples++
    if (excludedSample) excluded++
  }

  fun flush() {
    if (pending.isEmpty()) return
    for (line in pending) {
      writer.write(line)
      writer.newLine()
    }
    writer.flush()
    platform.stream(pending.map { "EXPERIMENT $it" })
    pending.clear()
  }

  fun close() {
    flush()
    writer.close()
  }
}

private class ExperimentSources(private val dir: File, private val platform: ExperimentPlatform) {
  private val sources = LinkedHashMap<String, ExperimentSource>()
  private val encryptedSources = LinkedHashMap<String, ExperimentSource>()
  val made: Collection<ExperimentSource> get() = sources.values
  val generated = ArrayList<String>()
  private val controller: ChatCtrl by lazy {
    val migrated = chatMigrateInitKey(File(dir, "controller").absolutePath, "", 0, MigrationConfirmation.YesUp.value, 1)
    val result = json.decodeFromString(DBMigrationResult.serializer(), migrated[0] as String)
    check(result == DBMigrationResult.OK) { "the temporary chat controller did not start: $result" }
    migrated[1] as ChatCtrl
  }

  fun source(name: String): ExperimentSource = sources[name] ?: make(name).also { sources[name] = it }

  fun encrypted(name: String): ExperimentSource = encryptedSources.getOrPut(name) {
    val plain = source(name)
    val file = File(dir, "${plain.file.name}.encrypted")
    val keys = cached("${file.name}.json") { json.encodeToString(CryptoFileArgs.serializer(), encrypt(plain.file, file)).toByteArray() }
    ExperimentSource(name, plain.format, plain.width, plain.height, plain.frames, file, file.absolutePath, json.decodeFromString(CryptoFileArgs.serializer(), keys.readText()))
  }

  private fun encrypt(from: File, to: File): CryptoFileArgs =
    when (val written = json.decodeFromString(WriteFileResult.serializer(), chatEncryptFile(controller, from.absolutePath, to.absolutePath))) {
      is WriteFileResult.Result -> written.cryptoArgs
      is WriteFileResult.Error -> throw IllegalStateException("chat_encrypt_file refused ${from.name}: ${written.writeError}")
    }

  private fun make(name: String): ExperimentSource = when (name) {
    "jpeg-1280x960" -> photo(name, StillFormat.Jpeg, 1280, 960, 1)
    "jpeg-4032x3024" -> photo(name, StillFormat.Jpeg, 4032, 3024, 2)
    "jpeg-8064x6048" -> photo(name, StillFormat.Jpeg, 8064, 6048, 3)
    "png-1179x2556" -> screenshot(name, 1179, 2556, alpha = false)
    "png-4032x3024" -> photo(name, StillFormat.Png, 4032, 3024, 4)
    "webp-1280x960" -> photo(name, StillFormat.Webp, 1280, 960, 5)
    "webp-4032x3024" -> photo(name, StillFormat.Webp, 4032, 3024, 6)
    "webp-1600x1200" -> photo(name, StillFormat.Webp, 1600, 1200, 7)
    "png-1179x2556-alpha" -> screenshot(name, 1179, 2556, alpha = true)
    "jpeg-sent" -> sent(name, source("jpeg-4032x3024"))
    "png-sent" -> sent(name, source("png-1179x2556-alpha"))
    "jpeg-preview" -> preview(name, source("jpeg-4032x3024"))
    "png-preview" -> preview(name, source("png-1179x2556-alpha"))
    "gif-480x360" -> animation(name, "gif") { benchGif(ANIMATION_FRAMES, ANIMATION_DELAY_CENTISECONDS) }
    "webp-480x360" -> animation(name, "webp", ::animatedWebp)
    else -> throw IllegalArgumentException("unknown source $name")
  }

  private fun photo(name: String, format: StillFormat, width: Int, height: Int, seed: Int): ExperimentSource {
    val file = cached("$name.${format.id}") {
      val pixels = PhotoPixels(width, height, seed)
      platform.encodeStill(format, width, height, alpha = false, row = pixels::row)
    }
    return ExperimentSource(name, format.id, width, height, 1, file, file.absolutePath)
  }

  private fun screenshot(name: String, width: Int, height: Int, alpha: Boolean): ExperimentSource {
    val file = cached("$name.png") {
      val pixels = ScreenshotPixels(width, height, alpha)
      platform.encodeStill(StillFormat.Png, width, height, alpha, pixels::row)
    }
    return ExperimentSource(name, StillFormat.Png.id, width, height, 1, file, file.absolutePath)
  }

  private fun sent(name: String, original: ExperimentSource): ExperimentSource {
    val file = cached("$name.picture") { resizeImageFileToDataSize(original.input, MAX_IMAGE_SIZE) ?: throw IllegalStateException("master's pipeline returned no picture of ${original.name}") }
    val bytes = file.readBytes()
    val size = stillSize(bytes) ?: throw IllegalStateException("$name is neither JPEG nor PNG")
    return ExperimentSource(name, stillFormat(bytes), size.first, size.second, 1, file, file.absolutePath)
  }

  private fun preview(name: String, original: ExperimentSource): ExperimentSource {
    val file = cached("$name.txt") { (resizeImageFileToStrSize(original.input, EXPERIMENT_PREVIEW_MAX_SIZE) ?: throw IllegalStateException("master's pipeline returned no preview of ${original.name}")).toByteArray() }
    val dataUri = file.readText()
    val bytes = dataUriBytes(dataUri)
    val size = stillSize(bytes) ?: throw IllegalStateException("$name is neither JPEG nor PNG")
    return ExperimentSource(name, stillFormat(bytes), size.first, size.second, 1, file, dataUri)
  }

  private fun animation(name: String, format: String, encode: () -> ByteArray): ExperimentSource {
    val file = cached("$name.$format", encode)
    return ExperimentSource(name, format, BENCH_ANIMATION_WIDTH, BENCH_ANIMATION_HEIGHT, ANIMATION_FRAMES, file, file.absolutePath)
  }

  private fun animatedWebp(): ByteArray {
    val width = BENCH_ANIMATION_WIDTH
    val frames = List(ANIMATION_FRAMES) { frame ->
      val indices = benchFrameIndices(frame)
      webpImageChunks(platform.encodeStill(StillFormat.Webp, width, BENCH_ANIMATION_HEIGHT, alpha = false) { y, row ->
        for (x in 0 until width) row[x] = 0xFF shl 24 or benchPaletteRgb(indices[y * width + x])
      })
    }
    return animatedWebpContainer(width, BENCH_ANIMATION_HEIGHT, frames, ANIMATION_DELAY_CENTISECONDS * 10)
  }

  private fun cached(fileName: String, make: () -> ByteArray): File {
    dir.mkdirs()
    val file = File(dir, fileName)
    if (!file.exists()) {
      val partial = File(dir, "$fileName.partial")
      partial.writeBytes(make())
      check(partial.renameTo(file)) { "unable to rename $partial" }
      generated += fileName
    }
    return file
  }
}

private class PhotoPixels(private val width: Int, height: Int, seed: Int) {
  private val side = maxOf(width, height)
  private val octaves = listOf(
    ColourOctave(width, side / 5, 110, 24, seed * 8 + 1),
    ColourOctave(width, side / 40, 48, 1, seed * 8 + 2),
    ColourOctave(width, side / 160, 36, 1, seed * 8 + 3),
    ColourOctave(width, side / 500, 28, 1, seed * 8 + 4)
  )
  private val salt = seed * 8 + 5
  private val sums = IntArray(width * 3)

  fun row(y: Int, pixels: IntArray) {
    sums.fill(128)
    for (octave in octaves) octave.add(y, sums)
    for (x in 0 until width) {
      val grain = mix(x, y, salt)
      pixels[x] = 0xFF shl 24 or (channel(x, 0, grain) shl 16) or (channel(x, 1, grain shr 8) shl 8) or channel(x, 2, grain shr 16)
    }
  }

  private fun channel(x: Int, c: Int, grain: Int): Int = (sums[x * 3 + c] + (grain and 15) - 8).coerceIn(0, 255)
}

private class ColourOctave(private val width: Int, cellSide: Int, private val amplitude: Int, private val step: Int, private val salt: Int) {
  private val cell = cellSide.coerceAtLeast(1)
  private val top = IntArray((width / cell + 2) * 3)
  private val bottom = IntArray(top.size)
  private var latticeRow = -1

  fun add(y: Int, sums: IntArray) {
    val gy = y / cell
    if (gy != latticeRow) {
      lattice(gy, top)
      lattice(gy + 1, bottom)
      latticeRow = gy
    }
    val fy = y % cell
    for (x in 0 until width) {
      val left = x / cell * 3
      val fx = x % cell
      for (c in 0..2) {
        val upper = top[left + c] * (cell - fx) + top[left + 3 + c] * fx
        val lower = bottom[left + c] * (cell - fx) + bottom[left + 3 + c] * fx
        val value = (upper * (cell - fy) + lower * fy) / (cell * cell)
        sums[x * 3 + c] += (value / step * step - 128) * amplitude / 128
      }
    }
  }

  private fun lattice(gy: Int, values: IntArray) {
    for (i in values.indices) values[i] = mix(i, gy, salt) and 0xFF
  }
}

private fun mix(x: Int, y: Int, salt: Int): Int {
  var h = x * -0x61c88647 + y * 0x27d4eb2d + salt
  h = (h xor (h ushr 15)) * 0x2c1b3c6d
  return h xor (h ushr 12)
}

private class ScreenshotPixels(private val width: Int, private val height: Int, private val alpha: Boolean) {
  private val header = height / 16
  private val radius = width / 12
  private val pictureTop = height * 5 / 16
  private val pictureBottom = height * 9 / 16
  private val picture = PhotoPixels(width, height, 11)
  private val pictureRow = IntArray(width)

  fun row(y: Int, pixels: IntArray) {
    if (y in pictureTop until pictureBottom) picture.row(y, pictureRow)
    for (x in 0 until width) pixels[x] = if (alpha && outsideCorner(x, y)) 0 else colour(x, y)
  }

  private fun colour(x: Int, y: Int): Int = when {
    y < header -> 0xFF2D6CDF.toInt()
    y in pictureTop until pictureBottom && x in width / 8 until width * 7 / 8 -> pictureRow[x]
    else -> textLine(x, y - header)
  }

  private fun textLine(x: Int, y: Int): Int {
    val line = y / 48
    val inLine = y % 48
    val glyph = mix((x - 120) / 14, line, 99)
    val glyphX = (x - 120) % 14
    val glyphWidth = 4 + (glyph and 7)
    return when {
      line % 4 == 0 && (x - 60) * (x - 60) + (inLine - 24) * (inLine - 24) < 28 * 28 -> 0xFF shl 24 or (line * 0x3A5F17 and 0xFFFFFF)
      x !in 120 until width - 120 - (mix(line, 0, 5) and 511) || inLine !in 12 + (glyph ushr 3 and 7) until 34 -> 0xFFFFFFFF.toInt()
      glyph ushr 6 and 7 == 0 || glyphX >= glyphWidth -> 0xFFFFFFFF.toInt()
      glyphX == 0 || glyphX == glyphWidth - 1 -> 0xFF9A9A9A.toInt()
      else -> 0xFF303030.toInt()
    }
  }

  private fun outsideCorner(x: Int, y: Int): Boolean {
    val dx = maxOf(radius - x, x - (width - 1 - radius), 0)
    val dy = maxOf(radius - y, y - (height - 1 - radius), 0)
    return dx * dx + dy * dy > radius * radius
  }
}

private fun webpImageChunks(webp: ByteArray): ByteArray {
  val out = ByteArrayOutputStream()
  var offset = 12
  while (offset + 8 <= webp.size) {
    val id = String(webp, offset, 4, Charsets.US_ASCII)
    val chunkBytes = 8 + littleEndian(webp, offset + 4, 4)
    val padded = chunkBytes + chunkBytes % 2
    if (id == "ALPH" || id == "VP8 " || id == "VP8L") out.write(webp, offset, minOf(padded, webp.size - offset))
    offset += padded
  }
  return out.toByteArray()
}

private fun animatedWebpContainer(width: Int, height: Int, frames: List<ByteArray>, durationMs: Int): ByteArray {
  val body = ByteArrayOutputStream()
  body.write("WEBP".toByteArray(Charsets.US_ASCII))
  val alpha = frames.any { String(it, 0, 4, Charsets.US_ASCII) == "ALPH" }
  riffChunk(body, "VP8X", byteArrayOf((if (alpha) 0x12 else 0x02).toByte(), 0, 0, 0) + littleEndian24(width - 1) + littleEndian24(height - 1))
  riffChunk(body, "ANIM", ByteArray(6))
  for (frame in frames) {
    riffChunk(body, "ANMF", littleEndian24(0) + littleEndian24(0) + littleEndian24(width - 1) + littleEndian24(height - 1) + littleEndian24(durationMs) + byteArrayOf(0x02) + frame)
  }
  val riff = ByteArrayOutputStream()
  riffChunk(riff, "RIFF", body.toByteArray())
  return riff.toByteArray()
}

private fun riffChunk(out: ByteArrayOutputStream, id: String, body: ByteArray) {
  out.write(id.toByteArray(Charsets.US_ASCII))
  out.write(byteArrayOf(body.size.toByte(), (body.size shr 8).toByte(), (body.size shr 16).toByte(), (body.size shr 24).toByte()))
  out.write(body)
  if (body.size % 2 == 1) out.write(0)
}

private fun littleEndian24(value: Int): ByteArray = byteArrayOf(value.toByte(), (value shr 8).toByte(), (value shr 16).toByte())

private fun littleEndian(bytes: ByteArray, offset: Int, count: Int): Int =
  (0 until count).fold(0) { value, i -> value or ((bytes[offset + i].toInt() and 0xFF) shl (8 * i)) }

private fun bigEndian(bytes: ByteArray, offset: Int, count: Int): Int =
  (0 until count).fold(0) { value, i -> value shl 8 or (bytes[offset + i].toInt() and 0xFF) }

private fun stillFormat(bytes: ByteArray): String = when (bytes.firstOrNull()) {
  0x89.toByte() -> StillFormat.Png.id
  0xFF.toByte() -> StillFormat.Jpeg.id
  else -> "unknown"
}

private fun stillSize(bytes: ByteArray): Pair<Int, Int>? = when (stillFormat(bytes)) {
  StillFormat.Png.id -> if (bytes.size >= 24) bigEndian(bytes, 16, 4) to bigEndian(bytes, 20, 4) else null
  StillFormat.Jpeg.id -> jpegSize(bytes)
  else -> null
}

private fun jpegSize(bytes: ByteArray): Pair<Int, Int>? {
  var offset = 2
  while (offset + 9 <= bytes.size) {
    if (bytes[offset] != 0xFF.toByte()) return null
    val marker = bytes[offset + 1].toInt() and 0xFF
    if (marker == 0xFF) {
      offset++
    } else if (marker in 0xC0..0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
      return bigEndian(bytes, offset + 7, 2) to bigEndian(bytes, offset + 5, 2)
    } else {
      offset += 2 + bigEndian(bytes, offset + 2, 2)
    }
  }
  return null
}

private fun dataUriBytes(dataUri: String): ByteArray = Base64.getDecoder().decode(dataUri.substringAfter(";base64,"))

private fun cpuValues(name: String): List<Long>? =
  try {
    File("/sys/devices/system/cpu").listFiles { file -> file.name.matches(Regex("cpu[0-9]+")) }
      ?.sortedBy { it.name.removePrefix("cpu").toInt() }
      ?.map { File(it, name).readText().trim().toLong() }
      ?.takeIf { it.isNotEmpty() }
  } catch (e: Exception) {
    null
  }

private fun threadScheduling(): String? =
  try {
    val fields = File("/proc/thread-self/stat").readText().substringAfterLast(") ").split(" ")
    "priority ${fields[15]}, nice ${fields[16]}, rt_priority ${fields[37]}, policy ${fields[38]}"
  } catch (e: Exception) {
    null
  }

private fun procStatus(field: String): String? =
  try {
    File("/proc/self/status").readLines().firstOrNull { it.startsWith("$field:") }?.substringAfter(':')?.trim()
  } catch (e: Exception) {
    null
  }

private fun sha256(file: File): String {
  val digest = MessageDigest.getInstance("SHA-256")
  file.inputStream().use { input ->
    val buffer = ByteArray(1 shl 16)
    while (true) {
      val read = input.read(buffer)
      if (read < 0) break
      digest.update(buffer, 0, read)
    }
  }
  return digest.digest().joinToString("") { "%02x".format(it) }
}

private fun sha256(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
