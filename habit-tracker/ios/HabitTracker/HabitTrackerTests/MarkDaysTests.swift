// [review:need-review] PHASE-03/333
// summary: tests of marking several days — the server's relapse with the details over it and still a relapse whatever the details are, the server's today at night, a field deleted meanwhile, nothing changed while the days are written, a retry that writes nothing twice, a marked day changed in place, copying answers, suggestions, taking a mark off, and habits that are not avoided
import XCTest
@testable import HabitTracker

@MainActor
private final class StubMarkAPI: MarkDaysAPI {
    var entries: [EntryDTO] = []
    var fetchError: Error?
    var serverToday = "2026-12-27"
    /// Runs inside the next write, before its answer.
    var duringWrite: (@MainActor () -> Void)?
    /// Fails the call with this number, counted from one over all writes.
    var failingWrites: Set<Int> = []
    private(set) var writes = 0
    private(set) var relapses: [(day: String?, key: String)] = []
    private(set) var created: [(entry: EntryCreateDTO, key: String?)] = []
    private(set) var checklists: [ChecklistUpsertDTO] = []
    private(set) var updates: [(id: Int, payload: EntryUpdateDTO)] = []
    private(set) var deleted: [Int] = []
    private var byKey: [String: EntryDTO] = [:]
    var relapseValues = [EntryValueDTO(fieldId: 1, value: "1")]

    private func count() throws {
        writes += 1
        duringWrite?()
        duringWrite = nil
        if failingWrites.contains(writes) { throw APIClientError.timeout }
    }

    private func store(day: String, notes: String?, values: [EntryValueDTO], key: String) -> EntryDTO {
        if let known = byKey[key] { return known }
        let entry = EntryDTO(id: 100 + byKey.count, categoryId: 7, entryDate: day, notes: notes, values: values)
        byKey[key] = entry
        return entry
    }

    func fetchEntries(categoryId: Int?) async throws -> [EntryDTO] {
        if let fetchError { throw fetchError }
        return entries
    }

    func fetchRelapseHistory(categoryId: Int) async throws -> RelapseHistoryDTO {
        RelapseHistoryDTO(
            categoryId: categoryId, streakMode: CategoryDTO.avoidStreakMode, currentStreak: 0, bestStreak: 0,
            lastRelapseDate: nil, trackedSince: nil, relapseDates: [], today: serverToday
        )
    }

    func recordRelapse(categoryId: Int, entryDate: String?, idempotencyKey: String) async throws -> RelapseRecordedDTO {
        relapses.append((entryDate, idempotencyKey))
        try count()
        return RelapseRecordedDTO(
            entry: store(day: entryDate ?? "2026-12-27", notes: nil, values: relapseValues, key: idempotencyKey), created: true
        )
    }

    func createEntry(_ entry: EntryCreateDTO, idempotencyKey: String?) async throws -> EntryDTO {
        created.append((entry, idempotencyKey))
        try count()
        return store(day: entry.entryDate, notes: entry.notes, values: entry.values, key: idempotencyKey ?? "")
    }

    func upsertChecklistEntry(_ payload: ChecklistUpsertDTO) async throws -> EntryDTO {
        checklists.append(payload)
        try count()
        return store(day: payload.entryDate, notes: nil, values: payload.values.map {
            EntryValueDTO(fieldId: Int($0.key)!, value: $0.value ? "true" : "false")
        }, key: payload.entryDate)
    }

    func updateEntry(id: Int, _ payload: EntryUpdateDTO) async throws -> EntryDTO {
        updates.append((id, payload))
        try count()
        let day = (Array(byKey.values) + entries).first { $0.id == id }?.entryDate ?? ""
        return EntryDTO(id: id, categoryId: 7, entryDate: day, notes: payload.notes, values: payload.values ?? [])
    }

    func deleteEntry(id: Int) async throws {
        deleted.append(id)
        try count()
    }
}

