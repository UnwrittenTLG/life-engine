// A real Kotlin host. Not a unit test: it opens a world, lives a life through
// the JNI layer and reads every view back, so "the Kotlin binding works" is a
// thing that runs rather than a thing that is claimed.
import engine.life.World
import engine.life.Arrival

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        println("  FAIL $what")
        failures++
    }
}

fun main() {
    println("kotlin host")
    check(World.abiVersion() ushr 16 == World.ABI_MAJOR, "the abi major matches")

    World.open(seed = 0x5eedL, people = 256).use { world ->
        val person = world.beginLife(region = 1, householdIncomeCents = 300_000)
        check(person != 0L, "a life begins")
        check(world.isAlive(person), "the person is alive")

        // Thirty years, a day at a time, which is how a host drives it.
        var day = 0
        while (day < 365 * 30 && world.isAlive(person)) {
            world.advance(24L * 60L)
            day++
        }
        val report = world.advance(24L * 60L)
        check(report.minutes > 0, "a tick reports its minutes")

        val sheet = world.sheet(person)
        check(sheet.person == person, "the sheet is the person asked for")
        check(sheet.ageYears >= 29, "the person aged")
        check(World.givenName(sheet.givenName).isNotEmpty(), "the person has a name")
        check(World.stageLabel(sheet.stage).isNotEmpty(), "the stage has a label")
        println("  ${World.givenName(sheet.givenName)} ${World.familyName(sheet.familyName)}, ${sheet.ageYears}")

        val money = world.money(person)
        check(money.creditScore > 0, "there is a credit file")
        val work = world.work(person)
        check(work.occupationId >= 0, "the work view reads")
        if (work.occupationId > 0) {
            check(World.occupationTitle(work.occupationId).isNotEmpty(), "the occupation has a title")
            println("  ${World.occupationTitle(work.occupationId)}, $${work.monthlyWageCents / 100}/mo")
        }

        val hardship = world.hardship(person)
        if (hardship.hardship > 0) {
            check(hardship.hasAWayOut, "a hardship always has a way out")
            check(World.hardshipLabel(hardship.hardship).isNotEmpty(), "the hardship has a label")
        }

        val papers = world.papers(person)
        check(papers.permanent, "somebody born here is permanent")
        check(papers.mayWork, "a citizen may work")
        check(World.statusLabel(papers.status).isNotEmpty(), "the status has a label")
        println("  standing: ${World.statusLabel(papers.status)}")

        val relief = world.relief(person)
        check(relief.available.size == relief.costCents.size, "the relief arrays agree")

        val routes = world.lifeMap(person)
        check(routes.isNotEmpty(), "the life map offers a route")
        check(World.lifeStateLabel(routes[0].destination).isNotEmpty(), "a destination has a label")

        // Somebody who began somewhere else, which is the other half of it.
        val newcomer = world.beginLife(
            region = 1,
            householdIncomeCents = 240_000,
            arrival = Arrival(status = 12, origin = 2, ageYears = 19),
        )
        check(newcomer != 0L, "a life begins elsewhere")
        val theirs = world.papers(newcomer)
        check(!theirs.permanent, "a visa is not permanent")
        check(theirs.departed, "somebody on their way here is not here yet")
        check(theirs.hoursCap == 20, "a student's hours are capped")

        // The words the engine composes for itself.
        val topics = world.topics(person, newcomer)
        for (topic in topics) {
            check(World.topicLabel(topic.topic).isNotEmpty(), "a topic has a label")
            val said = World.lineText(topic.lineId)
            check(said.isEmpty() || said.first().isUpperCase(), "a line is a sentence")
            if (said.isNotEmpty()) println("  \"$said\"")
        }

        val save = world.snapshot()
        check(save.isNotEmpty(), "a snapshot is bytes")
        check(world.hash() != 0L, "the world has a digest")
        println("  save is ${save.size} bytes")
    }


    // The parity walk. A deliberately plain sequence every binding runs the
    // same way: one world, one life, ten years of days, one digest. If the
    // bindings disagree on this, one of them is wrong, and reading the same
    // world through four languages is the only way to find out which.
    World.open(seed = 0xA11CEL, people = 64).use { world ->
        val person = world.beginLife(region = 2, householdIncomeCents = 250_000, tenure = 1)
        var day = 0
        while (day < 3650) {
            world.advance(24L * 60L)
            day++
        }
        check(person != 0L, "the walk began a life")
        println("  digest ${java.lang.Long.toHexString(world.hash())}")
    }

    println("kotlin host: $failures failures")
    if (failures != 0) kotlin.system.exitProcess(1)
}
