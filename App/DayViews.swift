import SwiftUI

enum Tab: String, CaseIterable { case stanotte = "Stanotte", diario = "Diario", regola = "Regola" }

struct RootView: View {
    @EnvironmentObject private var store: NightStore
    @Environment(\.scenePhase) private var phase
    @State private var tab = Tab.stanotte

    var body: some View {
        ZStack {
            Look.ground.ignoresSafeArea()
            if let s = store.session {
                NightView(session: s).transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    switch tab {
                    case .stanotte: TonightView()
                    case .diario: DiaryView()
                    case .regola: RulesView()
                    }
                    bar
                }
                .transition(.opacity)
            }
        }
        .foregroundStyle(Look.text)
        .animation(.easeInOut(duration: 0.9), value: store.session == nil)
        .onChange(of: phase, initial: true) {
            guard phase == .active else { return }
            store.resumeSensor()
            Task { await store.phoneUnlocked() }
        }
        #if targetEnvironment(simulator)
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: "-schermata"), args.count > i + 1 else { return }
            store.demo(args[i + 1])
            tab = Tab(rawValue: args[i + 1].capitalized) ?? .stanotte
        }
        #endif
    }

    private var bar: some View {
        VStack(spacing: 0) {
            Rule()
            HStack {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tap(); store.stopPreview(); tab = item } label: {
                        Text(item.rawValue).font(.outfit(17, tab == item ? .bold : .regular))
                            .foregroundStyle(tab == item ? Look.accent : Look.soft)
                            .frame(minWidth: 80, minHeight: 50, alignment: item == .stanotte ? .leading : item == .regola ? .trailing : .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                    if item != .regola { Spacer() }
                }
            }
        }
        .padding(.horizontal, 24)
    }
}

// Stanotte

struct TonightView: View {
    @EnvironmentObject private var store: NightStore

    var body: some View {
        GeometryReader { box in
            TimelineView(.periodic(from: .now, by: 5)) { context in
                let now = context.date
                let limit = store.limitMinute(now)
                let plan = store.forecast(now)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Morfeo").font(.outfit(26, .medium))
                        Spacer()
                        Text(clock(now)).font(.outfit(17)).monospacedDigit().foregroundStyle(Look.soft)
                    }
                    Spacer(minLength: 12)
                    Dial(asleep: plan.asleep, alarm: plan.alarm, limit: limit)
                        .frame(width: min(box.size.width - 48, box.size.height * 0.5))
                        .frame(maxWidth: .infinity)
                    Group {
                        if let problem = store.problem {
                            Text(problem).foregroundStyle(Look.accentText)
                        } else {
                            Text(summary(plan, limit)).foregroundStyle(Look.soft)
                        }
                    }
                    .font(.outfit(16)).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 44).padding(.top, 14)
                    Spacer(minLength: 12)
                    Rule()
                    Button {
                        tap()
                        store.setLimit(limit == nil ? 480 : nil)
                    } label: {
                        HStack {
                            Text("In piedi entro le").font(.outfit(18))
                            Spacer()
                            Text(limit.map { clock($0) } ?? "Nessun limite")
                                .font(.outfit(limit == nil ? 18 : 24, .medium)).monospacedDigit()
                                .foregroundStyle(limit == nil ? Look.soft : Look.text)
                        }
                        .frame(minHeight: 58).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(limit == nil ? "Imposta un limite" : "Toglie il limite")
                    Rule()
                    Switch(title: "Zero scuse",
                           detail: store.zeroTonight(now) ? "2 conferme e 10 passi per spegnerla" : "Suona una volta sola",
                           on: Binding { store.zeroTonight(Date()) } set: { store.setZero($0) })
                }
                .padding(.horizontal, 24).padding(.top, 12)
            }
        }
    }

    private func summary(_ plan: (asleep: Date, alarm: Date), _ limit: Int?) -> String {
        let m = max(0, Int((plan.alarm.timeIntervalSince(plan.asleep) / 60).rounded()))
        let sleep = "Se ti addormenti alle \(clock(plan.asleep)) dormi \(hours(m))."
        return limit == nil ? sleep : sleep + "\nTrascina il punto bianco per il limite."
    }
}

struct Dial: View {
    @EnvironmentObject private var store: NightStore
    let asleep: Date
    let alarm: Date
    let limit: Int?
    @State private var pressing = false

