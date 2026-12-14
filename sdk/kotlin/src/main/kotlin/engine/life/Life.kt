package engine.life

/**
 * The Life Engine, as Kotlin sees it. A thin wrapper over the C ABI through
 * JNI: it owns the handle, turns a status into an exception, and names the
 * values. Nothing here decides anything; every rule is in the engine.
 *
 * The native layer hands back flat arrays of primitives and nothing else, so
 * the C carries no knowledge of any Kotlin type and the field mapping lives
 * here where the compiler checks it.
 *
 * The native library is the one `zig build targets` produces for
 * aarch64-linux-android and x86_64-linux-android, packaged per ABI in the aar,
 * and the one `zig build jni` produces for the host.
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
    val milestones: Long,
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

    override fun equals(other: Any?): Boolean =
        other is Hardship && hardship == other.hardship && monthsIn == other.monthsIn &&
            workingExit == other.workingExit && monthsUntilCompounding == other.monthsUntilCompounding &&
            exits.contentEquals(other.exits)

    override fun hashCode(): Int = hardship * 31 + exits.contentHashCode()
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
    val hoursCap: Int,
    val monthsPresent: Int,
    val queueMonthsRemaining: Long,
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

    override fun equals(other: Any?): Boolean =
        other is Relief && available.contentEquals(other.available) &&
            costCents.contentEquals(other.costCents) && oddsBps.contentEquals(other.oddsBps) &&
            represented == other.represented && yearsPresent == other.yearsPresent

    override fun hashCode(): Int = available.contentHashCode()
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

/** What a tick cost and what it touched. */
data class TickReport(
    val minutes: Long,
    val days: Int,
    val months: Int,
    val finePeople: Int,
    val coarsePeople: Int,
    val deaths: Int,
    val births: Int,
    val eventsDropped: Int,
    val degrade: Int,
)