@MainActor
final class MarkDaysTests: XCTestCase {
    private static func field(_ id: Int, _ name: String, _ type: FieldTypeDTO, required: Bool = false) -> FieldDTO {
        FieldDTO(id: id, name: name, fieldType: type, isRequired: required, defaultValue: nil, options: nil, order: id)
    }

    private func habit(_ fields: [FieldDTO], avoid: Bool = true, display: String = "form") -> CategoryDTO {
        CategoryDTO(
            id: 7, name: "Alcohol", icon: nil, color: nil, displayMode: display,
            streakMode: avoid ? CategoryDTO.avoidStreakMode : CategoryDTO.buildStreakMode, isActive: true, fields: fields
        )
    }

    private var alcohol: CategoryDTO {
        habit([Self.field(1, "Было", .number), Self.field(2, "Что", .text), Self.field(3, "Сколько", .number)])
    }

    private func record(_ id: Int, _ day: String, _ values: [Int: String], notes: String? = nil) -> EntryDTO {
        EntryDTO(id: id, categoryId: 7, entryDate: day, notes: notes, values: values.sorted { $0.key < $1.key }.map {
            EntryValueDTO(fieldId: $0.key, value: $0.value)
        })
    }

    private func sheet(
        _ category: CategoryDTO, _ api: StubMarkAPI, days: Set<String> = [], changes: CategoryChanges? = nil
    ) async -> MarkDaysViewModel {
        let model = MarkDaysViewModel(category: category, days: days, today: "2026-12-27", apiProvider: { api }, changes: changes ?? CategoryChanges())
        await model.load()
        return model
    }

    func testSeveralDaysAreWrittenFromTheOldestEachWithItsOwnDetails() async {
        let api = StubMarkAPI()
        let model = await sheet(alcohol, api)
        for day in ["2026-12-27", "2026-12-24", "2026-12-26"] { model.toggle(day) }
        model.setValue("пиво", field: 2, on: "2026-12-24")
        model.setValue("3", field: 3, on: "2026-12-24")
        model.setNotes(" ужин ", on: "2026-12-26")
        XCTAssertEqual(model.saveTitle, "Отметить 3 дня")

        let saved = await model.save()

        XCTAssertTrue(saved)
        XCTAssertEqual(api.relapses.map(\.day), ["2026-12-24", "2026-12-26", "2026-12-27"], "every day is named")
        XCTAssertEqual(api.updates.count, 2, "a day without details is one request")
        XCTAssertEqual(api.updates[0].payload.values, [
            EntryValueDTO(fieldId: 1, value: "1"), EntryValueDTO(fieldId: 2, value: "пиво"), EntryValueDTO(fieldId: 3, value: "3"),
        ], "what the server wrote goes back with the details")
        XCTAssertNil(api.updates[0].payload.notes)
        XCTAssertEqual(api.updates[1].payload.notes, "ужин")
        XCTAssertTrue(model.days.isEmpty)
        XCTAssertEqual(model.markedDays, ["2026-12-24", "2026-12-26", "2026-12-27"])
        XCTAssertTrue(model.hasWritten)
    }

    func testASaveCutShortGoesOnWithoutASecondRecord() async {
        let api = StubMarkAPI()
        let model = await sheet(alcohol, api)
        for day in ["2026-12-24", "2026-12-25", "2026-12-26"] { model.toggle(day) }
        model.setValue("вино", field: 2, on: "2026-12-25")
        // The relapse of the 25th lands, its details do not.
        api.failingWrites = [3]
        let first = await model.save()
        XCTAssertFalse(first)
        XCTAssertEqual(model.days, ["2026-12-25", "2026-12-26"])
        XCTAssertEqual(model.drafts["2026-12-25"]?.values[2], "вино")
        XCTAssertTrue(model.errorMessage?.contains("25 дек") == true, model.errorMessage ?? "")

        let second = await model.save()

        XCTAssertTrue(second)
        XCTAssertEqual(api.relapses.map(\.day), ["2026-12-24", "2026-12-25", "2026-12-26"], "the 25th is not written again")
        XCTAssertEqual(api.updates.count, 2)
        XCTAssertNil(model.errorMessage)
    }

