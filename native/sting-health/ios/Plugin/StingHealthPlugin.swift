import Foundation
import Capacitor
import HealthKit

/// Apple Santé pour STING.
/// Écrit les séances (entraînements + calories actives), le poids et les apports du jour,
/// et lit le poids venant d'autres sources (balance connectée…). Tout reste sur l'iPhone.
/// Chaque écriture remplace d'abord ce que STING avait écrit pour le même jour ou la même séance,
/// pour que les modifications et suppressions faites dans STING se retrouvent dans Santé sans doublon.
@objc(StingHealthPlugin)
public class StingHealthPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "StingHealthPlugin"
    public let jsName = "StingHealth"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "isAvailable", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "requestAuthorization", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "upsertWorkout", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "deleteWorkout", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "replaceWeightDay", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "replaceNutritionDay", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "readWeights", returnType: CAPPluginReturnPromise)
    ]

    private let store = HKHealthStore()

    private var bodyMass: HKQuantityType { HKQuantityType.quantityType(forIdentifier: .bodyMass)! }
    private var activeEnergy: HKQuantityType { HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned)! }
    private var nutrition: [(String, HKQuantityType, HKUnit)] {
        [("kcal", HKQuantityType.quantityType(forIdentifier: .dietaryEnergyConsumed)!, HKUnit.kilocalorie()),
         ("protein", HKQuantityType.quantityType(forIdentifier: .dietaryProtein)!, HKUnit.gram()),
         ("carbs", HKQuantityType.quantityType(forIdentifier: .dietaryCarbohydrates)!, HKUnit.gram()),
         ("fat", HKQuantityType.quantityType(forIdentifier: .dietaryFatTotal)!, HKUnit.gram())]
    }

    // MARK: - Dates ("AAAA-MM-JJ", heure locale)

    private func day(_ s: String?) -> Date? {
        guard let s = s else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    private func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    private func dayRange(_ s: String?) -> (Date, Date)? {
        guard let start = day(s), let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return nil }
        return (start, end)
    }

    private func ownPredicate(_ start: Date, _ end: Date) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: []),
            HKQuery.predicateForObjects(from: HKSource.default())
        ])
    }

    private func deleteOwn(_ type: HKObjectType, _ predicate: NSPredicate, _ done: @escaping () -> Void) {
        store.deleteObjects(of: type, predicate: predicate) { _, _, _ in done() }
    }

    // MARK: - Méthodes

    @objc func isAvailable(_ call: CAPPluginCall) {
        call.resolve(["available": HKHealthStore.isHealthDataAvailable()])
    }

    @objc func requestAuthorization(_ call: CAPPluginCall) {
        guard HKHealthStore.isHealthDataAvailable() else { call.reject("Apple Santé n’est pas disponible sur cet appareil."); return }
        let write = call.getArray("write", String.self) ?? []
        let read = call.getArray("read", String.self) ?? []
        var share = Set<HKSampleType>()
        var readTypes = Set<HKObjectType>()
        if write.contains("workouts") { share.insert(HKObjectType.workoutType()); share.insert(activeEnergy) }
        if write.contains("weight") { share.insert(bodyMass) }
        if write.contains("nutrition") { nutrition.forEach { share.insert($0.1) } }
        if read.contains("weight") { readTypes.insert(bodyMass) }
        store.requestAuthorization(toShare: share, read: readTypes) { ok, error in
            if let error = error { call.reject(error.localizedDescription); return }
            call.resolve(["granted": ok])
        }
    }

    @objc func upsertWorkout(_ call: CAPPluginCall) {
        guard let id = call.getString("id"),
              let startMs = call.getDouble("start"), let endMs = call.getDouble("end"), endMs > startMs else {
            call.reject("Séance incomplète."); return
        }
        let start = Date(timeIntervalSince1970: startMs / 1000), end = Date(timeIntervalSince1970: endMs / 1000)
        let kcal = max(0, call.getDouble("kcal") ?? 0)
        let activity: HKWorkoutActivityType = call.getString("kind") == "hyrox" ? .crossTraining : .traditionalStrengthTraining
        let title = call.getString("title") ?? "Séance STING"
        let own = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id]),
            HKQuery.predicateForObjects(from: HKSource.default())
        ])
        let energyOwn = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id]),
            HKQuery.predicateForObjects(from: HKSource.default())
        ])
        deleteOwn(HKObjectType.workoutType(), own) {
            self.deleteOwn(self.activeEnergy, energyOwn) {
                let energy = kcal > 0 ? HKQuantity(unit: .kilocalorie(), doubleValue: kcal) : nil
                let meta: [String: Any] = [HKMetadataKeyExternalUUID: id, HKMetadataKeyWorkoutBrandName: "STING", "STINGTitle": title]
                let workout = HKWorkout(activityType: activity, start: start, end: end, duration: end.timeIntervalSince(start),
                                        totalEnergyBurned: energy, totalDistance: nil, metadata: meta)
                self.store.save(workout) { ok, error in
                    if let error = error { call.reject(error.localizedDescription); return }
                    guard ok, let energy = energy else { call.resolve(["saved": ok]); return }
                    let sample = HKQuantitySample(type: self.activeEnergy, quantity: energy, start: start, end: end,
                                                  metadata: [HKMetadataKeyExternalUUID: id])
                    self.store.add([sample], to: workout) { _, _ in call.resolve(["saved": true]) }
                }
            }
        }
    }

    @objc func deleteWorkout(_ call: CAPPluginCall) {
        guard let id = call.getString("id") else { call.reject("Identifiant manquant."); return }
        let own = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id]),
            HKQuery.predicateForObjects(from: HKSource.default())
        ])
        deleteOwn(HKObjectType.workoutType(), own) {
            self.deleteOwn(self.activeEnergy, own) { call.resolve(["deleted": true]) }
        }
    }

    @objc func replaceWeightDay(_ call: CAPPluginCall) {
        guard let range = dayRange(call.getString("date")) else { call.reject("Date invalide."); return }
        let (start, end) = range
        let kg = call.getDouble("kg") ?? 0
        deleteOwn(bodyMass, ownPredicate(start, end)) {
            guard kg >= 20 && kg <= 350 else { call.resolve(["saved": false]); return }
            let at = Calendar.current.date(byAdding: .hour, value: 8, to: start) ?? start
            let sample = HKQuantitySample(type: self.bodyMass, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg), start: at, end: at)
            self.store.save(sample) { ok, error in
                if let error = error { call.reject(error.localizedDescription); return }
                call.resolve(["saved": ok])
            }
        }
    }

    @objc func replaceNutritionDay(_ call: CAPPluginCall) {
        guard let range = dayRange(call.getString("date")) else { call.reject("Date invalide."); return }
        let (start, end) = range
        let types = nutrition
        let group = DispatchGroup()
        for t in types { group.enter(); deleteOwn(t.1, ownPredicate(start, end)) { group.leave() } }
        group.notify(queue: .global()) {
            let at = Calendar.current.date(byAdding: .hour, value: 12, to: start) ?? start
            let samples: [HKQuantitySample] = types.compactMap { key, type, unit in
                let v = call.getDouble(key) ?? 0
                guard v > 0 else { return nil }
                return HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: v), start: at, end: at)
            }
            guard !samples.isEmpty else { call.resolve(["saved": false]); return }
            self.store.save(samples) { ok, error in
                if let error = error { call.reject(error.localizedDescription); return }
                call.resolve(["saved": ok])
            }
        }
    }

    @objc func readWeights(_ call: CAPPluginCall) {
        let since = day(call.getString("since")) ?? Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        let predicate = HKQuery.predicateForSamples(withStart: since, end: Date(), options: [])
        let sort = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
        let me = Bundle.main.bundleIdentifier ?? ""
        let query = HKSampleQuery(sampleType: bodyMass, predicate: predicate, limit: 500, sortDescriptors: sort) { _, results, error in
            if let error = error { call.reject(error.localizedDescription); return }
            let list: [[String: Any]] = (results as? [HKQuantitySample] ?? [])
                .filter { $0.sourceRevision.source.bundleIdentifier != me }
                .map { ["date": self.dayString($0.startDate),
                        "kg": (($0.quantity.doubleValue(for: .gramUnit(with: .kilo))) * 10).rounded() / 10,
                        "source": $0.sourceRevision.source.name] }
            call.resolve(["weights": list])
        }
        store.execute(query)
    }
}
