import Foundation

// Solo calcoli, senza schermate né sveglie: così si può provare da sola (vedi Prove/).

struct Settings: Codable, Equatable {
    var cycle = 90              // minuti per ciclo
    var latency = 15            // minuti che di solito ci metti ad addormentarti
    var ask = false             // controlli serali con notifica
    var askInterval = 15
    var ringtone = ""
    var uniDays: [Int] = []     // 0 = lunedì
    var uniMinutes = 450

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cycle = try c.decodeIfPresent(Int.self, forKey: .cycle) ?? 90
        latency = try c.decodeIfPresent(Int.self, forKey: .latency) ?? 15
        ask = try c.decodeIfPresent(Bool.self, forKey: .ask) ?? false
        askInterval = try c.decodeIfPresent(Int.self, forKey: .askInterval) ?? 15
        ringtone = try c.decodeIfPresent(String.self, forKey: .ringtone) ?? ""
        uniDays = try c.decodeIfPresent([Int].self, forKey: .uniDays) ?? []
        uniMinutes = try c.decodeIfPresent(Int.self, forKey: .uniMinutes) ?? 450
    }

    func isUni(_ day: Date) -> Bool {
        uniDays.contains((Calendar.current.component(.weekday, from: day) + 5) % 7)
    }
}

/// Scelte valide solo per la prossima notte.
struct Tonight: Codable, Equatable {
    var day: Date               // giorno in cui ti svegli
    var limit: Int? = nil       // -1 = nessun limite, nil = come da regola
    var zero: Bool? = nil
}

enum Planner {
    /// Minuti di sonno che mancano: cicli interi se il totale resta fra 7 e 8 ore.
    static func remaining(slept: Int, cycle: Int) -> Int {
        let whole = (1...6).map { $0 * cycle }.filter { (420...480).contains(slept + $0) }
        return whole.min { abs(slept + $0 - 450) < abs(slept + $1 - 450) } ?? max(20, 450 - slept)
    }

    static func wakeDay(_ now: Date) -> Date {
        let today = Calendar.current.startOfDay(for: now)
        guard Calendar.current.component(.hour, from: now) >= 12 else { return today }
        return Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
    }

