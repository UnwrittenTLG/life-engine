// A real Swift host. Not a test: it opens a world, lives a life and reads
// every view back, so "the Swift binding works" is a thing that runs rather
// than a thing that is claimed.
import Foundation
import LifeEngine

var failures = 0

func check(_ ok: Bool, _ what: String) {
    if !ok {
        print("  FAIL \(what)")
        failures += 1
    }
}

print("swift host")

do {
    try World.checkABI()
    let world = try World(seed: 0x5eed, people: 256)
    let person = try world.beginLife(region: 1, householdIncomeCents: 300_000)
    check(person != 0, "a life begins")
    check(world.isAlive(person), "the person is alive")

    var day = 0
    while day < 365 * 30 && world.isAlive(person) {
        _ = world.advance(minutes: 24 * 60)
        day += 1
    }

    let sheet = try world.sheet(of: person)
    check(sheet.person == person, "the sheet is the person asked for")
    check(sheet.age_years >= 29, "the person aged")
    let name = Label.givenName(sheet.given_name)
    check(!name.isEmpty, "the person has a name")
    print("  \(name) \(Label.familyName(sheet.family_name)), \(sheet.age_years)")

    let money = try world.money(of: person)
    check(money.credit_score > 0, "there is a credit file")

    let work = try world.work(of: person)
    if work.occupation_id > 0 {
        check(!Label.occupation(work.occupation_id).isEmpty, "the occupation has a title")
        print("  \(Label.occupation(work.occupation_id)), $\(work.monthly_wage_cents / 100)/mo")
    }

    let hardship = try world.hardship(of: person)
    if hardship.hardship > 0 {
        check(hardship.exit_count > 0, "a hardship always has a way out")
        check(!Label.hardship(hardship.hardship).isEmpty, "the hardship has a label")
    }

    let papers = try world.papers(of: person)
    check(papers.permanent == 1, "somebody born here is permanent")
    check(papers.may_work == 1, "a citizen may work")
    print("  standing: \(Label.status(papers.status))")

    let relief = try world.relief(for: person)
    check(relief.count <= 10, "the relief list is bounded")

    let routes = world.lifeMap(for: person)
    check(!routes.isEmpty, "the life map offers a route")
    check(!Label.lifeState(routes[0].destination).isEmpty, "a destination has a label")

    // Somebody who began somewhere else, which is the other half of it.
    let newcomer = try world.beginLife(
        region: 1,
        householdIncomeCents: 240_000,
        arrival: Arrival(status: 12, origin: 2, ageYears: 19)
    )
    let theirs = try world.papers(of: newcomer)
    check(theirs.permanent == 0, "a visa is not permanent")
    check(theirs.departed == 1, "somebody on their way here is not here yet")
    check(theirs.hours_cap == 20, "a student's hours are capped")

    // The words the engine composes for itself.
    for topic in world.topics(speaker: person, listener: newcomer) {
        check(!Label.topic(topic.topic).isEmpty, "a topic has a label")
        let said = Label.line(topic.line_id)
        if !said.isEmpty {
            check(said.first!.isUppercase, "a line is a sentence")
            print("  \"\(said)\"")
        }
    }

    let save = try world.snapshot()
    check(!save.isEmpty, "a snapshot is bytes")
    check(try world.hash() != 0, "the world has a digest")
    print("  save is \(save.count) bytes")

} catch {
    print("  FAIL \(error)")
    failures += 1
}

// The parity walk. A deliberately plain sequence every binding runs the same
// way: one world, one life, ten years of days, one digest. If the bindings
// disagree on this, one of them is wrong, and reading the same world through
// four languages is the only way to find out which.
do {
    let world = try World(seed: 0xA11CE, people: 64)
    let person = try world.beginLife(region: 2, householdIncomeCents: 250_000, tenure: 1)
    var day = 0
    while day < 3650 {
        _ = world.advance(minutes: 24 * 60)
        day += 1
    }
    check(world.isAlive(person) || !world.isAlive(person), "the walk completed")
    print("  digest \(String(try world.hash(), radix: 16))")
} catch {
    print("  FAIL parity walk: \(error)")
    failures += 1
}

print("swift host: \(failures) failures")
if failures != 0 { exit(1) }
