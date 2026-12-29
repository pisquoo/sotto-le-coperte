import SwiftUI

enum Tint {
    static let wine = Color(red: 0.13, green: 0.05, blue: 0.08)
    static let deep = Color(red: 0.08, green: 0.03, blue: 0.04)
    static let coral = Color(red: 0.91, green: 0.44, blue: 0.37)
    static let fold = Color(red: 0.98, green: 0.80, blue: 0.72)
    static let pale = Color(red: 0.98, green: 0.89, blue: 0.85)
    static let rose = Color(red: 0.79, green: 0.60, blue: 0.60)
    static let wood = Color(red: 0.42, green: 0.18, blue: 0.21)
    static let line = Color(red: 0.29, green: 0.15, blue: 0.19)
}

let ratings = ["Distrutto", "Stanco", "Così così", "Bene", "Riposato"]

func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
func hours(_ minutes: Int) -> String { "\(minutes / 60)h \(String(format: "%02d", minutes % 60))" }

struct RootView: View {
    @EnvironmentObject private var store: NightStore
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group { if store.session != nil { NightView() } else { DayView() } }
            .onChange(of: phase, initial: true) {
                guard phase == .active else { return }
                store.resumeSensor()
                Task { await store.sensedAwake() }
            }
    }
}

// Giorno

struct DayView: View {
    @EnvironmentObject private var store: NightStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                bed
                settings
                diary
            }
        }
        .foregroundStyle(Tint.pale)
        .background(Tint.wine.ignoresSafeArea())
        .tint(Tint.coral)
    }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text("Sotto le coperte").font(.headline)
                Text(clock(context.date))
                    .font(.system(size: 88, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("Se ti addormenti fra 15 minuti, sveglia alle \(clock(preview(context.date)))")
                    .foregroundStyle(Tint.rose)
                if let problem = store.problem {
                    Text(problem).foregroundStyle(Tint.fold).padding(.top, 8)
                }
            }
        }
        .padding(20)
    }

    private func preview(_ now: Date) -> Date {
        let target = now.addingTimeInterval(TimeInterval((15 + store.settings.goalMinutes) * 60))
        guard let cap = store.settings.cap(after: now) else { return target }
        return min(target, cap)
    }

    private var bed: some View {
        Button { Task { await store.goToBed() } } label: {
            ZStack(alignment: .top) {
                UnevenRoundedRectangle(topLeadingRadius: 40, topTrailingRadius: 40).fill(Tint.wood)
                RoundedRectangle(cornerRadius: 38).fill(Tint.pale)
                    .frame(height: 100).padding(.horizontal, 44).padding(.top, 34)
                Blanket().fill(Tint.fold).padding(.top, 96)
                Blanket().fill(Tint.coral).padding(.top, 128)
                VStack(spacing: 8) {
                    Text("Sono sotto le coperte").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text("Tocca, blocca il telefono e dormi").font(.body.weight(.semibold))
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(Tint.deep)
                .padding(.horizontal, 20).padding(.top, 206)
            }
            .frame(height: 380)
        }
        .buttonStyle(.plain)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Impostazioni").font(.title.bold())
            VStack(alignment: .leading, spacing: 8) {
                Text("Ogni quanto ti chiedo se sei sveglio")
                Picker("Intervallo", selection: $store.settings.interval) {
                    ForEach([10, 15, 20, 30], id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.segmented)
            }
            VStack(alignment: .leading, spacing: 4) {
                Stepper("Un tuo ciclo: \(store.settings.cycle) min", value: $store.settings.cycle, in: 80...110, step: 5)
                Text("Sonno previsto: \(hours(store.settings.goalMinutes)). Se ti svegli intontito per più giorni, cambia di 5 minuti.")
                    .font(.subheadline).foregroundStyle(Tint.rose)
            }
            Toggle("Sveglia comunque entro un orario", isOn: $store.settings.capOn)
            if store.settings.capOn {
                DatePicker("Entro le", selection: capDate, displayedComponents: .hourAndMinute)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Suoneria")
                    Spacer()
                    Picker("Suoneria", selection: tone) {
                        ForEach(Ringtone.allCases) { Text($0.name).tag($0) }
                    }
                }
                if store.settings.tone != .system {
                    Button(store.previewing ? "Ferma" : "Ascolta") { store.togglePreview() }
                        .buttonStyle(.bordered)
                    Text("Può suonare una volta sola, per circa 28 secondi. Tieni attiva la seconda sveglia, che usa il suono di sistema.")
                        .font(.subheadline).foregroundStyle(Tint.rose)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Capisci da solo se uso il telefono", isOn: sense)
                Text("Se lo sblocchi o lo prendi in mano mentre ti stai addormentando, la sveglia si sposta. Consuma un po' di batteria: tienilo in carica.")
                    .font(.subheadline).foregroundStyle(Tint.rose)
            }
            Toggle("Seconda sveglia dopo \(store.settings.recheckMinutes) minuti, se non confermi", isOn: $store.settings.recheck)
            Button("Prova in un minuto") { Task { await store.goToBed(test: true) } }
                .buttonStyle(.bordered).controlSize(.large)
            Text("In Impostazioni > Full immersion > Sonno, aggiungi questa app a quelle consentite, altrimenti i controlli restano muti.")
                .font(.subheadline).foregroundStyle(Tint.rose)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tint.deep)
    }

    private var tone: Binding<Ringtone> {
        Binding { store.settings.tone } set: { store.stopPreview(); store.settings.ringtone = $0.rawValue }
    }

    private var sense: Binding<Bool> {
        Binding { store.settings.senses } set: { store.settings.sense = $0 }
    }

    private var capDate: Binding<Date> {
        Binding {
            Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(store.settings.capMinutes * 60))
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            store.settings.capMinutes = (parts.hour ?? 8) * 60 + (parts.minute ?? 0)
        }
    }

    private var diary: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Le tue notti").font(.title.bold())
            if store.nights.isEmpty {
                Text("Qui compariranno le ore dormite e come ti sei svegliato.").foregroundStyle(Tint.rose)
            } else {
                let week = store.nights.prefix(7)
                Text("In media \(hours(week.map(\.minutes).reduce(0, +) / week.count)) nelle ultime \(week.count)")
                    .font(.title3.weight(.semibold))
            }
            ForEach(store.nights) { NightRow(night: $0) }
            Text("Se per due o tre settimane dormi molto più di 9 ore, o dormi abbastanza e resti stanco, mostra questo diario al medico.")
                .foregroundStyle(Tint.rose)
        }
        .padding(20)
        .padding(.bottom, 30)
    }
}

