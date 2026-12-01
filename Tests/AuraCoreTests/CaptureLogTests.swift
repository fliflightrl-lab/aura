import CoreGraphics
import Foundation
import Testing
@testable import AuraCore

/// La relecture : ce qu'on garde des prises, dans quel ordre, et jusqu'où.
@Suite("Relecture des prises")
struct CaptureLogTests {
    private func capture(
        _ id: String,
        at date: Date = Date(),
        kind: Capture.Kind = .photo
    ) -> Capture {
        Capture(
            id: id, kind: kind, date: date,
            presetName: "Brume", presetID: "brume",
            pixelSize: CGSize(width: 1080, height: 1440)
        )
    }

    @Test("La prise la plus récente passe en tête")
    func newestFirst() {
        let log = CaptureLog.adding(capture("b"), to: [capture("a")])
        #expect(log.map(\.id) == ["b", "a"])
    }

    @Test("Le journal est borné : la plus ancienne tombe")
    func bounded() {
        var log: [Capture] = []
        for index in 0..<(CaptureLog.limit + 5) {
            log = CaptureLog.adding(capture("p\(index)"), to: log)
        }
        #expect(log.count == CaptureLog.limit)
        #expect(log.first?.id == "p\(CaptureLog.limit + 4)")
        // La cinquième plus ancienne a bien été évincée.
        #expect(!log.contains { $0.id == "p0" })
    }

    @Test("Retirer une prise ne touche pas aux autres")
    func removing() {
        let log = [capture("a"), capture("b"), capture("c")]
        #expect(CaptureLog.removing(id: "b", from: log).map(\.id) == ["a", "c"])
        // Identifiant absent : rien ne casse.
        #expect(CaptureLog.removing(id: "z", from: log).count == 3)
    }

    @Test("Le tri suit l'horloge, pas l'ordre d'insertion")
    func sortedByDate() {
        let now = Date()
        let log = [
            capture("vieux", at: now.addingTimeInterval(-3600)),
            capture("recent", at: now),
            capture("milieu", at: now.addingTimeInterval(-600)),
        ]
        #expect(CaptureLog.sorted(log).map(\.id) == ["recent", "milieu", "vieux"])
    }

    @Test("Les prises sont groupées par jour, du plus récent au plus ancien")
    func groupedByDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 15))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!

        let log = [
            capture("hier-1", at: yesterday),
            capture("auj-1", at: now),
            capture("auj-2", at: now.addingTimeInterval(-3600)),
        ]
        let groups = CaptureLog.groupedByDay(log, calendar: calendar)

        #expect(groups.count == 2)
        #expect(groups[0].captures.map(\.id) == ["auj-1", "auj-2"])
        #expect(groups[1].captures.map(\.id) == ["hier-1"])
        #expect(CaptureLog.dayTitle(groups[0].day, now: now, calendar: calendar) == "Aujourd'hui")
        #expect(CaptureLog.dayTitle(groups[1].day, now: now, calendar: calendar) == "Hier")
    }

    @Test("Une date plus ancienne s'écrit en clair")
    func olderDayTitle() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))!
        let old = calendar.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 10))!
        #expect(CaptureLog.dayTitle(old, now: now, calendar: calendar) == "14 novembre")
    }

    @Test("La taille affichée est celle du fichier, pas de la vignette")
    func sizeLabel() {
        let shot = Capture(
            kind: .photo, presetName: "Aube", presetID: "aube",
            pixelSize: CGSize(width: 1080, height: 1440)
        )
        #expect(shot.sizeLabel == "1080 × 1440")
    }

    @Test("L'heure est écrite sur deux chiffres")
    func timeLabel() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9, minute: 5))!
        let shot = Capture(
            kind: .photo, date: date, presetName: "Aube", presetID: "aube",
            pixelSize: CGSize(width: 10, height: 10)
        )
        #expect(shot.timeLabel(calendar: calendar) == "09:05")
    }

    @Test("Un journal vide ne rend aucun groupe")
    func emptyLog() {
        #expect(CaptureLog.groupedByDay([]).isEmpty)
        #expect(CaptureLog.sorted([]).isEmpty)
    }
}

/// Le flux renouvelable, cause racine du gel de l'aperçu.
@Suite("Flux de frames")
struct FrameStreamTests {
    private func frame(_ value: Double) throws -> Frame {
        Frame(pixelBuffer: try PixelBufferFactory.make(width: 8, height: 8), timestamp: value)
    }

    @Test("Un flux neuf par session : la seconde reçoit bien des frames")
    func renewDeliversAgain() async throws {
        let stream = FrameStream()

        // Première session : on consomme, puis on abandonne (annulation).
        let first = Task {
            var seen = 0
            for await _ in stream.stream {
                seen += 1
                if seen == 1 { break }
            }
            return seen
        }
        stream.yield(try frame(0))
        _ = await first.value

        // L'ancien flux est mort avec son consommateur. Sans renouvellement,
        // la boucle suivante sortirait immédiatement : c'est le gel.
        stream.renew()

        let second = Task {
            for await value in stream.stream {
                return value.timestamp
            }
            return -1.0
        }
        stream.yield(try frame(42))
        let received = await second.value

        #expect(received == 42)
    }

    @Test("renew() termine l'ancien flux au lieu de le laisser pendre")
    func renewFinishesPrevious() async throws {
        let stream = FrameStream()
        let old = stream.stream

        let consumer = Task {
            for await _ in old { return true }
            return false
        }
        stream.renew()

        // L'ancien consommateur doit sortir de sa boucle, pas attendre une
        // frame qui ne viendra jamais.
        let sawFrame = await consumer.value
        #expect(sawFrame == false)
    }

    @Test("Après finish(), plus rien ne passe — mais un renew() rouvre")
    func finishThenRenew() async throws {
        let stream = FrameStream()
        stream.finish()

        let closed = Task {
            for await _ in stream.stream { return true }
            return false
        }
        #expect(await closed.value == false)

        stream.renew()
        let reopened = Task {
            for await value in stream.stream { return value.timestamp }
            return -1.0
        }
        stream.yield(try frame(7))
        #expect(await reopened.value == 7)
    }
}
