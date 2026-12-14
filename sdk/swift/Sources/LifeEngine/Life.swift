import CLife

/// The Life Engine, as Swift sees it. A thin wrapper over the C ABI: it owns
/// the handle, turns a status into an error, and names the values. Nothing here
/// decides anything; every rule is in the engine.
public enum LifeError: Error {
    case invalid, outOfMemory, notFound, notPermitted, full, again, unsupported
    case abiMismatch(found: UInt32, expected: UInt32)

    static func from(_ status: life_status) -> LifeError? {
        switch status {
        case LIFE_OK: return nil
        case LIFE_OUT_OF_MEMORY: return .outOfMemory
        case LIFE_NOT_FOUND: return .notFound
        case LIFE_NOT_PERMITTED: return .notPermitted
        case LIFE_FULL: return .full
        case LIFE_AGAIN: return .again
        case LIFE_UNSUPPORTED: return .unsupported
        default: return .invalid
        }
    }
}

/// Q16.16 in the unit interval, as the engine holds it.
public struct Unit {
    public let raw: Int32
    public init(_ raw: Int32) { self.raw = raw }
    /// Only for display. Nothing in the engine branches on a float.
    public var fraction: Double { Double(raw) / 65536.0 }
    public var percent: Int { Int((Double(raw) / 65536.0 * 100).rounded()) }
}

public typealias Person = life_person

public final class World {
    private var handle: OpaquePointer?

    /// The first thing a host does, as the header says: check the major and
    /// fail closed on a mismatch.
    public static func checkABI() throws {
        let version = life_abi_version()
        guard version >> 16 == LIFE_ABI_MAJOR else {
            throw LifeError.abiMismatch(found: version >> 16, expected: LIFE_ABI_MAJOR)
        }
    }

    public init(seed: UInt64, people: UInt32 = 4096) throws {
        try World.checkABI()
        var desc = life_world_desc()
        desc.seed = seed
        desc.people = people
        // An opaque C type imports as a pointer with no nameable pointee, so
        // the handle is an OpaquePointer the whole way through.
        var raw: OpaquePointer?
        if let error = LifeError.from(life_world_create(&desc, &raw)) { throw error }
        self.handle = raw
    }

    deinit {
        if let handle { life_world_destroy(handle) }
    }

    private var raw: OpaquePointer { handle! }

    public func beginLife(
        region: UInt16 = 1,
        householdIncomeCents: UInt32 = 280_000,
        tenure: UInt8 = 1,
        arrival: Arrival? = nil
    ) throws -> Person {
        var desc = life_birth_desc()
        desc.mother = LIFE_NOBODY
        desc.father = LIFE_NOBODY
        desc.region = region
        desc.household_income_cents = householdIncomeCents
        desc.tenure = tenure
        desc.synthesise_parents = 1
        if let arrival {
            desc.begins_outside = 1
            desc.arrival_status = arrival.status
            desc.arrival_origin = arrival.origin
            desc.arrival_sponsor = arrival.sponsor
            desc.arrival_age_years = arrival.ageYears
            desc.arrival_fears_return = arrival.fearsReturn ? 1 : 0
        }
        var person: life_person = 0
        if let error = LifeError.from(life_world_begin_life(raw, &desc, &person)) { throw error }
        return person
    }

    /// Advances by whole in-game minutes. Hand the measured cost back with
    /// `reportStep` so the engine can thin the distance when a step runs long.
    @discardableResult
    public func advance(minutes: UInt64) -> life_tick_report {
        var report = life_tick_report()
        _ = life_world_advance(raw, minutes, &report)
        return report
    }

    public func reportStep(nanoseconds: UInt64) {
        life_world_report_step(raw, nanoseconds)
    }

    public func isAlive(_ person: Person) -> Bool { life_person_alive(raw, person) }

    public func sheet(of person: Person) throws -> life_sheet {
        var sheet = life_sheet()
        if let error = LifeError.from(life_person_sheet(raw, person, &sheet)) { throw error }
        return sheet
    }

