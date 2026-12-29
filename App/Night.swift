import SwiftUI
import AlarmKit
import ActivityKit
import AVFoundation
import UserNotifications

// Dati

struct Settings: Codable, Equatable {
    var interval = 15          // minuti fra un controllo e l'altro
    var cycle = 90             // minuti per ciclo
    var capOn = false          // sveglia comunque entro un orario
    var capMinutes = 8 * 60
    var recheck = true         // seconda sveglia se non confermi
    // Facoltativi: così le impostazioni già salvate restano leggibili.
    var ringtone: String? = nil
    var sense: Bool? = nil

    var tone: Ringtone { Ringtone(rawValue: ringtone ?? "") ?? .system }
    var senses: Bool { sense ?? true }
    /// Una suoneria personalizzata può suonare una volta sola: la seconda sveglia arriva prima.
    var recheckMinutes: Int { tone == .system ? 5 : 2 }

    /// Ultimo ciclo intero che finisce fra 7 e 8 ore, altrimenti 7 ore e mezza.
    var goalMinutes: Int {
        let whole = (480 / cycle) * cycle
        return whole >= 420 ? whole : 450
    }

    func cap(after date: Date) -> Date? {
        guard capOn else { return nil }
        let parts = DateComponents(hour: capMinutes / 60, minute: capMinutes % 60)
        return Calendar.current.nextDate(after: date, matching: parts, matchingPolicy: .nextTime)
    }
}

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

struct Session: Codable, Equatable {
    var bed: Date
    var awake: Date            // ultima volta che eri sicuramente sveglio
    var next: Date             // prossimo controllo
    var alarm: Date
    var alarmIDs: [UUID] = []
    var end: Date? = nil
    var test = false
    var sensed: Date? = nil    // ultima volta che ti ho visto usare il telefono

    /// Stima: a metà fra l'ultima conferma e il controllo senza risposta.
    var asleep: Date { awake.addingTimeInterval(next.timeIntervalSince(awake) / 2) }
    var answerLimit: Date { next.addingTimeInterval(test ? 30 : 600) }
}

struct SleepNight: Codable, Identifiable, Equatable {
    var id: Date { bed }
    var bed: Date
    var asleep: Date
    var end: Date
    var rating: Int
    var minutes: Int { max(0, Int(end.timeIntervalSince(asleep) / 60)) }
}

struct WakeMetadata: AlarmMetadata {}

// Logica

@MainActor
final class NightStore: ObservableObject {
    static let shared = NightStore()

    @Published var settings: Settings { didSet { save(settings, "settings") } }
    @Published private(set) var session: Session? { didSet { save(session, "session") } }
    @Published private(set) var nights: [SleepNight] { didSet { save(nights, "nights") } }
    @Published var problem: String?
    @Published private(set) var previewing = false
    private var preview: AVAudioPlayer?
    private var busy = false

    private init() {
        settings = Self.load("settings") ?? Settings()
        session = Self.load("session") ?? nil
        nights = Self.load("nights") ?? []
    }

    func goToBed(test: Bool = false) async {
        guard !busy, session == nil else { return }
        problem = nil
        stopPreview()
        guard await askPermissions() else { return }
        let now = Date()
        await plan(Session(bed: now, awake: now, next: now, alarm: now, test: test), awakeAt: now)
    }

    /// Risposta alla notifica. Una risposta tardiva non sposta la sveglia.
    func answerAwake() async {
        guard let s = session, s.end == nil else { return }
        let now = Date()
        guard now < s.answerLimit, now < s.alarm else { return }
        await plan(s, awakeAt: now)
    }

    /// Correzione fatta a mano dentro l'app.
    func wasNotAsleep() async {
        guard let s = session, s.end == nil, Date() < s.alarm else { return }
        await plan(s, awakeAt: Date())
    }

    /// Fino a 90 minuti dopo l'addormentamento stimato. Più tardi non sposto niente:
    /// guardare l'ora alle 4 non deve allungare la notte.
    var isFallingAsleep: Bool {
        guard let s = session, s.end == nil else { return false }
        return Date() < min(s.alarm, s.asleep.addingTimeInterval(5400))
    }

    /// Il telefono è stato preso in mano, sbloccato o l'app è stata aperta.
    func sensedAwake() async {
        guard settings.senses, isFallingAsleep, let s = session else { return }
        let now = Date()
        guard now.timeIntervalSince(s.awake) > (s.test ? 5 : 30) else { return }
        var seen = s
        seen.sensed = now
        await plan(seen, awakeAt: now)
    }