    func testALostAnswerIsAskedAgainUnderTheSameKeyEvenIfTheDayWasLetGoMeanwhile() async {
        let api = StubMarkAPI()
        let model = await sheet(alcohol, api)
        model.toggle("2026-12-24")
        api.failingWrites = [1]
        _ = await model.save()
        model.toggle("2026-12-24")
        model.toggle("2026-12-24")
        model.toggle("2026-12-25")
        _ = await model.save()
        XCTAssertEqual(api.relapses[0].key, api.relapses[1].key)
        XCTAssertNotEqual(api.relapses[1].key, api.relapses[2].key)
    }

    func testAMarkedDayOpensWithItsAnswersAndIsChangedInPlace() async {
        let api = StubMarkAPI()
        api.entries = [
            record(5, "2026-12-26", [1: "1", 2: "пиво", 9: "старое"], notes: "дома"), record(6, "2026-12-20", [1: "0", 2: "чай"]),
        ]
        let model = await sheet(alcohol, api, days: ["2026-12-26"])
        XCTAssertEqual(model.markedDays, ["2026-12-26"], "a record of a clean day is no mark")
        XCTAssertEqual(model.drafts["2026-12-26"]?.values, [1: "1", 2: "пиво"])
        XCTAssertFalse(model.isDirty)
        XCTAssertFalse(model.canSave)
        model.setValue("вино", field: 2, on: "2026-12-26")
        model.setValue("", field: 1, on: "2026-12-26")
        model.setNotes("", on: "2026-12-26")
        XCTAssertEqual(model.saveTitle, "Сохранить")

        _ = await model.save()

        XCTAssertTrue(api.relapses.isEmpty)
        XCTAssertEqual(api.updates.first?.id, 5)
        XCTAssertEqual(api.updates.first?.payload.notes, "", "an emptied note is cleared")
        XCTAssertEqual(api.updates.first?.payload.values, [
            EntryValueDTO(fieldId: 1, value: "1"), EntryValueDTO(fieldId: 2, value: "вино"), EntryValueDTO(fieldId: 9, value: "старое"),
        ], "an emptied amount would make the day clean, so it stays")
    }

    func testCopyingDoesNotTouchWhatIsWritten() async {
        let api = StubMarkAPI()
        let model = await sheet(alcohol, api)
        for day in ["2026-12-24", "2026-12-25", "2026-12-26"] { model.toggle(day) }
        XCTAssertFalse(model.canCopy(from: "2026-12-24"))
        model.setValue("пиво", field: 2, on: "2026-12-24")
        model.setNotes("бар", on: "2026-12-24")
        model.setValue("вино", field: 2, on: "2026-12-25")
        XCTAssertTrue(model.canCopy(from: "2026-12-24"))
        model.copyToOthers(from: "2026-12-24")
        XCTAssertEqual(model.drafts["2026-12-25"]?.values[2], "вино")
        XCTAssertEqual(model.drafts["2026-12-25"]?.notes, "бар")
        XCTAssertEqual(model.drafts["2026-12-26"]?.values[2], "пиво")
    }

    func testEarlierAnswersAreOfferedMostFrequentFirst() async {
        let api = StubMarkAPI()
        api.entries = [
            record(1, "2026-12-01", [1: "1", 2: "пиво"]), record(2, "2026-12-05", [1: "1", 2: "Вино"]),
            record(3, "2026-12-10", [1: "1", 2: "Пиво "]), record(4, "2026-12-11", [1: "1", 2: ""]),
        ]
        let model = await sheet(alcohol, api)
        XCTAssertEqual(model.suggestions(for: alcohol.fields[1]), ["Пиво", "Вино"])
        XCTAssertTrue(model.suggestions(for: alcohol.fields[2]).isEmpty)
    }

