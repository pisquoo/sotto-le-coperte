import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "NO   \(what)")
    if !ok { failed += 1 }
}
let t0 = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 23, minute: 15))!
func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
func new(zero: Bool = false, limit: Date? = nil) -> Session {
    var s = Session(now: t0, lag: 900, limit: limit, zero: zero, test: false)
    s.plan(now: t0, cycle: 90)
    return s
}

check(Planner.remaining(slept: 0, cycle: 90) == 450, "notte intera: 7h30")
check(Planner.remaining(slept: 240, cycle: 90) == 180, "dopo 4 ore ne mancano 3")
check(Planner.remaining(slept: 0, cycle: 100) == 450, "nessun ciclo intero: 7h30")
check(Planner.remaining(slept: 400, cycle: 90) == 50, "dopo 6h40 mancano 50 minuti")

var s = new()
check(s.alarm == at(465), "sveglia alle 7:00")
check(s.unlocked(at(10)) == .replan(notify: false) && s.lastAwake == at(10), "uso prima di dormire: si sposta")
s.plan(now: at(10), cycle: 90)
check(s.alarm == at(475), "spostata di 10 minuti")

s = new()                                                   // dorme dalle 23:30
check(s.unlocked(at(255)) == .save && s.awakeSince == at(255), "sveglio alle 3:30")
var glance = s
check(glance.locked(at(259)) == .save && glance.alarm == at(465) && glance.awakeSince == nil, "occhiata: non cambia")
check(s.locked(at(280)) == .replan(notify: true), "torna a dormire alle 3:55")
s.plan(now: at(280), cycle: 90)
check(s.closedMinutes == 240 && s.alarm == at(475), "4 ore dormite, sveglia alle 7:10")
s.finish(at(476))
check(s.closedMinutes == 421, "totale 7 ore")

s = new(limit: at(400)); check(s.alarm == at(400), "il limite vince")
s = new(); check(s.unlocked(at(470)) == .finish, "sblocco dopo la sveglia: notte chiusa")
s = new()
_ = s.unlocked(at(440)); check(s.locked(at(460)) == .save && s.alarm == at(465), "già 7 ore: non sposta")

s = new(zero: true)
check(s.chain.count == 10 && s.chain[1] == at(470), "zero scuse: risuona ogni 5 minuti")
check(s.unlocked(at(466)) == .nothing, "zero scuse: lo sblocco non basta")
check(!s.confirm(at(464)), "niente conferma prima della sveglia")
check(s.confirm(at(466)) && s.confirms == 1 && s.chain[0] == at(473), "prima conferma")
check(!s.confirm(at(468)), "la seconda non si anticipa")
check(s.checkDates(at(466)).first == at(471), "notifica dopo 5 minuti")
var late = s
check(late.confirm(at(474)) && late.confirms == 1, "in ritardo: si ricomincia")
check(s.confirm(at(472)) && s.confirms == 2 && s.stage(at(473)) == .steps, "seconda conferma, poi i passi")
check(s.stage(at(477)) == .confirm, "passi non fatti: si ricomincia")

let old = #"{"cycle":85,"interval":15,"recheck":true}"#.data(using: .utf8)!
check((try? JSONDecoder().decode(Settings.self, from: old))?.cycle == 85, "impostazioni parziali leggibili")
exit(failed == 0 ? 0 : 1)