    public func money(of person: Person) throws -> life_money {
        var money = life_money()
        if let error = LifeError.from(life_person_money(raw, person, &money)) { throw error }
        return money
    }

    public func work(of person: Person) throws -> life_work {
        var work = life_work()
        if let error = LifeError.from(life_person_work(raw, person, &work)) { throw error }
        return work
    }

    public func education(of person: Person) throws -> life_education {
        var education = life_education()
        if let error = LifeError.from(life_person_education(raw, person, &education)) { throw error }
        return education
    }

    public func health(of person: Person) throws -> life_health {
        var health = life_health()
        if let error = LifeError.from(life_person_health(raw, person, &health)) { throw error }
        return health
    }

    /// Where somebody stands against a hardship, and every way out of it. The
    /// exits are never an empty list.
    public func hardship(of person: Person) throws -> life_hardship {
        var hardship = life_hardship()
        if let error = LifeError.from(life_person_hardship(raw, person, &hardship)) { throw error }
        return hardship
    }

    public func lifeMap(for person: Person, limit: Int = 32) -> [life_route] {
        var routes = [life_route](repeating: life_route(), count: limit)
        let count = routes.withUnsafeMutableBufferPointer { buffer in
            life_world_life_map(raw, person, buffer.baseAddress, UInt32(limit))
        }
        return Array(routes.prefix(Int(count)))
    }

    public func drainEvents(limit: Int = 64) -> (events: [life_event], dropped: UInt32) {
        var events = [life_event](repeating: life_event(), count: limit)
        var dropped: UInt32 = 0
        let count = events.withUnsafeMutableBufferPointer { buffer in
            life_world_drain_events(raw, buffer.baseAddress, UInt32(limit), &dropped)
        }
        return (Array(events.prefix(Int(count))), dropped)
    }

    /// What two people have to talk about, with the line address for each.
    /// The words themselves come from `Label.line`.
    public func topics(speaker: Person, listener: Person, placeKind: UInt8 = 0, limit: Int = 8) -> [life_topic] {
        var topics = [life_topic](repeating: life_topic(), count: limit)
        let count = topics.withUnsafeMutableBufferPointer { buffer in
            life_person_topics(raw, speaker, listener, placeKind, buffer.baseAddress, UInt32(limit))
        }
        return Array(topics.prefix(Int(count)))
    }

    public func family(of person: Person) throws -> life_family {
        var family = life_family()
        if let error = LifeError.from(life_person_family(raw, person, &family)) { throw error }
        return family
    }

    public func placement(of person: Person) throws -> life_placement {
        var placement = life_placement()
        if let error = LifeError.from(life_person_placement(raw, person, &placement)) { throw error }
        return placement
    }

    public func standing(of person: Person) throws -> life_standing {
        var standing = life_standing()
        if let error = LifeError.from(life_person_standing(raw, person, &standing)) { throw error }
        return standing
    }

    public func household(of person: Person) throws -> life_household {
        var view = life_household()
        if let error = LifeError.from(life_person_household(raw, person, &view)) { throw error }
        return view
    }

    public func now() -> UInt64 { life_world_now(raw) }

    public func setFocus(_ person: Person) { life_world_set_focus(raw, person) }

    public func setDistance(_ person: Person, _ distance: UInt8) {
        life_world_set_distance(raw, person, distance)
    }

    /// The save, as bytes. The host owns the file: the engine does no file IO.
    public func snapshot() throws -> [UInt8] {
        var needed = 0
        _ = life_world_snapshot(raw, nil, 0, &needed)
        var bytes = [UInt8](repeating: 0, count: needed)
        var written = 0
        let status = bytes.withUnsafeMutableBufferPointer { buffer in
            life_world_snapshot(raw, buffer.baseAddress, needed, &written)
        }
        if let error = LifeError.from(status) { throw error }
        return Array(bytes.prefix(written))
    }

    /// Who is permitted to be here, on what terms and for how long. For most
    /// of the country this says citizen by birth and is never read again.
    public func papers(of person: Person) throws -> life_papers {
        var papers = life_papers()
        if let error = LifeError.from(life_person_papers(raw, person, &papers)) { throw error }
        return papers
    }