    var body: some View {
        GeometryReader { box in
            let d = min(box.size.width, box.size.height)
            let ring = d * 0.86, width = d * 0.076, core = d * 0.632
            let radius = (ring - width) / 2
            ZStack {
                ForEach(0..<12, id: \.self) { i in
                    Capsule().fill(Look.off).frame(width: 1.5, height: 7)
                        .offset(y: -d / 2 + 4).rotationEffect(.degrees(Double(i) * 30))
                }
                Circle().strokeBorder(Look.track, lineWidth: width).frame(width: ring, height: ring)
                Arcs(from: Double(Planner.minuteOfDay(asleep) % 720), length: max(0, alarm.timeIntervalSince(asleep) / 60),
                     step: Double(store.settings.cycle), width: width)
                    .fill(Look.accent).frame(width: ring, height: ring)
                hold(core, d)
                if let limit { handle(limit, radius: radius, center: d / 2) }
            }
            .frame(width: d, height: d)
            .coordinateSpace(name: "quadrante")
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func hold(_ size: CGFloat, _ d: CGFloat) -> some View {
        ZStack {
            Circle().fill(Look.raised)
            Circle().trim(from: 0, to: pressing ? 1 : 0)
                .stroke(Look.text, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(3)
                .animation(pressing ? .linear(duration: 1) : .easeOut(duration: 0.2), value: pressing)
            VStack(spacing: 2) {
                Text("Sveglia alle").font(.outfit(16)).foregroundStyle(Look.soft)
                Text(clock(alarm)).font(.outfit(d * 0.195, .light)).monospacedDigit()
                Text("Tieni premuto").font(.outfit(16, .medium)).foregroundStyle(Look.accentText).padding(.top, 4)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(pressing ? 0.97 : 1)
        .animation(.easeOut(duration: 0.3), value: pressing)
        .contentShape(Circle())
        .onLongPressGesture(minimumDuration: 1, maximumDistance: 60) {
            tap(.heavy)
            Task { await store.goToBed() }
        } onPressingChanged: { pressing = $0; if $0 { tap() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Vado a letto, sveglia alle \(clock(alarm))")
        .accessibilityAction { Task { await store.goToBed() } }
    }

    private func handle(_ minute: Int, radius: CGFloat, center: CGFloat) -> some View {
        let a = (Double(minute % 720) / 2 - 90) * .pi / 180
        return Circle().fill(Look.text).padding(9)
            .background(Look.ground, in: Circle())
            .overlay(Circle().strokeBorder(Look.text, lineWidth: 2))
            .frame(width: 34, height: 34)
            .frame(width: 56, height: 56).contentShape(Circle())
            .position(x: center + radius * cos(a), y: center + radius * sin(a))
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("quadrante")).onChanged { g in
                var deg = atan2(g.location.y - center, g.location.x - center) * 180 / .pi + 90
                if deg < 0 { deg += 360 }
                let half = Int((deg * 2 / 15).rounded()) * 15 % 720
                // Fra mattina e sera vale l'ora che arriva prima dopo l'addormentamento.
                let start = Planner.minuteOfDay(asleep)
                let new = [half, half + 720].min { ($0 - start + 1440) % 1440 < ($1 - start + 1440) % 1440 } ?? half
                if new != minute { tap(); store.setLimit(new) }
            })
            .accessibilityElement()
            .accessibilityLabel("Orario massimo di sveglia")
            .accessibilityValue(clock(minute))
            .accessibilityAdjustableAction { store.setLimit((minute + ($0 == .increment ? 15 : 1425)) % 1440) }
    }
}

// Diario

let moods = ["Distrutto", "Stanco", "Così così", "Bene", "Riposato"]

struct DiaryView: View {
    @EnvironmentObject private var store: NightStore
    @State private var picked: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Diario").font(.outfit(26, .medium))
                if store.nights.isEmpty {
                    Text("La prima notte comparirà qui domattina.")
                        .font(.outfit(34)).padding(.top, 28)
                    Text("Vedrai quando ti sei addormentato, quanto hai dormito e come stavi al risveglio.")
                        .font(.outfit(17)).foregroundStyle(Look.soft).padding(.top, 10)
                } else {
                    filled
                }
                Text("Se per due o tre settimane dormi molto più di 9 ore, o dormi abbastanza e resti stanco, mostra il diario al medico.")
                    .font(.outfit(15)).foregroundStyle(Look.soft).padding(.vertical, 24)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 12)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private var filled: some View {
        let week = Array(store.nights.prefix(7).reversed())
        let current = store.nights.first { $0.id == picked } ?? store.nights[0]
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(hours(week.map(\.minutes).reduce(0, +) / week.count)).font(.outfit(58, .light)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(week.count == 1 ? "ultima notte" : "di media, ultime \(week.count) notti").font(.outfit(16)).foregroundStyle(Look.soft)
        }
        .padding(.top, 14)
        chart(week, current).frame(height: 300).padding(.top, 20)
        Rule().padding(.top, 16)
        HStack(alignment: .firstTextBaseline) {
            Text(day(current)).font(.outfit(22, .medium))
            Spacer()
            Text(moods[min(max(current.rating, 0), 4)]).font(.outfit(22, .medium)).foregroundStyle(Look.accentText)
        }
        .padding(.top, 16)
        HStack(spacing: 10) {
            Fact(value: hours(current.minutes), label: "dormite")
            Fact(value: clock(current.asleep), label: "addormentato")
            Fact(value: clock(current.end), label: "sveglio")
        }
        .padding(.top, 12)
        Button("Elimina questa notte") { tap(); store.delete(current); picked = nil }
            .font(.outfit(16)).foregroundStyle(Look.soft).frame(minHeight: 48).buttonStyle(.plain)
        ForEach(store.nights.dropFirst(7)) { night in
            Rule()
            Button { tap(); picked = night.id } label: {
                HStack {
                    Text(day(night))
                    Spacer()
                    Text(hours(night.minutes)).monospacedDigit()
                }
                .font(.outfit(17)).foregroundStyle(night.id == current.id ? Look.accentText : Look.text)
                .frame(minHeight: 50).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func day(_ n: SleepNight) -> String {
        n.end.formatted(.dateTime.weekday(.wide).day().month().locale(Locale(identifier: "it_IT"))).capitalizedFirst
    }

    /// Minuti dalle 18:00, così la notte resta tutta intera.
    private func offset(_ d: Date) -> Int { (Planner.minuteOfDay(d) + 360) % 1440 }

    private func chart(_ week: [SleepNight], _ current: SleepNight) -> some View {
        let low = (week.map { offset($0.asleep) }.min() ?? 240) / 120 * 120
        let high = max(low + 480, week.map { offset($0.asleep) + Int($0.end.timeIntervalSince($0.asleep) / 60) }.max() ?? 960)
        let top = ((high - low) + 119) / 120 * 120
        return GeometryReader { box in
            let h = box.size.height - 34
            let y = { (m: Int) in CGFloat(m - low) / CGFloat(top) * h }
            ZStack(alignment: .topLeading) {
                ForEach(Array(stride(from: low, through: low + top, by: 240)), id: \.self) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        Rule()
                        Text(String(format: "%02d", (m / 60 + 18) % 24)).font(.outfit(14)).foregroundStyle(Look.soft)
                    }
                    .offset(y: y(m))
                }
                HStack(spacing: 0) {
                    ForEach(week) { n in
                        let on = n.id == current.id
                        let start = y(offset(n.asleep)), long = CGFloat(n.end.timeIntervalSince(n.asleep) / 60) / CGFloat(top) * h
                        Button { tap(); picked = n.id } label: {
                            ZStack(alignment: .top) {
                                Color.clear
                                Capsule().fill(on ? Look.accent : Look.hex(0x5A3F42)).frame(width: 20, height: max(20, long)).offset(y: start)
                            }
                            .overlay(alignment: .bottom) {
                                Text(String(day(n).prefix(1))).font(.outfit(16, on ? .bold : .regular))
                                    .foregroundStyle(on ? Look.text : Look.soft)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(day(n)), \(hours(n.minutes))")
                    }
                }
                .padding(.leading, 28)
            }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// Regola

struct RulesView: View {
    @EnvironmentObject private var store: NightStore
    private let days = ["Lunedì", "Martedì", "Mercoledì", "Giovedì", "Venerdì", "Sabato", "Domenica"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Regola").font(.outfit(26, .medium))
                title("Giorni di università").padding(.top, 22)
                soft("In quei giorni il limite e Zero scuse si accendono da soli la sera prima.").padding(.bottom, 14)
                HStack(spacing: 5) {
                    ForEach(days.indices, id: \.self) { i in
                        let on = store.settings.uniDays.contains(i)
                        Button {
                            tap()
                            if on { store.settings.uniDays.removeAll { $0 == i } } else { store.settings.uniDays.append(i) }
                        } label: {
                            Text(String(days[i].prefix(1))).font(.outfit(18, .bold)).foregroundStyle(on ? Look.ink : Look.text)
                                .frame(maxWidth: .infinity, minHeight: 52).background(on ? Look.accent : Look.button, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(days[i])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                stepper("In piedi entro le", clock(store.settings.uniMinutes)) {
                    store.settings.uniMinutes = min(720, max(240, store.settings.uniMinutes + $0 * 15))
                }
                Rule().padding(.vertical, 12)

                title("Suoneria di Zero scuse")
                soft("Senza Zero scuse uso sempre quella di sistema: le altre possono suonare una volta sola.").padding(.bottom, 6)
                ForEach(Ringtone.allCases) { tone in row(tone) }
                Rule().padding(.top, 12)

                Switch(title: "Chiedimi se sono sveglio",
                       detail: store.settings.ask ? "Una notifica leggera ogni 15 minuti" : "Lo capisco dall'uso del telefono",
                       on: $store.settings.ask)
                Rule()
                stepper("Durata di un ciclo", "\(store.settings.cycle) min") {
                    store.settings.cycle = min(110, max(80, store.settings.cycle + $0 * 5))
                }
                soft("90 è la media. Se ti svegli intontito per più giorni, cambia di 5 minuti.")
                if !store.settings.ask {
                    stepper("Ti addormenti in", "\(store.settings.latency) min") {
                        store.settings.latency = min(45, max(5, store.settings.latency + $0 * 5))
                    }
                    soft("Si corregge da solo con le tue risposte del mattino.")
                }
                Rule().padding(.vertical, 18)
                Pill(title: "Prova in un minuto", fill: Look.button, text: Look.text, height: 56) {
                    Task { await store.goToBed(test: true) }
                }
                soft("La prova segue l'interruttore Zero scuse di Stanotte.").padding(.top, 10)
                soft("In Impostazioni > Full Immersion > Sonno aggiungi Morfeo alle app consentite, altrimenti le conferme restano mute.")
                    .padding(.top, 10).padding(.bottom, 24)
                if let problem = store.problem { Text(problem).font(.outfit(16)).foregroundStyle(Look.accentText).padding(.bottom, 24) }
            }
            .padding(.horizontal, 24).padding(.top, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func title(_ text: String) -> some View { Text(text).font(.outfit(20, .medium)) }
    private func soft(_ text: String) -> some View {
        Text(text).font(.outfit(15)).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ tone: Ringtone) -> some View {
        let on = store.settings.ringtone == tone.rawValue
        return HStack {
            Button { tap(); store.settings.ringtone = tone.rawValue } label: {
                HStack(spacing: 14) {
                    Circle().strokeBorder(on ? Look.accent : Look.soft, lineWidth: on ? 7 : 2).frame(width: 22, height: 22)
                    Text(tone.name).font(.outfit(18, on ? .medium : .regular)).foregroundStyle(on ? Look.text : Look.soft)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .accessibilityAddTraits(on ? .isSelected : [])
            if tone != .system {
                Button { tap(); store.togglePreview(tone) } label: {
                    Image(systemName: store.previewing == tone ? "stop.fill" : "play.fill").foregroundStyle(Look.accent)
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .accessibilityLabel(store.previewing == tone ? "Ferma" : "Ascolta \(tone.name)")
            }
        }
        .buttonStyle(.plain)
    }

    private func stepper(_ label: String, _ value: String, change: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.outfit(18))
            Spacer()
            ForEach([-1, 1], id: \.self) { way in
                if way == 1 { Text(value).font(.outfit(21, .medium)).monospacedDigit().frame(minWidth: 72) }
                Button { tap(); change(way) } label: {
                    Image(systemName: way == 1 ? "plus" : "minus").frame(width: 44, height: 44).background(Look.button, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(way == 1 ? "Aumenta" : "Riduci") \(label), ora \(value)")
            }
        }
        .frame(minHeight: 66)
    }
}