/** What two people have to talk about, and the words for it. */
data class Topic(val weight: Unit, val topic: Int, val lineId: Int)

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

        // Labels are static strings the engine owns, so they need no handle.
        @JvmStatic external fun stageLabel(id: Int): String
        @JvmStatic external fun occupationTitle(id: Int): String
        @JvmStatic external fun hardshipLabel(id: Int): String
        @JvmStatic external fun exitLabel(id: Int): String
        @JvmStatic external fun lifeStateLabel(id: Int): String
        @JvmStatic external fun credentialLabel(id: Int): String
        @JvmStatic external fun conditionLabel(id: Int): String
        @JvmStatic external fun kinshipLabel(id: Int): String
        @JvmStatic external fun topicLabel(id: Int): String
        @JvmStatic external fun statusLabel(id: Int): String
        @JvmStatic external fun originLabel(id: Int): String
        @JvmStatic external fun sponsorLabel(id: Int): String
        @JvmStatic external fun proceedingsLabel(id: Int): String
        @JvmStatic external fun reliefLabel(id: Int): String
        @JvmStatic external fun statusLossLabel(id: Int): String
        @JvmStatic external fun afterLeavingLabel(id: Int): String
        @JvmStatic external fun givenName(packed: Int): String
        @JvmStatic external fun familyName(index: Int): String

        /** What somebody actually says, which the engine composes itself. */
        @JvmStatic external fun lineText(lineId: Int): String
    }

    override fun close() {
        if (handle != 0L) {
            nativeDestroy(handle)
            handle = 0L
        }
    }

    fun beginLife(
        region: Int = 1,
        householdIncomeCents: Int = 280_000,
        tenure: Int = 1,
        arrival: Arrival? = null,
    ): Long =
        nativeBeginLife(
            handle,
            region,
            householdIncomeCents,
            tenure,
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
    fun advance(minutes: Long): TickReport {
        val r = nativeAdvance(handle, minutes)
        return TickReport(
            r[0], r[1].toInt(), r[2].toInt(), r[3].toInt(), r[4].toInt(),
            r[5].toInt(), r[6].toInt(), r[7].toInt(), r[8].toInt(),
        )
    }

    fun reportStep(nanoseconds: Long) = nativeReportStep(handle, nanoseconds)

    fun isAlive(person: Long): Boolean = nativeAlive(handle, person)

    fun now(): Long = nativeNow(handle)

    fun setFocus(person: Long) = nativeSetFocus(handle, person)

    fun setDistance(person: Long, distance: Int) = nativeSetDistance(handle, person, distance)

    fun sheet(person: Long): Sheet {
        val v = nativeSheet(handle, person) ?: throw LifeException(-3, "no such person")
        return Sheet(
            person = v[0],
            alive = v[1] != 0L,
            stage = v[2].toInt(),
            ageYears = v[3].toInt(),
            ageMonths = v[4].toInt(),
            region = v[5].toInt(),
            household = v[6].toInt(),
            givenName = v[7].toInt(),
            familyName = v[8].toInt(),
            needsPressing = v[9].toInt(),
            relationships = v[10].toInt(),
            memories = v[11].toInt(),
            milestones = v[12],
            mood = Unit(v[13].toInt()),
            stress = Unit(v[14].toInt()),
            isolation = Unit(v[15].toInt()),
        )
    }

    fun money(person: Long): Money {
        val v = nativeMoney(handle, person) ?: throw LifeException(-3, "no such person")
        return Money(v[0], v[1], v[2], v[3], v[4], v[5].toInt(), v[6].toInt())
    }

    fun work(person: Long): Work {
        val v = nativeWork(handle, person) ?: throw LifeException(-3, "no such person")
        return Work(v[0].toInt(), v[1], v[2].toInt(), v[3].toInt(), Unit(v[4].toInt()), v[5] != 0L)
    }

    fun hardship(person: Long): Hardship {
        val v = nativeHardship(handle, person) ?: throw LifeException(-3, "no such person")
        val count = v[4].toInt()
        val exits = IntArray(count) { v[5 + it].toInt() }
        return Hardship(v[0].toInt(), v[1].toInt(), v[2].toInt(), v[3].toInt(), exits)
    }

    fun papers(person: Long): Papers {
        val v = nativePapers(handle, person) ?: throw LifeException(-3, "no such person")
        return Papers(
            status = v[0].toInt(),
            origin = v[1].toInt(),
            sponsor = v[2].toInt(),
            proceedings = v[3].toInt(),
            reliefUsed = v[4].toInt(),
            afterLeaving = v[5].toInt(),
            mayWork = v[6] != 0L,
            tiedToOneEmployer = v[7] != 0L,
            worksWithoutPermission = v[8] != 0L,
            permanent = v[9] != 0L,
            precarious = v[10] != 0L,
            departed = v[11] != 0L,
            arrived = v[12] != 0L,
            credentialUnrecognised = v[13] != 0L,
            barYears = v[14].toInt(),
            hoursCap = v[15].toInt(),
            monthsPresent = v[16].toInt(),
            queueMonthsRemaining = v[17],
            expiresMinute = v[18],
            renewalCostCents = v[19],
            feesPaidCents = v[20],
            naturalisationEligible = v[21] != 0L,
            naturalisationReason = v[22].toInt(),
        )
    }

    fun relief(person: Long): Relief {
        val v = nativeRelief(handle, person) ?: throw LifeException(-3, "no such person")
        val count = v[0].toInt()
        return Relief(
            available = IntArray(count) { v[3 + it * 3].toInt() },
            costCents = LongArray(count) { v[4 + it * 3] },
            oddsBps = IntArray(count) { v[5 + it * 3].toInt() },
            represented = v[1] != 0L,
            yearsPresent = v[2].toInt(),
        )
    }

    /** Leaving, either way. Voluntary avoids the longest bar on returning. */
    fun depart(person: Long, voluntary: Boolean) = nativeDepart(handle, person, voluntary)

    fun lifeMap(person: Long, limit: Int = 32): List<Route> {
        val v = nativeLifeMap(handle, person, limit)
        val count = v.size / 6
        return (0 until count).map {
            Route(v[it * 6].toInt(), v[it * 6 + 1].toInt(), v[it * 6 + 2], v[it * 6 + 3], v[it * 6 + 4].toInt(), v[it * 6 + 5].toInt())
        }
    }

    fun topics(speaker: Long, listener: Long, placeKind: Int = 0, limit: Int = 8): List<Topic> {
        val v = nativeTopics(handle, speaker, listener, placeKind, limit)
        val count = v.size / 3
        return (0 until count).map { Topic(Unit(v[it * 3].toInt()), v[it * 3 + 1].toInt(), v[it * 3 + 2].toInt()) }
    }

    /** The save, as bytes. The host owns the file: the engine does no file IO. */
    fun snapshot(): ByteArray = nativeSnapshot(handle)

    /** A stable digest of the whole state, which two worlds that agree agree on. */
    fun hash(): Long = nativeHash(handle)

    // The JNI layer carries no logic and knows no Kotlin type. Every one of
    // these is a direct call into the C ABI that hands back primitives, with
    // the status turned into a null or an exception at this boundary only.
    private external fun nativeDestroy(handle: Long)
    private external fun nativeBeginLife(
        handle: Long,
        region: Int,
        income: Int,
        tenure: Int,
        arrivalStatus: Int,
        arrivalOrigin: Int,
        arrivalSponsor: Int,
        arrivalAgeYears: Int,
        arrivalFearsReturn: Boolean,
        beginsOutside: Boolean,
    ): Long
    private external fun nativeAdvance(handle: Long, minutes: Long): LongArray
    private external fun nativeReportStep(handle: Long, nanoseconds: Long)
    private external fun nativeAlive(handle: Long, person: Long): Boolean
    private external fun nativeNow(handle: Long): Long
    private external fun nativeSetFocus(handle: Long, person: Long)
    private external fun nativeSetDistance(handle: Long, person: Long, distance: Int)
    private external fun nativeSheet(handle: Long, person: Long): LongArray?
    private external fun nativeMoney(handle: Long, person: Long): LongArray?
    private external fun nativeWork(handle: Long, person: Long): LongArray?
    private external fun nativeHardship(handle: Long, person: Long): LongArray?
    private external fun nativePapers(handle: Long, person: Long): LongArray?
    private external fun nativeRelief(handle: Long, person: Long): LongArray?
    private external fun nativeDepart(handle: Long, person: Long, voluntary: Boolean)
    private external fun nativeLifeMap(handle: Long, person: Long, limit: Int): LongArray
    private external fun nativeTopics(handle: Long, speaker: Long, listener: Long, placeKind: Int, limit: Int): LongArray
    private external fun nativeSnapshot(handle: Long): ByteArray
    private external fun nativeHash(handle: Long): Long
}