    func testANewQuestionAppearsInTheOpenDaysAndKeepsWhatIsTyped() async {
        let changes = CategoryChanges()
        let model = await sheet(alcohol, StubMarkAPI(), changes: changes)
        model.toggle("2026-12-24")
        model.setValue("пиво", field: 2, on: "2026-12-24")
        changes.announce(habit(alcohol.fields + [Self.field(4, "С кем", .text)]))
        XCTAssertEqual(model.questions.map(\.name), ["Было", "Что", "Сколько", "С кем"])
        XCTAssertEqual(model.drafts["2026-12-24"]?.values[2], "пиво")
    }

    func testTakingAMarkOffDeletesEveryRecordOfTheMark() async {
        let api = StubMarkAPI()
        api.entries = [record(5, "2026-12-26", [1: "1"]), record(6, "2026-12-26", [1: "2"]), record(7, "2026-12-26", [1: "0"])]
        let model = await sheet(alcohol, api, days: ["2026-12-26"])
        XCTAssertEqual(model.otherRecords(on: "2026-12-26"), 1)
        await model.unmark("2026-12-26")
        XCTAssertEqual(api.deleted, [6, 5])
        XCTAssertTrue(model.markedDays.isEmpty)
        XCTAssertTrue(model.days.isEmpty)
        XCTAssertTrue(model.hasWritten)
    }

    func testAFailedRemovalKeepsTheMark() async {
        let api = StubMarkAPI()
        api.entries = [record(5, "2026-12-26", [1: "1"])]
        api.failingWrites = [1]
        let model = await sheet(alcohol, api, days: ["2026-12-26"])
        await model.unmark("2026-12-26")
        XCTAssertEqual(model.markedDays, ["2026-12-26"])
        XCTAssertNotNil(model.errorMessage)
    }

    func testAZeroThatWouldMakeTheDayCleanAndAWrongNumberAreNotSaved() async {
        let api = StubMarkAPI()
        let model = await sheet(alcohol, api)
        model.toggle("2026-12-24")
        XCTAssertNil(model.problem(on: "2026-12-24"), "a relapse needs no details")
        model.setValue("0", field: 1, on: "2026-12-24")
        XCTAssertFalse(model.canSave)
        model.setValue("2", field: 1, on: "2026-12-24")
        model.setValue("много", field: 3, on: "2026-12-24")
        XCTAssertEqual(model.problem(on: "2026-12-24"), "Проверьте «Сколько».")
        let saved = await model.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(api.writes, 0)
    }

    // MARK: A detail never makes the day clean

    private var socials: CategoryDTO {
        habit([Self.field(1, "Сколько длилось", .duration), Self.field(2, "Где", .text)])
    }

    func testADetailAloneOnAnOldEmptyRelapseBringsTheMarkOfATap() async {
        for (type, mark) in [(FieldTypeDTO.number, "1"), (.boolean, "true")] {
            let api = StubMarkAPI()
            api.entries = [record(5, "2026-12-26", [:])]
            let model = await sheet(habit([Self.field(1, "Было", type), Self.field(2, "Что", .text)]), api, days: ["2026-12-26"])
            model.setValue("пиво", field: 2, on: "2026-12-26")
            _ = await model.save()
            XCTAssertEqual(
                Set((api.updates.first?.payload.values ?? []).map { "\($0.fieldId)=\($0.value ?? "")" }), ["1=\(mark)", "2=пиво"]
            )
            XCTAssertEqual(model.markedDays, ["2026-12-26"])
        }
    }

    func testAnEmptiedAmountBesideAnUntickedBoxTicksTheBox() async {
        let api = StubMarkAPI()
        api.entries = [record(5, "2026-12-26", [1: "false", 2: "3"])]
        let model = await sheet(habit([Self.field(1, "Happened", .boolean), Self.field(2, "Сколько", .number)]), api, days: ["2026-12-26"])
        model.setValue("", field: 2, on: "2026-12-26")
        _ = await model.save()
        XCTAssertEqual(api.updates.first?.payload.values, [EntryValueDTO(fieldId: 1, value: "true")])
    }