    /// Everything available to somebody facing removal, with what arguing each
    /// one costs. Never empty while anything applies.
    public func relief(for person: Person) throws -> life_relief {
        var relief = life_relief()
        if let error = LifeError.from(life_person_relief(raw, person, &relief)) { throw error }
        return relief
    }

    /// Leaving, either way. Voluntary avoids the longest bar on returning.
    public func depart(_ person: Person, voluntary: Bool) throws {
        if let error = LifeError.from(life_person_depart(raw, person, voluntary ? 1 : 0)) { throw error }
    }

    /// A stable digest of the whole state, which two worlds that agree agree on.
    public func hash() throws -> UInt64 {
        var value: UInt64 = 0
        if let error = LifeError.from(life_world_hash(raw, &value)) { throw error }
        return value
    }
}

/// A life that does not begin in the setting. The person is born abroad and
/// arrives at the age named, which is when their standing here starts
/// mattering.
public struct Arrival {
    public let status: UInt8
    public let origin: UInt8
    public let sponsor: UInt8
    public let ageYears: UInt8
    public let fearsReturn: Bool

    public init(status: UInt8, origin: UInt8 = 0, sponsor: UInt8 = 0, ageYears: UInt8 = 0, fearsReturn: Bool = false) {
        self.status = status
        self.origin = origin
        self.sponsor = sponsor
        self.ageYears = ageYears
        self.fearsReturn = fearsReturn
    }
}

/// The labels, which are static strings the engine owns.
public enum Label {
    public static func stage(_ value: UInt8) -> String { String(cString: life_stage_label(value)) }
    public static func need(_ value: UInt8) -> String { String(cString: life_need_label(value)) }
    public static func trait(_ value: UInt8) -> String { String(cString: life_trait_label(value)) }
    public static func occupation(_ value: UInt16) -> String { String(cString: life_occupation_title(value)) }
    public static func credential(_ value: UInt8) -> String { String(cString: life_credential_label(value)) }
    public static func condition(_ value: UInt8) -> String { String(cString: life_condition_label(value)) }
    public static func hardship(_ value: UInt8) -> String { String(cString: life_hardship_label(value)) }
    public static func hardshipExit(_ value: UInt8) -> String { String(cString: life_exit_label(value)) }
    public static func lifeState(_ value: UInt8) -> String { String(cString: life_life_state_label(value)) }
    public static func kinship(_ value: UInt8) -> String { String(cString: life_kinship_label(value)) }
    public static func givenName(_ value: UInt16) -> String { String(cString: life_given_name(value)) }
    public static func familyName(_ value: UInt16) -> String { String(cString: life_family_name(value)) }
    public static func status(_ value: UInt8) -> String { String(cString: life_status_label(value)) }
    public static func origin(_ value: UInt8) -> String { String(cString: life_origin_label(value)) }
    public static func sponsor(_ value: UInt8) -> String { String(cString: life_sponsor_label(value)) }
    public static func proceedings(_ value: UInt8) -> String { String(cString: life_proceedings_label(value)) }
    public static func relief(_ value: UInt8) -> String { String(cString: life_relief_label(value)) }
    public static func statusLoss(_ value: UInt8) -> String { String(cString: life_status_loss_label(value)) }
    public static func afterLeaving(_ value: UInt8) -> String { String(cString: life_after_leaving_label(value)) }
    public static func topic(_ value: UInt8) -> String { String(cString: life_topic_label(value)) }
    public static func exit(_ value: UInt8) -> String { String(cString: life_exit_label(value)) }

    /// What somebody actually says, which the engine composes itself into the
    /// buffer this hands it.
    public static func line(_ lineId: UInt32) -> String {
        var buffer = [CChar](repeating: 0, count: Int(life_line_max_bytes()))
        let written = buffer.withUnsafeMutableBufferPointer { out in
            life_line_text(lineId, out.baseAddress, UInt32(out.count))
        }
        if written == 0 { return "" }
        return String(cString: buffer)
    }
}