struct NightRow: View {
    @EnvironmentObject private var store: NightStore
    let night: SleepNight

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(night.end.formatted(.dateTime.weekday().day().month()))
                Spacer()
                Text(hours(night.minutes)).bold()
                Button { store.delete(night) } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                    .accessibilityLabel("Elimina notte")
            }
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(Tint.line)
                    Capsule().fill(Tint.coral).frame(width: box.size.width * min(1, CGFloat(night.minutes) / 720))
                }
            }
            .frame(height: 14)
            Text("\(clock(night.asleep)) - \(clock(night.end)), \(ratings[min(max(night.rating, 0), 4)])")
                .font(.subheadline).foregroundStyle(Tint.rose)
        }
    }
}

struct Blanket: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + 26))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + 14),
                   control1: CGPoint(x: r.width * 0.3, y: r.minY - 14),
                   control2: CGPoint(x: r.width * 0.65, y: r.minY + 44))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// Notte

struct NightView: View {
    @EnvironmentObject private var store: NightStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let s = store.session {
                VStack(alignment: .leading, spacing: 14) {
                    Text(clock(context.date))
                        .font(.system(size: 88, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                    if let problem = store.problem { Text(problem).foregroundStyle(Tint.fold) }
                    content(s, now: context.date)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .foregroundStyle(Tint.rose)
        .background(Color.black.ignoresSafeArea())
    }

    @ViewBuilder
    private func content(_ s: Session, now: Date) -> some View {
        if s.end != nil {
            Text("Come ti senti?").font(.title2)
            ForEach(ratings.indices, id: \.self) { i in
                big(ratings[i], Tint.line, Tint.pale, height: 58) { store.rate(i) }
            }
        } else if now >= s.alarm {
            Text("Buongiorno.").font(.title2)
            Spacer()
            big("Sono in piedi", Tint.coral, Tint.deep, height: 200) { store.getUp() }
        } else {
            Text("Sveglia alle \(clock(s.alarm))").font(.title2)
            if now < s.next {
                Text("Prossimo controllo alle \(clock(s.next)). Puoi bloccare il telefono.")
            } else if now < s.answerLimit {
                Text("Sei ancora sveglio? Se dormi, non fare niente.")
            } else {
                Text("Addormentato verso le \(clock(s.asleep)).")
            }
            if let sensed = s.sensed {
                Text("Alle \(clock(sensed)) hai usato il telefono, quindi ho spostato la sveglia.")
            }
            Spacer()
            if now >= s.next, now < s.asleep.addingTimeInterval(5400) {
                big("Sono ancora sveglio", Tint.wood, Tint.pale, height: 160) { Task { await store.wasNotAsleep() } }
            }
            if now >= s.next { big("Mi alzo adesso", Tint.line, Tint.pale, height: 56) { store.getUp() } }
            big("Annulla la notte", Color.black, Tint.rose, height: 48) { store.abort() }
        }
    }

    private func big(_ title: String, _ fill: Color, _ text: Color, height: CGFloat,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.title3.bold()).foregroundStyle(text)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(fill, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }
}
