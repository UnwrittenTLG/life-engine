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

/**
 * Who is permitted to be here, on what terms and for how long. For most of the
 * country this says citizen by birth and is never read again.
 */
data class Papers(
    val status: Int,
    val origin: Int,
    val sponsor: Int,
    val proceedings: Int,
    val reliefUsed: Int,
    val afterLeaving: Int,
    val mayWork: Boolean,
    val tiedToOneEmployer: Boolean,
    val worksWithoutPermission: Boolean,
    val permanent: Boolean,
    val precarious: Boolean,
    val departed: Boolean,
    val arrived: Boolean,
    val credentialUnrecognised: Boolean,
    val barYears: Int,
    val monthsPresent: Int,
    val queueMonthsRemaining: Int,
    val expiresMinute: Long,
    val renewalCostCents: Long,
    val feesPaidCents: Long,
    val naturalisationEligible: Boolean,
    val naturalisationReason: Int,
)

/**
 * Everything available to somebody facing removal, with what arguing each one
 * costs. Never empty while anything applies.
 */
data class Relief(
    val available: IntArray,
    val costCents: LongArray,
    val oddsBps: IntArray,
    val represented: Boolean,
    val yearsPresent: Int,
) {
    val hasAWayOut: Boolean get() = available.isNotEmpty()
}

/**
 * A life that does not begin in the setting. The person is born abroad and
 * arrives at the age named, which is when their standing here starts mattering.
 */
data class Arrival(
    val status: Int,
    val origin: Int = 0,
    val sponsor: Int = 0,
    val ageYears: Int = 0,
    val fearsReturn: Boolean = false,
)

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

    fun beginLife(region: Int = 1, householdIncomeCents: Int = 280_000, arrival: Arrival? = null): Long =
        nativeBeginLife(
            handle,
            region,
            householdIncomeCents,
            arrival?.status ?: 0,
            arrival?.origin ?: 0,
            arrival?.sponsor ?: 0,
            arrival?.ageYears ?: 0,
            arrival != null && arrival.fearsReturn,
            arrival != null,
        )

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

    fun papers(person: Long): Papers = nativePapers(handle, person)
        ?: throw LifeException(-3, "no such person")

    fun relief(person: Long): Relief = nativeRelief(handle, person)
        ?: throw LifeException(-3, "no such person")

    /** Leaving, either way. Voluntary avoids the longest bar on returning. */
    fun depart(person: Long, voluntary: Boolean) = nativeDepart(handle, person, voluntary)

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
    fun statusLabel(id: Int): String = nativeStatusLabel(id)
    fun originLabel(id: Int): String = nativeOriginLabel(id)
    fun sponsorLabel(id: Int): String = nativeSponsorLabel(id)
    fun proceedingsLabel(id: Int): String = nativeProceedingsLabel(id)
    fun reliefLabel(id: Int): String = nativeReliefLabel(id)
    fun statusLossLabel(id: Int): String = nativeStatusLossLabel(id)
    fun afterLeavingLabel(id: Int): String = nativeAfterLeavingLabel(id)

    // The JNI layer carries no logic. Every one of these is a direct call into
    // the C ABI, generated from the header, with the status turned into a null
    // or an exception at this boundary and nowhere else.
    private external fun nativeDestroy(handle: Long)
    private external fun nativeBeginLife(
        handle: Long,
        region: Int,
        income: Int,
        arrivalStatus: Int,
        arrivalOrigin: Int,
        arrivalSponsor: Int,
        arrivalAgeYears: Int,
        arrivalFearsReturn: Boolean,
        beginsOutside: Boolean,
    ): Long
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
    private external fun nativePapers(handle: Long, person: Long): Papers?
    private external fun nativeRelief(handle: Long, person: Long): Relief?
    private external fun nativeDepart(handle: Long, person: Long, voluntary: Boolean)
    private external fun nativeStatusLabel(id: Int): String
    private external fun nativeOriginLabel(id: Int): String
    private external fun nativeSponsorLabel(id: Int): String
    private external fun nativeProceedingsLabel(id: Int): String
    private external fun nativeReliefLabel(id: Int): String
    private external fun nativeStatusLossLabel(id: Int): String
    private external fun nativeAfterLeavingLabel(id: Int): String
}
