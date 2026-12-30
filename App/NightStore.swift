import SwiftUI
import AlarmKit
import ActivityKit
import AVFoundation
import CoreMotion
import UserNotifications

struct WakeMetadata: AlarmMetadata {}

enum Ringtone: String, CaseIterable, Identifiable {
    case system = "", alba, carillon, campane, decisa
    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: "Di sistema"
        case .alba: "Alba, cresce piano"
        case .carillon: "Carillon"
        case .campane: "Campane"
        case .decisa: "Decisa"
        }
    }
    var sound: AlertConfiguration.AlertSound { self == .system ? .default : .named("\(rawValue).caf") }
}

@MainActor
final class NightStore: ObservableObject {
    static let shared = NightStore()

    @Published var settings: Settings { didSet { save(settings, "settings3") } }
    @Published private(set) var session: Session? { didSet { save(session, "session3") } }
    @Published private(set) var nights: [SleepNight] { didSet { save(nights, "nights") } }
    @Published private var tonight: Tonight? { didSet { save(tonight, "tonight3") } }
    @Published var problem: String?
    @Published var note: String?
    @Published private(set) var previewing: Ringtone?
    private var preview: AVAudioPlayer?
    private var busy = false

    private init() {
        settings = Self.load("settings3") ?? Settings()
        session = Self.load("session3") ?? nil
        nights = Self.load("nights") ?? []
        tonight = Self.load("tonight3") ?? nil
        // Pulisce le sveglie rimaste da una versione precedente.
        if session == nil { cancel(((try? AlarmManager.shared.alarms) ?? []).map(\.id)) }
    }

    // Prossima notte

    private func choice(_ now: Date) -> Tonight {
        let day = Planner.wakeDay(now)
        if let tonight, tonight.day == day { return tonight }
        return Tonight(day: day)
    }

    func limitMinute(_ now: Date) -> Int? {
        let c = choice(now)
        if let limit = c.limit { return limit < 0 ? nil : limit }
        return settings.isUni(c.day) ? settings.uniMinutes : nil
    }

    func zeroTonight(_ now: Date) -> Bool {
        let c = choice(now)
        return c.zero ?? settings.isUni(c.day)
    }

    func setLimit(_ minute: Int?) {
        var c = choice(Date())
        c.limit = minute ?? -1
        tonight = c
    }

    func setZero(_ on: Bool) {
        var c = choice(Date())
        c.zero = on
        tonight = c
    }

    /// Inizio del sonno e sveglia se vai a letto adesso.
    func forecast(_ now: Date) -> (asleep: Date, alarm: Date) {
        var s = Session(now: now, lag: lag, limit: limitDate(now), zero: false, test: false)
        s.plan(now: now, cycle: settings.cycle)
        return (s.asleep, s.alarm)
    }

    private var lag: TimeInterval { settings.ask ? TimeInterval(settings.askInterval * 30) : TimeInterval(settings.latency * 60) }
    private func limitDate(_ now: Date) -> Date? { limitMinute(now).flatMap { Planner.next($0, after: now) } }

    // Notte

    func goToBed(test: Bool = false) async {
        await lock()
        defer { busy = false }
        guard session == nil else { return }
        problem = nil
        note = nil
        stopPreview()
        let zero = zeroTonight(Date())
        guard await askPermissions(steps: zero) else { return }
        let now = Date()
        let s = Session(now: now, lag: test ? 5 : lag, limit: test ? nil : limitDate(now), zero: zero, test: test)
        await plan(s, now: now)
    }

    func phoneUnlocked() async { await update { $0.unlocked($1) } }
    func phoneLocked() async { await update { $0.locked($1) } }
    func phoneMoved() async { await update { $0.isFallingAsleep($1) ? $0.stillAwake($1) : .nothing } }

    /// Risposta al controllo serale: una risposta tardiva non sposta la sveglia.
    func answerAwake() async {
        await update { s, now in
            now < s.asleep.addingTimeInterval(s.lag + 600) ? s.stillAwake(now) : .nothing
        }
    }

    func backToBed() async {
        let before = session?.alarm
        await update { $0.backToBed($1, auto: false) }
        if let s = session, s.alarm == before { note = "Sveglia invariata" }
    }

    func getUp() async {
        await update { _, _ in .finish }
    }