    static func next(_ minute: Int, after date: Date) -> Date? {
        Calendar.current.nextDate(after: date, matching: DateComponents(hour: minute / 60, minute: minute % 60),
                                  matchingPolicy: .nextTime)
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

struct Stretch: Codable, Equatable {
    var start: Date
    var end: Date
    var minutes: Int { max(0, Int(end.timeIntervalSince(start) / 60)) }
}

enum Outcome: Equatable {
    case nothing, save, finish
    case replan(notify: Bool)
}

enum ZeroStage: Equatable {
    case confirm, steps
    case wait(Date)
}

struct Session: Codable, Equatable {
    var bed: Date
    var lastAwake: Date                 // ultima volta che eri sicuramente sveglio
    var lag: TimeInterval               // tempo stimato per addormentarti
    var limit: Date?
    var zero: Bool
    var test: Bool
    var alarm: Date
    var slept: [Stretch] = []           // tratti di sonno già chiusi
    var awakeSince: Date? = nil         // sveglio nel mezzo della notte
    var end: Date? = nil
    var confirms = 0
    var checkAt: Date
    var stepsFrom: Date? = nil
    var chain: [Date] = []              // sveglie programmate
    var alarmIDs: [UUID] = []

    init(now: Date, lag: TimeInterval, limit: Date?, zero: Bool, test: Bool) {
        bed = now
        lastAwake = now
        self.lag = lag
        self.limit = limit
        self.zero = zero
        self.test = test
        alarm = now
        checkAt = now
    }

    var asleep: Date { lastAwake.addingTimeInterval(lag) }
    var closedMinutes: Int { slept.reduce(0) { $0 + $1.minutes } }
    func sleptMinutes(until date: Date) -> Int {
        closedMinutes + max(0, Int(date.timeIntervalSince(asleep) / 60))
    }

    /// Fino a mezz'ora dopo l'addormentamento stimato considero che non dormissi ancora.
    func isFallingAsleep(_ now: Date) -> Bool { test || now < asleep.addingTimeInterval(1800) }

    mutating func plan(now: Date, cycle: Int) {
        let sleep = test ? 55 : TimeInterval(Planner.remaining(slept: closedMinutes, cycle: cycle) * 60)
        var target = asleep.addingTimeInterval(sleep)
        if let limit, limit > now { target = min(target, limit) }
        alarm = max(target, now.addingTimeInterval(60))
        confirms = 0
        stepsFrom = nil
        checkAt = alarm
        chain = zero ? series(from: alarm) : [alarm]
    }

    private func series(from first: Date) -> [Date] {
        (0..<(test ? 4 : 10)).map { first.addingTimeInterval(Double($0) * (test ? 40 : 300)) }
    }

    // Uso del telefono

    mutating func unlocked(_ now: Date) -> Outcome {
        guard end == nil else { return .nothing }
        if now >= alarm { return zero ? .nothing : .finish }
        if awakeSince != nil { return .nothing }
        if isFallingAsleep(now) { return stillAwake(now) }
        awakeSince = now
        return .save
    }

    mutating func locked(_ now: Date) -> Outcome {
        guard end == nil, now < alarm else { return .nothing }
        if awakeSince != nil { return backToBed(now, auto: true) }
        return isFallingAsleep(now) ? stillAwake(now) : .nothing
    }

    mutating func stillAwake(_ now: Date) -> Outcome {
        guard end == nil, now < alarm, now.timeIntervalSince(lastAwake) > (test ? 3 : 30) else { return .nothing }
        lastAwake = now
        return .replan(notify: false)
    }

    mutating func backToBed(_ now: Date, auto: Bool) -> Outcome {
        guard end == nil, now < alarm, let woke = awakeSince else { return .nothing }
        awakeSince = nil
        if now.timeIntervalSince(woke) <= 300 { return .save }              // solo un'occhiata all'ora
        if auto && sleptMinutes(until: woke) >= 420 { return .save }        // hai già dormito abbastanza
        if woke > asleep { slept.append(Stretch(start: asleep, end: woke)) }
        lastAwake = now
        return .replan(notify: auto)
    }

    mutating func finish(_ now: Date) {
        guard end == nil else { return }
        // Se riapri l'app molte ore dopo, vale l'ora della sveglia.
        let stop = awakeSince ?? (now > alarm.addingTimeInterval(7200) ? alarm : now)
        if stop > asleep { slept.append(Stretch(start: asleep, end: stop)) }
        awakeSince = nil
        end = stop
    }

    // Zero scuse

    func stage(_ now: Date) -> ZeroStage {
        if let first = chain.first, now >= first { return .confirm }
        if stepsFrom != nil { return .steps }
        return now >= checkAt ? .confirm : .wait(checkAt)
    }

    /// Una conferma vale solo se arriva prima che la sveglia risuoni, altrimenti si ricomincia.
    mutating func confirm(_ now: Date) -> Bool {
        guard zero, end == nil, now >= alarm, stage(now) == .confirm else { return false }
        if let first = chain.first, now >= first { confirms = 0 }
        stepsFrom = nil
        confirms += 1
        if confirms >= 2 {
            stepsFrom = now
            checkAt = now
            chain = series(from: now.addingTimeInterval(test ? 60 : 240))
        } else {
            checkAt = now.addingTimeInterval(test ? 20 : 300)
            chain = series(from: now.addingTimeInterval(test ? 40 : 420))
        }
        return true
    }

    /// Notifiche di conferma: 2 minuti prima di ogni sveglia che può risuonare.
    func checkDates(_ now: Date) -> [Date] {
        guard zero else { return [] }
        return chain.map { $0.addingTimeInterval(test ? -20 : -120) }.filter { $0 > max(now, alarm) }
    }
}

struct SleepNight: Codable, Identifiable, Equatable {
    var id: Date { bed }
    var bed: Date
    var asleep: Date
    var end: Date
    var rating: Int
    var slept: Int? = nil       // minuti veri, senza i risvegli
    var minutes: Int { slept ?? max(0, Int(end.timeIntervalSince(asleep) / 60)) }
}