    func resumeSensor() {
        if settings.senses, isFallingAsleep { PhoneSensor.shared.start() }
    }

    private func plan(_ old: Session, awakeAt now: Date) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }

        var s = old
        let step: TimeInterval = s.test ? 10 : TimeInterval(settings.interval * 60)
        let sleep: TimeInterval = s.test ? 55 : TimeInterval(settings.goalMinutes * 60)
        s.awake = now
        s.next = now.addingTimeInterval(step)
        var target = s.asleep.addingTimeInterval(sleep)
        if !s.test, let cap = settings.cap(after: s.bed) { target = min(target, cap) }
        s.alarm = max(target, now.addingTimeInterval(60))

        // Prima imposto la nuova sveglia, solo dopo tolgo la vecchia.
        var new: [UUID] = []
        do {
            new.append(try await setAlarm(s.alarm, title: "Buongiorno", sound: settings.tone.sound))
            if settings.recheck && !s.test {
                new.append(try await setAlarm(s.alarm.addingTimeInterval(TimeInterval(settings.recheckMinutes * 60)),
                                              title: "Sei in piedi?", sound: .default))
            }
        } catch {
            cancel(new)
            problem = "Non sono riuscito a impostare la sveglia. Usa quella dell'app Orologio."
            if old.alarmIDs.isEmpty { return }
            let time = old.alarm.formatted(date: .omitted, time: .shortened)
            await notify("errore", title: "Sveglia non spostata", body: "Resta alle \(time).", after: 1, category: nil)
            return
        }
        cancel(old.alarmIDs)
        s.alarmIDs = new
        session = s
        resumeSensor()

        clearNotifications()
        await notify("controllo", title: "Sei ancora sveglio?", body: "Se stai dormendo non fare niente.",
                     after: step, category: "CONTROLLO", soft: true)
        await notify("mattina", title: "Sei in piedi?", body: "Conferma e dimmi come ti senti.",
                     after: s.alarm.timeIntervalSince(Date()) + 60, category: "MATTINA")
    }

    func getUp() {
        guard var s = session, s.end == nil else { return }
        let now = Date()
        // Se riapri l'app molte ore dopo, vale l'ora della sveglia.
        s.end = now > s.alarm.addingTimeInterval(7200) ? s.alarm : now
        cancel(s.alarmIDs)
        s.alarmIDs = []
        clearNotifications()
        PhoneSensor.shared.stop()
        session = s
    }

    func rate(_ rating: Int) {
        guard let s = session, let end = s.end else { return }
        if !s.test {
            nights.insert(SleepNight(bed: s.bed, asleep: min(s.asleep, end), end: end, rating: rating), at: 0)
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

    func togglePreview() {
        if previewing { stopPreview(); return }
        guard let url = Bundle.main.url(forResource: settings.tone.rawValue, withExtension: "caf") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        preview = try? AVAudioPlayer(contentsOf: url)
        previewing = preview?.play() ?? false
    }

    func stopPreview() {
        preview?.stop()
        preview = nil
        previewing = false
    }

    // Sistema

    private func askPermissions() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let notifications = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        let alarms = (try? await AlarmManager.shared.requestAuthorization()) == .authorized
        if !notifications || !alarms {
            problem = "Servono sia le notifiche sia le sveglie. Attivale in Impostazioni > App > Sotto le coperte."
        }
        return notifications && alarms
    }

    private func setAlarm(_ date: Date, title: LocalizedStringResource,
                          sound: AlertConfiguration.AlertSound) async throws -> UUID {
        let id = UUID()
        let alert = AlarmPresentation.Alert(title: title)
        let attributes = AlarmAttributes<WakeMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: WakeMetadata(),
            tintColor: .orange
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

    private func notify(_ id: String, title: String, body: String, after seconds: TimeInterval,
                        category: String?, soft: Bool = false) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = soft ? UNNotificationSound(named: UNNotificationSoundName("controllo.wav")) : .default
        if let category { content.categoryIdentifier = category }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        do { try await UNUserNotificationCenter.current().add(request) }
        catch { problem = "Non sono riuscito a programmare una notifica." }
    }

    private func clearNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["controllo", "mattina"])
        center.removeDeliveredNotifications(withIdentifiers: ["controllo", "mattina", "errore"])
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