    private func update(_ change: (inout Session, Date) -> Outcome) async {
        await lock()
        defer { busy = false }
        guard var s = session, s.end == nil else { return }
        let now = Date()
        switch change(&s, now) {
        case .nothing: break
        case .save: session = s
        case .finish: close(s, now: now)
        case .replan(let quiet):
            note = nil
            let from = s.alarm
            await plan(s, now: now)
            if quiet, let new = session?.alarm, new != from {
                await notify("spostata", title: "Sveglia alle \(clock(new))", body: "Ho calcolato le ore che ti mancano.",
                             at: now.addingTimeInterval(1), category: "SPOSTATA", silent: true)
            }
        }
    }

    private func plan(_ old: Session, now: Date) async {
        var s = old
        s.plan(now: now, cycle: settings.cycle)
        guard await schedule(&s, replacing: old.alarmIDs, title: "Buongiorno") else {
            if session != nil {
                await notify("errore", title: "Sveglia non spostata", body: "Resta alle \(clock(old.alarm)).",
                             at: now.addingTimeInterval(1))
            }
            return
        }
        session = s
        PhoneSensor.shared.start()
        clearNotifications()
        if settings.ask || s.test {
            await notify("controllo", title: "Sei ancora sveglio?", body: "Se stai dormendo non fare niente.",
                         at: now.addingTimeInterval(s.lag * 2), category: "CONTROLLO", sound: "controllo.wav")
        }
        await scheduleChecks(s, now: now)
    }

    /// Imposta la prima sveglia nuova, toglie le vecchie e poi aggiunge le altre: non resti mai senza.
    private func schedule(_ s: inout Session, replacing old: [UUID], title: LocalizedStringResource) async -> Bool {
        guard let first = s.chain.first else { return false }
        let tone = s.zero ? (Ringtone(rawValue: settings.ringtone) ?? .system) : .system
        do {
            var ids = [try await setAlarm(first, title: title, sound: tone.sound)]
            cancel(old)
            for date in s.chain.dropFirst() {
                guard let id = try? await setAlarm(date, title: "Zero scuse: alzati", sound: .default) else { break }
                ids.append(id)
            }
            s.alarmIDs = ids
            return true
        } catch {
            problem = "Non sono riuscito a impostare la sveglia. Usa quella dell'app Orologio."
            return false
        }
    }

    private func scheduleChecks(_ s: Session, now: Date) async {
        for (i, date) in s.checkDates(now).enumerated() {
            await notify("zero\(i)", title: "Sei sveglio?", body: "Rispondi, o la sveglia riparte.", at: date, category: "ZERO")
        }
    }

    // Zero scuse

    func confirm() async {
        await lock()
        defer { busy = false }
        guard var s = session else { return }
        let now = Date()
        let old = s.alarmIDs
        guard s.confirm(now) else { return }
        guard await schedule(&s, replacing: old, title: "Zero scuse: alzati") else { return }
        session = s
        clearNotifications()
        if s.stepsFrom != nil {
            await notify("passi", title: "Adesso alzati", body: "Apri Morfeo e fai 10 passi.", at: now.addingTimeInterval(1))
        }
        await scheduleChecks(s, now: now)
    }

    // Mattina

    private func close(_ old: Session, now: Date) {
        var s = old
        s.finish(now)
        cancel(s.alarmIDs)
        s.alarmIDs = []
        clearNotifications()
        PhoneSensor.shared.stop()
        session = s
        tonight = nil
    }

    /// latency: quanto ci hai messo davvero ad addormentarti, se lo sai.
    func rate(_ rating: Int, latency: Int?) {
        guard let s = session, let end = s.end else { return }
        if !s.test, let first = s.slept.first {
            var start = first.start
            var minutes = s.closedMinutes
            if let latency, !settings.ask {
                settings.latency = min(45, max(5, Int((Double(settings.latency) * 0.7 + Double(latency) * 0.3).rounded())))
                let real = min(first.end, first.start.addingTimeInterval(TimeInterval(latency * 60) - s.lag))
                minutes += Int(first.start.timeIntervalSince(real) / 60)
                start = real
            }
            nights.insert(SleepNight(bed: s.bed, asleep: start, end: end, rating: rating, slept: max(0, minutes)), at: 0)
        }
        session = nil
    }

    func abort() {
        cancel(session?.alarmIDs ?? [])
        clearNotifications()
        PhoneSensor.shared.stop()
        session = nil
    }

    func delete(_ night: SleepNight) { nights.removeAll { $0.id == night.id } }