    func testAHabitOfADurationAsksForItOnlyWhenADetailWouldMakeTheDayClean() async {
        let api = StubMarkAPI()
        api.relapseValues = []
        let model = await sheet(socials, api)
        model.toggle("2026-12-26")
        XCTAssertNil(model.problem(on: "2026-12-26"), "a day without details is a relapse as it is")
        model.setValue("YouTube", field: 2, on: "2026-12-26")
        XCTAssertEqual(model.problem(on: "2026-12-26"), "Укажите «Сколько длилось»: без этого день останется чистым.")
        XCTAssertFalse(model.canSave)
        model.setValue("0", field: 1, on: "2026-12-26")
        XCTAssertFalse(model.canSave)
        model.setValue("600", field: 1, on: "2026-12-26")
        XCTAssertTrue(model.canSave)
    }

    // MARK: Night, deleted fields, a save on its way

    func testAtNightTheLastDayIsTheServersToday() async {
        let api = StubMarkAPI()
        api.serverToday = "2026-12-26"
        let model = await sheet(alcohol, api)
        model.toggle("2026-12-27")
        XCTAssertTrue(model.days.isEmpty, "the server refuses a day that has not come yet")
        model.toggle("2026-12-26")
        _ = await model.save()
        XCTAssertEqual(api.relapses.map(\.day), ["2026-12-26"])
    }

    func testTheValueOfAFieldDeletedMeanwhileIsNotSentBack() async {
        let api = StubMarkAPI()
        api.entries = [record(5, "2026-12-26", [1: "1", 2: "пиво", 3: "2"])]
        let changes = CategoryChanges()
        let model = await sheet(alcohol, api, days: ["2026-12-26"], changes: changes)
        model.setValue("вино", field: 2, on: "2026-12-26")
        changes.announce(habit([alcohol.fields[0], alcohol.fields[2]]))
        XCTAssertFalse(model.isDirty, "nothing but the deleted field was changed")
        model.setValue("5", field: 3, on: "2026-12-26")
        _ = await model.save()
        XCTAssertEqual(api.updates.first?.payload.values, [EntryValueDTO(fieldId: 1, value: "1"), EntryValueDTO(fieldId: 3, value: "5")])
    }

    func testNothingChangesWhileTheDaysAreWritten() async {
        let api = StubMarkAPI()
        let model = await sheet(alcohol, api)
        model.toggle("2026-12-24")
        model.toggle("2026-12-25")
        api.duringWrite = {
            model.setValue("вино", field: 2, on: "2026-12-25")
            model.setNotes("бар", on: "2026-12-25")
            model.toggle("2026-12-26")
        }
        let saved = await model.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(api.relapses.map(\.day), ["2026-12-24", "2026-12-25"])
        XCTAssertTrue(api.updates.isEmpty)
        XCTAssertTrue(model.days.isEmpty)
    }

    func testARemovalCutShortLeavesTheDayOnARecordThatIsStillThere() async {
        let api = StubMarkAPI()
        api.entries = [record(5, "2026-12-26", [1: "1"]), record(6, "2026-12-26", [1: "2"])]
        api.failingWrites = [2]
        let model = await sheet(alcohol, api, days: ["2026-12-26"])
        XCTAssertEqual(model.drafts["2026-12-26"]?.entry?.id, 6)
        await model.unmark("2026-12-26")
        XCTAssertEqual(model.drafts["2026-12-26"]?.entry?.id, 5)
        XCTAssertNotNil(model.errorMessage)
    }

    func testOtherScreensHearOfWhatWasWrittenAndOnlyOfThat() async {
        let api = StubMarkAPI()
        let changes = CategoryChanges()
        var heard: [Int] = []
        let listening = changes.records.sink { heard.append($0) }
        defer { listening.cancel() }
        let model = await sheet(alcohol, api, changes: changes)
        model.toggle("2026-12-24")
        api.failingWrites = [1]
        _ = await model.save()
        XCTAssertEqual(heard, [])
        _ = await model.save()
        XCTAssertEqual(heard, [7])
        model.toggle("2026-12-24")
        await model.unmark("2026-12-24")
        XCTAssertEqual(heard, [7, 7])
    }

