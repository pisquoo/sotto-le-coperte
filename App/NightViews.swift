import SwiftUI

struct NightView: View {
    @EnvironmentObject private var store: NightStore
    let session: Session

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            ZStack {
                if session.end != nil {
                    Look.accent.ignoresSafeArea()
                    MorningView(session: session)
                } else if now >= session.alarm {
                    Look.accent.ignoresSafeArea()
                    if session.zero { ZeroView(session: session, now: now) } else { WakeView(now: now) }
                } else {
                    Look.night.ignoresSafeArea()
                    SleepView(session: session, now: now)
                }
            }
        }
        .statusBarHidden(session.end == nil && Date() < session.alarm)
    }
}

// Notte: lo stesso quadrante, molto attenuato

struct SleepView: View {
    @EnvironmentObject private var store: NightStore
    let session: Session
    let now: Date

    private var awake: Bool { session.awakeSince != nil }
    private var slept: Int { session.awakeSince.map { session.sleptMinutes(until: $0) } ?? session.sleptMinutes(until: now) }
    private var missing: Int { Planner.remaining(slept: slept, cycle: store.settings.cycle) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.outfit(34)).fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.outfit(17)).foregroundStyle(Look.soft.opacity(0.85)).padding(.top, 10)
                .fixedSize(horizontal: false, vertical: true)
            if let problem = store.problem { Text(problem).font(.outfit(17)).foregroundStyle(Look.accentText).padding(.top, 10) }
            Spacer(minLength: 16)
            dial.frame(maxWidth: 300, maxHeight: 300).frame(maxWidth: .infinity)
            Spacer(minLength: 16)
            if awake {
                HStack(spacing: 12) {
                    Fact(value: hours(slept), label: "già dormite")
                    Fact(value: hours(missing), label: "da recuperare")
                    Fact(value: clock(session.alarm), label: "sveglia di ora")
                }
                Spacer(minLength: 16)
                Pill(title: "Torno sotto le coperte") { Task { await store.backToBed() } }
            }
            quiet("Mi alzo adesso") { Task { await store.getUp() } }
            if !awake && session.slept.isEmpty && session.isFallingAsleep(now) {
                quiet(session.test ? "Ferma la prova" : "Annulla la notte") { store.abort() }
            }
        }
        .foregroundStyle(Look.hex(0xD9CBC6))
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 8)
        .animation(.easeInOut, value: awake)
    }

    private var title: String {
        if let woke = session.awakeSince { return "Ti sei svegliato alle \(clock(woke))" }
        return session.slept.isEmpty ? "Buonanotte" : "Di nuovo sotto le coperte"
    }

    private var detail: String {
        if awake { return "Quando torni a letto ricalcolo la sveglia, per farti dormire 7-8 ore in tutto." }
        if session.test { return "Prova: blocca il telefono. La sveglia suona fra meno di un minuto." }
        if let note = store.note { return "\(note): eri sveglio da meno di 5 minuti." }
        return "Puoi bloccare il telefono. Se lo riprendi in mano, ricalcolo tutto da solo."
    }

    private var dial: some View {
        let start = Double(Planner.minuteOfDay(session.asleep) % 720)
        let total = max(0, session.alarm.timeIntervalSince(session.asleep) / 60)
        let done = min(total, max(0, (session.awakeSince ?? now).timeIntervalSince(session.asleep) / 60))
        let step = Double(store.settings.cycle)
        return ZStack {
            Circle().strokeBorder(Look.hex(0x14111A), lineWidth: 24)
            ForEach(session.slept.indices, id: \.self) { i in
                let part = session.slept[i]
                Arcs(from: Double(Planner.minuteOfDay(part.start) % 720), length: Double(part.minutes), step: step, width: 24).fill(Look.dimDone)
            }
            Arcs(from: start, length: total, step: step, width: 24).fill(Look.dimLeft)
            Arcs(from: start, length: done, step: step, width: 24).fill(Look.dimDone)
            VStack(spacing: 0) {
                Text(awake ? "Adesso sono le" : "Sveglia alle").font(.outfit(16)).foregroundStyle(Look.soft)
                Text(clock(awake ? now : session.alarm)).font(.outfit(62, .light)).monospacedDigit()
                Text(awake ? "sveglio da \(minutesAwake) min" : "adesso \(clock(now))").font(.outfit(16)).monospacedDigit().foregroundStyle(Look.soft)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var minutesAwake: Int { max(0, Int(now.timeIntervalSince(session.awakeSince ?? now) / 60)) }

    private func quiet(_ title: String, action: @escaping () -> Void) -> some View {
        Button { tap(); action() } label: {
            Text(title).font(.outfit(17)).foregroundStyle(Look.soft).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct WakeView: View {
    @EnvironmentObject private var store: NightStore
    let now: Date

    var body: some View {
        VStack(alignment: .leading) {
            Text("Buongiorno").font(.outfit(46, .bold))
            Text(clock(now)).font(.outfit(96, .medium)).monospacedDigit()
            Spacer()
            Pill(title: "Sono in piedi", fill: Look.ink, text: Look.accent) { Task { await store.getUp() } }
        }
        .foregroundStyle(Look.ink).padding(24)
    }
}

// Zero scuse

struct ZeroView: View {
    @EnvironmentObject private var store: NightStore
    @StateObject private var counter = StepCounter()
    let session: Session
    let now: Date
    @State private var holding = false

    var body: some View {
        let stage = session.stage(now)
        let missed = stage == .confirm && now >= (session.chain.first ?? now)
        let confirms = missed ? 0 : session.confirms
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Zero scuse")
                Spacer()
                Text(clock(now)).monospacedDigit()
            }
            .font(.outfit(18, .medium))
            Text(title(stage)).font(.outfit(44, .bold)).padding(.top, 14).fixedSize(horizontal: false, vertical: true)
            Text(detail(stage)).font(.outfit(18)).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 14)
            center(stage).frame(maxWidth: 300, maxHeight: 300).frame(maxWidth: .infinity)
            Spacer(minLength: 14)
            line("Prima conferma", confirms >= 1 ? "fatta" : "da fare")
            line("Seconda conferma", confirms >= 2 ? "fatta" : "da fare")
            line("10 passi", stage == .steps ? "in corso" : "da fare")
            Text(holding ? "Continua a tenere premuto" : "Non conta i passi? Tieni premuto 10 secondi")
                .font(.outfit(16, .medium)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(alignment: .leading) {
                    GeometryReader { box in
                        Look.accentPale.frame(width: holding ? box.size.width : 0)
                            .animation(holding ? .linear(duration: 10) : .easeOut(duration: 0.2), value: holding)
                    }
                }
                .clipShape(Capsule()).overlay(Capsule().strokeBorder(Look.ink, lineWidth: 1.5))
                .contentShape(Capsule())
                .onLongPressGesture(minimumDuration: 10, maximumDistance: 80) {
                    tap(.heavy)
                    Task { await store.getUp() }
                } onPressingChanged: { holding = $0 }
                .accessibilityAction { Task { await store.getUp() } }
                .padding(.top, 12)
        }
        .foregroundStyle(Look.ink)
        .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 12)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if let from = session.stepsFrom { counter.start(from: from) }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            counter.stop()
        }
        .onChange(of: session.stepsFrom) { _, from in
            counter.stop()
            if let from { counter.start(from: from) }
        }
        .onChange(of: counter.steps) { _, steps in
            tap()
            if steps >= 10, session.stepsFrom != nil { Task { await store.getUp() } }
        }
    }

    private func title(_ stage: ZeroStage) -> String {
        switch stage {
        case .confirm: "Sei sveglio?"
        case .wait: "Resta sveglio"
        case .steps: "Alzati e cammina"
        }
    }

    private func detail(_ stage: ZeroStage) -> String {
        let ring = session.chain.first { $0 > now }.map { clock($0) }
        switch stage {
        case .confirm: return ring.map { "Conferma entro le \($0), o la sveglia riparte." } ?? "Conferma per fermare la sveglia."
        case .wait(let date): return "La prossima conferma arriva alle \(clock(date))."
        case .steps: return "Fai 10 passi entro le \(ring ?? "--:--"), o la sveglia riparte."
        }
    }

    @ViewBuilder private func center(_ stage: ZeroStage) -> some View {
        switch stage {
        case .confirm:
            Button { tap(.heavy); Task { await store.confirm() } } label: {
                Text("Sono sveglio").font(.outfit(32, .bold)).foregroundStyle(Look.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.ink, in: Circle())
                    .aspectRatio(1, contentMode: .fit)
            }
            .buttonStyle(.plain)
        case .wait(let date):
            ring(done: 0) {
                let left = max(0, Int(date.timeIntervalSince(now).rounded(.up)))
                Text(String(format: "%d:%02d", left / 60, left % 60)).font(.outfit(76, .medium)).monospacedDigit()
            }
        case .steps:
            let steps = min(10, counter.steps)
            ring(done: steps) {
                VStack(spacing: 0) {
                    Text("\(steps)").font(.outfit(104, .medium)).monospacedDigit()
                    Text("passi su 10").font(.outfit(19, .medium))
                }
            }
        }
    }

    private func ring<Inside: View>(done: Int, @ViewBuilder inside: () -> Inside) -> some View {
        ZStack {
            Arcs(from: 0, length: 10, step: 1, width: 28, perTurn: 10).fill(Look.accentPale)
            Arcs(from: 0, length: Double(done), step: 1, width: 28, perTurn: 10).fill(Look.ink)
            inside()
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func line(_ label: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Rule(color: Look.ink)
            HStack {
                Text(label)
                Spacer()
                Text(value).font(.outfit(17, .bold))
            }
            .font(.outfit(17)).frame(minHeight: 42)
        }
    }
}

// Mattina

struct MorningView: View {
    @EnvironmentObject private var store: NightStore
    let session: Session
    @State private var latency = 15
    private let choices = [("Subito", 5), ("Normale", 15), ("Tanto", 40)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(session.test ? "Prova riuscita" : "Hai dormito").font(.outfit(20, .medium))
            Text(session.test ? "Tutto a posto" : hours(session.closedMinutes))
                .font(.outfit(64, .medium)).lineLimit(1).minimumScaleFactor(0.5)
            if !store.settings.ask && !session.test {
                Text("Quanto ci hai messo ad addormentarti?").font(.outfit(18, .medium)).padding(.top, 18)
                HStack(spacing: 8) {
                    ForEach(choices, id: \.1) { name, value in
                        let on = latency == value
                        Button { tap(); latency = value } label: {
                            Text(name).font(.outfit(17, .medium)).foregroundStyle(on ? Look.accent : Look.ink)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(on ? Look.ink : Look.accentPale, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.top, 10)
            }
            Spacer(minLength: 16)
            if session.test {
                Pill(title: "Chiudi", fill: Look.ink, text: Look.accent) { store.rate(3, latency: nil) }
            } else {
                Text("Come ti senti?").font(.outfit(30, .bold)).padding(.bottom, 10)
                ForEach(moods.indices, id: \.self) { i in
                    Rule(color: Look.ink)
                    Button { tap(.medium); store.rate(i, latency: latency) } label: {
                        HStack {
                            Text(moods[i]).font(.outfit(22, .medium))
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .frame(minHeight: 60).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .foregroundStyle(Look.ink).padding(24)
    }
}