    /// Serve restare attivi fino a tre ore dopo la sveglia, non di più.
    var needsSensor: Bool {
        guard let s = session, s.end == nil else { return false }
        return Date() < s.alarm.addingTimeInterval(10800)
    }

    func resumeSensor() { if needsSensor { PhoneSensor.shared.start() } }

    // Suonerie

    func togglePreview(_ tone: Ringtone) {
        let again = previewing == tone
        stopPreview()
        guard !again, let url = Bundle.main.url(forResource: tone.rawValue, withExtension: "caf") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        preview = try? AVAudioPlayer(contentsOf: url)
        if preview?.play() == true { previewing = tone }
    }

    func stopPreview() {
        preview?.stop()
        preview = nil
        previewing = nil
    }

    // Sistema

    private func lock() async {
        while busy { try? await Task.sleep(for: .milliseconds(50)) }
        busy = true
    }

    private func askPermissions(steps: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let notifications = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        let alarms = (try? await AlarmManager.shared.requestAuthorization()) == .authorized
        if steps { StepCounter.askPermission() }
        if !notifications || !alarms {
            problem = "Servono sia le notifiche sia le sveglie. Attivale in Impostazioni > App > Morfeo."
        }
        return notifications && alarms
    }

    private func setAlarm(_ date: Date, title: LocalizedStringResource,
                          sound: AlertConfiguration.AlertSound) async throws -> UUID {
        let id = UUID()
        let attributes = AlarmAttributes<WakeMetadata>(
            presentation: AlarmPresentation(alert: AlarmPresentation.Alert(title: title)),
            metadata: WakeMetadata(),
            tintColor: Look.accent
        )
        let configuration = AlarmManager.AlarmConfiguration<WakeMetadata>(
            schedule: .fixed(date),
            attributes: attributes,
            sound: sound
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
        return id
    }

    private func cancel(_ ids: [UUID]) {
        for id in ids { try? AlarmManager.shared.cancel(id: id) }
    }

    private func notify(_ id: String, title: String, body: String, at date: Date, category: String? = nil,
                        sound: String? = nil, silent: Bool = false) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if silent {
            content.interruptionLevel = .passive
        } else if let sound {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(sound))
        } else {
            content.sound = .default
        }
        if let category { content.categoryIdentifier = category }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) }
        catch { problem = "Non sono riuscito a programmare una notifica." }
    }

    private func clearNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    #if targetEnvironment(simulator)
    /// Stati finti per controllare le schermate nel simulatore.
    func demo(_ name: String) {
        let now = Date()
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        settings.uniDays = [0, 2]
        print("schermata \(name)")
        var s = Session(now: ago(["zero", "sveglia", "conferma", "mattina"].contains(name) ? 480 : name == "notte" ? 0.2 : 280), lag: 900, limit: nil, zero: name == "zero" || name == "conferma", test: false)
        s.plan(now: s.bed, cycle: 90)
        switch name {
        case "notte", "sveglia", "conferma": session = s
        case "risveglio": s.awakeSince = ago(25); session = s
        case "zero":
            _ = s.confirm(ago(8)); _ = s.confirm(ago(2)); session = s
        case "mattina": s.finish(now); session = s
        default:
            session = nil
            nights = (0..<9).map { i in
                let start = Calendar.current.startOfDay(for: ago(Double(i) * 1440)).addingTimeInterval(Double([-20, 25, -35, 70, 50, -5, 10, 0, 5][i]) * 60)
                let m = [450, 445, 455, 480, 465, 450, 433, 500, 450][i]
                return SleepNight(bed: start.addingTimeInterval(-900), asleep: start, end: start.addingTimeInterval(Double(m) * 60), rating: i % 5, slept: m)
            }
        }
    }
    #endif
}

/// Conta i passi per spegnere Zero scuse.
@MainActor
final class StepCounter: ObservableObject {
    @Published private(set) var steps = 0
    private let pedometer = CMPedometer()
    private static let permission = CMPedometer()

    static func askPermission() {
        guard CMPedometer.isStepCountingAvailable() else { return }
        permission.queryPedometerData(from: Date().addingTimeInterval(-60), to: Date()) { _, _ in }
    }

    func start(from date: Date) {
        steps = 0
        guard CMPedometer.isStepCountingAvailable() else { return }
        pedometer.startUpdates(from: date) { data, _ in
            let count = data?.numberOfSteps.intValue ?? 0
            Task { @MainActor [weak self] in self?.steps = count }
        }
    }

    func stop() { pedometer.stopUpdates() }
}