    func testAnUntickedBoxIsNoMarkButItsRecordIsTheOneChanged() async {
        let api = StubMarkAPI()
        api.entries = [record(5, "2026-12-26", [1: "false"])]
        let model = await sheet(habit([Self.field(1, "Сделано", .boolean)], avoid: false), api)
        XCTAssertTrue(model.markedDays.isEmpty)
        model.toggle("2026-12-26")
        model.setValue("true", field: 1, on: "2026-12-26")
        _ = await model.save()
        XCTAssertTrue(api.created.isEmpty)
        XCTAssertEqual(api.updates.map(\.id), [5])
        XCTAssertEqual(model.markedDays, ["2026-12-26"])
    }

    func testTheBoxOfARelapseIsNotAQuestion() async {
        let sweets = habit([Self.field(1, "Happened", .boolean), Self.field(2, "Что", .text)])
        let model = await sheet(sweets, StubMarkAPI())
        XCTAssertEqual(model.questions.map(\.id), [2])
    }

    func testAFutureDayCannotBeChosen() async {
        let model = await sheet(alcohol, StubMarkAPI(), days: ["2026-12-28"])
        model.toggle("2026-12-28")
        XCTAssertTrue(model.days.isEmpty)
    }

    func testWithoutTheRecordsNothingIsMarked() async {
        let api = StubMarkAPI()
        api.fetchError = APIClientError.timeout
        let model = await sheet(alcohol, api, days: ["2026-12-26"])
        guard case .failure = model.state else { return XCTFail("the failure must be on screen") }
        XCTAssertTrue(model.days.isEmpty)
        api.fetchError = nil
        await model.load()
        XCTAssertEqual(model.days, ["2026-12-26"], "the day asked for is chosen after the retry")
    }

    func testAHabitThatIsNotAvoidedIsRecordedWithItsValues() async {
        let api = StubMarkAPI()
        let crunches = habit([Self.field(1, "Quantity", .number, required: true), Self.field(2, "Leg up", .boolean)], avoid: false)
        let model = await sheet(crunches, api)
        model.toggle("2026-12-25")
        XCTAssertEqual(model.problem(on: "2026-12-25"), "Заполните: Quantity")
        model.setValue("40", field: 1, on: "2026-12-25")
        let saved = await model.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(api.created.map(\.entry), [EntryCreateDTO(categoryId: 7, entryDate: "2026-12-25", notes: nil, values: [
            EntryValueDTO(fieldId: 1, value: "40"), EntryValueDTO(fieldId: 2, value: "false"),
        ])])
        XCTAssertNotNil(api.created.first?.key ?? nil)
        XCTAssertTrue(api.updates.isEmpty)
        XCTAssertTrue(api.relapses.isEmpty)
    }

    func testATickHabitNeedsOnlyTheDay() async {
        let api = StubMarkAPI()
        let yoga = habit([Self.field(1, "Сделано", .boolean)], avoid: false)
        let model = await sheet(yoga, api)
        model.toggle("2026-12-25")
        XCTAssertTrue(model.canSave)
        _ = await model.save()
        XCTAssertEqual(api.created.first?.entry.values, [EntryValueDTO(fieldId: 1, value: "true")])
    }

    func testAChecklistDayGoesThroughItsOwnRequestAndKeepsTheNote() async {
        let api = StubMarkAPI()
        let vitamins = habit([Self.field(1, "D", .boolean), Self.field(2, "Mg", .boolean)], avoid: false, display: "checklist")
        let model = await sheet(vitamins, api)
        model.toggle("2026-12-25")
        XCTAssertFalse(model.canSave, "a list with nothing ticked is no mark")
        model.setValue("true", field: 2, on: "2026-12-25")
        model.setNotes("утром", on: "2026-12-25")
        _ = await model.save()
        XCTAssertEqual(api.checklists, [ChecklistUpsertDTO(categoryId: 7, entryDate: "2026-12-25", values: ["1": false, "2": true])])
        XCTAssertEqual(api.updates.first?.payload.notes, "утром")
        XCTAssertTrue(api.created.isEmpty)
    }
}
