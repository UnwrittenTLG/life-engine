package engine.life

/**
 * The Life Engine, as Kotlin sees it. A thin wrapper over the C ABI through
 * JNI: it owns the handle, turns a status into an exception, and names the
 * values. Nothing here decides anything; every rule is in the engine.
 *
 * The native library is the one `zig build targets` produces for
 * aarch64-linux-android and x86_64-linux-android, packaged per ABI in the aar.
 */
class LifeException(val status: Int, message: String) : RuntimeException(message)

/** Q16.16 in the unit interval, as the engine holds it. */
@JvmInline
value class Unit(val raw: Int) {
    /** Only for display. Nothing in the engine branches on a float. */
    val fraction: Double get() = raw / 65536.0
    val percent: Int get() = Math.round(raw / 65536.0 * 100).toInt()
}

/** Everything a host draws about a person, with no second query. */
data class Sheet(
    val person: Long,
    val alive: Boolean,
    val stage: Int,
    val ageYears: Int,
    val ageMonths: Int,
    val region: Int,
    val household: Int,
    val givenName: Int,
    val familyName: Int,
    val needsPressing: Int,
    val relationships: Int,
    val memories: Int,
    val milestones: Int,
    val mood: Unit,
    val stress: Unit,
    val isolation: Unit,
)

data class Money(
    val liquidCents: Long,
    val debtCents: Long,
    val netWorthCents: Long,
    val monthIncomeCents: Long,
    val monthExpenseCents: Long,
    val creditScore: Int,
    val coverage: Int,
)

data class Work(
    val occupationId: Int,
    val monthlyWageCents: Long,
    val hoursPerWeek: Int,
    val monthsInRole: Int,
    val performance: Unit,
    val searching: Boolean,
)

/** Where somebody stands against a hardship, and every way out of it. */
data class Hardship(
    val hardship: Int,
    val monthsIn: Int,
    val workingExit: Int,
    val monthsUntilCompounding: Int,
    val exits: IntArray,
) {
    /** The engine guarantees this is never empty while a hardship is active. */
    val hasAWayOut: Boolean get() = exits.isNotEmpty()
}

/** One reachable route on the Life Map, with what it costs this person. */
data class Route(
    val destination: Int,
    val totalMonths: Int,
    val totalMoneyCents: Long,
    val forgoneIncomeCents: Long,
    val riskBps: Int,
    val obstacle: Int,
)

class World private constructor(private var handle: Long) : AutoCloseable {

    companion object {
        init {
            System.loadLibrary("life")
        }

        const val ABI_MAJOR = 0

        /** The first call a host makes. A major mismatch means stop. */
        @JvmStatic external fun abiVersion(): Int

        @JvmStatic
        fun open(seed: Long, people: Int = 4096): World {
            val version = abiVersion()
            require(version ushr 16 == ABI_MAJOR) {
                "the engine's abi major is ${version ushr 16}, this binding expects $ABI_MAJOR"
            }
            val handle = nativeCreate(seed, people)
            if (handle == 0L) throw LifeException(-2, "the engine could not create a world")
            return World(handle)
        }

        @JvmStatic private external fun nativeCreate(seed: Long, people: Int): Long
    }

    override fun close() {
        if (handle != 0L) {
            nativeDestroy(handle)
            handle = 0L
        }
    }

    fun beginLife(region: Int = 1, householdIncomeCents: Int = 280_000): Long =
        nativeBeginLife(handle, region, householdIncomeCents)

    /**
     * Advances by whole in-game minutes. Hand the measured cost back with
     * [reportStep] so the engine can thin the distance when a step runs long.
     */
    fun advance(minutes: Long): Int = nativeAdvance(handle, minutes)

    fun reportStep(nanoseconds: Long) = nativeReportStep(handle, nanoseconds)

    fun isAlive(person: Long): Boolean = nativeAlive(handle, person)

    fun sheet(person: Long): Sheet = nativeSheet(handle, person)
        ?: throw LifeException(-3, "no such person")

    fun money(person: Long): Money = nativeMoney(handle, person)
        ?: throw LifeException(-3, "no such person")

    fun work(person: Long): Work = nativeWork(handle, person)
        ?: throw LifeException(-3, "no such person")

    fun hardship(person: Long): Hardship = nativeHardship(handle, person)
        ?: throw LifeException(-3, "no such person")

    fun lifeMap(person: Long, limit: Int = 32): List<Route> =
        nativeLifeMap(handle, person, limit).toList()

    /** The save, as bytes. The host owns the file: the engine does no file IO. */
    fun snapshot(): ByteArray = nativeSnapshot(handle)

    /** A stable digest of the whole state, which two worlds that agree agree on. */
    fun hash(): Long = nativeHash(handle)

    fun stageLabel(stage: Int): String = nativeStageLabel(stage)
    fun occupationTitle(id: Int): String = nativeOccupationTitle(id)
    fun hardshipLabel(id: Int): String = nativeHardshipLabel(id)
    fun exitLabel(id: Int): String = nativeExitLabel(id)
    fun lifeStateLabel(id: Int): String = nativeLifeStateLabel(id)

    // The JNI layer carries no logic. Every one of these is a direct call into
    // the C ABI, generated from the header, with the status turned into a null
    // or an exception at this boundary and nowhere else.
    private external fun nativeDestroy(handle: Long)
    private external fun nativeBeginLife(handle: Long, region: Int, income: Int): Long
    private external fun nativeAdvance(handle: Long, minutes: Long): Int
    private external fun nativeReportStep(handle: Long, nanoseconds: Long)
    private external fun nativeAlive(handle: Long, person: Long): Boolean
    private external fun nativeSheet(handle: Long, person: Long): Sheet?
    private external fun nativeMoney(handle: Long, person: Long): Money?
    private external fun nativeWork(handle: Long, person: Long): Work?
    private external fun nativeHardship(handle: Long, person: Long): Hardship?
    private external fun nativeLifeMap(handle: Long, person: Long, limit: Int): Array<Route>
    private external fun nativeSnapshot(handle: Long): ByteArray
    private external fun nativeHash(handle: Long): Long
    private external fun nativeStageLabel(stage: Int): String
    private external fun nativeOccupationTitle(id: Int): String
    private external fun nativeHardshipLabel(id: Int): String
    private external fun nativeExitLabel(id: Int): String
    private external fun nativeLifeStateLabel(id: Int): String
}
