// [review:need-review] PHASE-03/336
// summary: tests of Today reacting at once — the bar of the day follows a press and a refusal, the cards take their new places once after a series of presses, and never while a number is being typed; a category changed elsewhere is taken over
import XCTest
@testable import HabitTracker

@MainActor
final class TodayMotionTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_798_372_800) // 2026-12-27 12:00 UTC
    private let delay: Duration = .milliseconds(60)

    private func habit(_ id: Int, fields: [FieldDTO]? = nil) -> CategoryDTO {
        CategoryDTO(id: id, name: "h\(id)", icon: nil, color: nil, displayMode: "form", isActive: true, fields: fields ?? [
            FieldDTO(id: id * 10, name: "n", fieldType: .number, isRequired: false, defaultValue: nil, options: nil, order: 0),
        ])
    }

    private func screen(_ api: MockTodayAPI, changes: CategoryChanges? = nil) -> (TodayViewModel, OutboxQueue) {
        api.categoriesResult = .success([habit(1), habit(2)])
        api.echoesCreated = true
        // The first habit was filled twice in the window, the second once.
        api.tableResult = .success(TableResponseDTO(categories: [], days: ["2026-12-25", "2026-12-26"].map { day in
            TableDayDTO(date: day, cells: ([1] + (day == "2026-12-26" ? [2] : [])).map {
                TableCellDTO(categoryId: $0, fieldId: $0 * 10, aggregatedValue: "5", entryCount: 1)
            })
        }))
        let server = FakeOutboxServer()
        let queue = OutboxQueue(
            store: InMemoryOutboxStore(), sender: { OutboxReplay(entries: api, quickMarks: server, day: server) }
        )
        let model = TodayViewModel(
            apiProvider: { api }, outbox: queue, changes: changes ?? CategoryChanges(), timeZone: TimeZone(identifier: "UTC")!,
            now: { [noon] in noon }, reorderDelay: delay
        )
        return (model, queue)
    }

    /// The cases of `tests/test_table.py` on the server. A rule that differs here makes the bar jump at the next read.
    func testTheCellsOfADayAreCountedByTheRulesOfTheServer() {
        let types: [FieldTypeDTO] = [.number, .duration, .boolean, .text, .select]
        let fields = Dictionary(uniqueKeysWithValues: types.enumerated().map { index, type in
            (index, FieldDTO(
                id: index, name: "f\(index)", fieldType: type, isRequired: false, defaultValue: nil, options: nil, order: index
            ))
        })
        func entry(_ id: Int, _ values: [String?]) -> EntryDTO {
            EntryDTO(id: id, categoryId: 1, entryDate: "2026-12-27", values: values.enumerated().map {
                EntryValueDTO(fieldId: $0.offset, value: $0.element)
            })
        }
        func cells(_ entries: [EntryDTO]) -> [String?] {
            let cells = DayCells.cells(of: entries, fields: fields)
            return types.indices.map { id in cells.first { $0.fieldId == id }?.aggregatedValue }
        }
        // Out of order on purpose: the row waiting on the phone (-1) was recorded last.
        let day = [
            entry(-1, ["2.5", "600", "false", "evening", "b"]),
            entry(8, ["10", "3000", "true", "morning", "a"]),
            entry(9, ["30", nil, "false", nil, nil]),
        ]
        XCTAssertEqual(cells(day), ["42.5", "3600", "true", "evening", "b"])
        XCTAssertEqual(cells([entry(1, ["abc", nil, "false", nil, nil])]), [nil, nil, "false", nil, nil])
        XCTAssertEqual(DayCells.cells(of: [entry(1, ["1"])], fields: [:]), [], "a field deleted since is left out")
    }

    func testTheBarOfTheDayFollowsAPressBeforeTheServerAnswers() async {
        let api = MockTodayAPI()
        let (model, _) = screen(api)
        await model.load()
        XCTAssertEqual(model.trends[1]?.last, .some(nil))
        var seen: Double??
        api.duringCreateEntry = { seen = model.trends[1]?.last }
        await model.quickAdd(categoryID: 1, amount: 3)
        XCTAssertEqual(model.trends[1]?.last, .some(3), "on screen with the press")
        await spinUntil { seen != nil }
        XCTAssertEqual(api.tableRanges.count, 1, "no second read of the table")
    }

    func testARefusedRecordTakesItsBarBack() async {
        let api = MockTodayAPI()
        let (model, queue) = screen(api)
        await model.load()
        api.echoesCreated = false
        api.createEntryResult = .failure(APIClientError.unexpectedStatus(422))
        await model.quickAdd(categoryID: 1, amount: 3)
        await spinUntil { queue.writes.allSatisfy { $0.status != .pending } }
        await spinUntil { model.trends[1]?.last == .some(nil) }
    }

    func testASeriesOfPressesMovesTheCardOnceAndAfterThePause() async {
        let api = MockTodayAPI()
        let (model, _) = screen(api)
        await model.load()
        XCTAssertEqual(model.categories.map(\.id), [1, 2])
        var orders: [[Int]] = []
        let watching = model.$categories.dropFirst().sink { orders.append($0.map(\.id)) }
        defer { watching.cancel() }
        for _ in 0..<3 { await model.quickAdd(categoryID: 2, amount: 1) }
        XCTAssertEqual(model.categories.map(\.id), [1, 2], "the plus is still where the finger is")
        await spinUntil { model.categories.map(\.id) == [2, 1] }
        XCTAssertEqual(orders, [[2, 1]])
        XCTAssertEqual(model.movedCategoryID, 2)
    }

    func testACardDoesNotLeaveWhileANumberIsTyped() async throws {
        let api = MockTodayAPI()
        let (model, _) = screen(api)
        await model.load()
        model.setTyping(true, in: 2)
        for _ in 0..<2 { await model.quickAdd(categoryID: 2, amount: 1) }
        try await Task.sleep(for: delay * 3)
        XCTAssertEqual(model.categories.map(\.id), [1, 2])
        // The keyboard went from one card to another: the first one's goodbye comes last.
        model.setTyping(true, in: 1)
        model.setTyping(false, in: 2)
        try await Task.sleep(for: delay * 3)
        XCTAssertEqual(model.categories.map(\.id), [1, 2])
        model.setTyping(false, in: 1)
        await spinUntil { model.categories.map(\.id) == [2, 1] }
    }

    /// The answer of a load between two presses: the second one must land on the same card.
    func testALoadDoesNotMoveTheCardsUnderTheFinger() async {
        let api = MockTodayAPI()
        let (model, _) = screen(api)
        await model.load()
        for _ in 0..<2 { await model.quickAdd(categoryID: 2, amount: 1) }
        var orders: [[Int]] = []
        let watching = model.$categories.dropFirst().sink { orders.append($0.map(\.id)) }
        defer { watching.cancel() }
        // The answer of this load has the presses in it already.
        api.entriesResult = .success((1...2).map {
            EntryDTO(id: 900 + $0, categoryId: 2, entryDate: "2026-12-27", values: [EntryValueDTO(fieldId: 20, value: "1")])
        })
        await model.load()
        XCTAssertEqual(orders.first, [1, 2], "new contents, the same places")
        await spinUntil { model.categories.map(\.id) == [2, 1] }
    }

    func testStepButtonsPutTheMoveOff() async throws {
        let api = MockTodayAPI()
        let (model, _) = screen(api)
        await model.load()
        for _ in 0..<2 { await model.quickAdd(categoryID: 2, amount: 1) }
        for _ in 0..<6 {
            try await Task.sleep(for: delay / 3)
            model.touchCard()
        }
        XCTAssertEqual(model.categories.map(\.id), [1, 2])
        await spinUntil { model.categories.map(\.id) == [2, 1] }
    }

    func testAnEditAfterAFieldWasDeletedDoesNotSendItsValue() async {
        let api = MockTodayAPI()
        let changes = CategoryChanges()
        let place = FieldDTO(id: 11, name: "где", fieldType: .text, isRequired: false, defaultValue: nil, options: nil, order: 1)
        let (model, _) = screen(api, changes: changes)
        api.categoriesResult = .success([habit(1, fields: habit(1).fields + [place]), habit(2)])
        let entry = EntryDTO(id: 5, categoryId: 1, entryDate: "2026-12-27", values: [
            EntryValueDTO(fieldId: 10, value: "3"), EntryValueDTO(fieldId: 11, value: "дом"),
        ])
        api.entriesResult = .success([entry])
        await model.load()
        changes.announce(habit(1))
        XCTAssertEqual(model.todayEntries.first?.values.map(\.fieldId), [10])
        // The open form still holds what it was opened with.
        _ = await model.editEntry(id: 5, values: [10: "4", 11: "дом"], notes: "")
        XCTAssertEqual(api.updatedEntries.last?.payload.values, [EntryValueDTO(fieldId: 10, value: "4")])
    }

    /// The records on screen past midnight are of the last day, whatever makes the cache be written.
    func testAChangePastMidnightDoesNotCacheTheLastDayAsToday() async {
        let api = MockTodayAPI()
        let store = InMemoryCacheStore()
        let changes = CategoryChanges()
        api.categoriesResult = .success([habit(1)])
        api.entriesResult = .success([
            EntryDTO(id: 5, categoryId: 1, entryDate: "2026-12-27", values: [EntryValueDTO(fieldId: 10, value: "3")]),
        ])
        var moment = noon
        func screen() -> TodayViewModel {
            TodayViewModel(
                apiProvider: { api }, cacheStore: store, changes: changes, timeZone: TimeZone(identifier: "UTC")!, now: { moment }
            )
        }
        let model = screen()
        await model.load()
        moment = noon.addingTimeInterval(13 * 3600)
        changes.announce(habit(1))
        let offline = screen()
        offline.showCached()
        XCTAssertTrue(offline.todayEntries.isEmpty)
    }

    func testRecordsWrittenOnAnotherScreenAreReadAgain() async {
        let api = MockTodayAPI()
        let changes = CategoryChanges()
        let (model, _) = screen(api, changes: changes)
        await model.load()
        let reads = api.entriesAnswered
        changes.announceRecords(of: 99)
        changes.announceRecords(of: 1)
        await spinUntil { api.entriesAnswered == reads + 1 }
    }

    func testAChangedCategoryIsTakenOverAndItsBarsFollow() async {
        let api = MockTodayAPI()
        let changes = CategoryChanges()
        let (model, _) = screen(api, changes: changes)
        await model.load()
        let field = FieldDTO(id: 11, name: "new", fieldType: .text, isRequired: false, defaultValue: nil, options: nil, order: 1)
        changes.announce(habit(1, fields: habit(1).fields + [field]))
        XCTAssertEqual(model.category(id: 1)?.fields.map(\.id), [10, 11])
        changes.announce(habit(99))
        XCTAssertNil(model.category(id: 99), "a category this screen does not show stays off it")
    }

    func testDaysMarkedInTheSheetAreReadAgainAndTheLineOfTheTapGoes() async {
        let api = MockTodayAPI()
        let (model, _) = screen(api)
        await model.load()
        let reads = api.entriesAnswered
        await model.daysMarked(categoryID: 1)
        XCTAssertEqual(api.entriesAnswered, reads + 1)
        XCTAssertEqual(model.relapseState(forCategory: 1), .idle)
    }
}
