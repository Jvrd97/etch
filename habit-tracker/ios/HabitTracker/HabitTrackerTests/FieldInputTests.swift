// [review:need-review] PHASE-03/335, PHASE-03/338, PHASE-03/339
// summary: tests of the shared input of a field (what is typed against what is stored, for every kind), of the search by name, of the rules of a relapse field, and of the editor of fields (whole set in one request, nothing lost, nothing doubled)
import XCTest
@testable import HabitTracker

private func field(
    _ id: Int, _ name: String, _ type: FieldTypeDTO, order: Int? = nil, options: String? = nil, unit: String? = nil,
    steps: [Double]? = nil
) -> FieldDTO {
    FieldDTO(
        id: id, name: name, fieldType: type, isRequired: false, defaultValue: nil, options: options, order: order ?? id,
        quickSteps: steps, unit: unit
    )
}

private func habit(
    _ fields: [FieldDTO], avoid: Bool = false, primary: Int? = nil, display: String = "form"
) -> CategoryDTO {
    CategoryDTO(
        id: 7, name: "Habit", icon: nil, color: nil, displayMode: display,
        streakMode: avoid ? CategoryDTO.avoidStreakMode : CategoryDTO.buildStreakMode, isActive: true, fields: fields,
        primaryFieldId: primary
    )
}

final class FieldInputValueTests: XCTestCase {
    func testADurationIsReadHoweverItIsTyped() {
        let read: [(String, String?)] = [
            ("45", "2700"), ("1,5", "90"), ("1:20", "4800"), ("0:01:05", "65"), ("1m", "60"), ("65 с", "65"),
            ("1 ч 5 мин", "3900"), ("2 часа", "7200"), ("0", "0"), (" ", ""), ("1.30", "5400"), ("1.5", "90"), ("1.75", "105"),
            ("1:75", nil), ("долго", nil), ("-5", nil), ("1 км", nil), ("5 5", nil), ("1:2:3:4", nil),
        ]
        for (typed, stored) in read {
            XCTAssertEqual(FieldInputValue.stored(typed, type: .duration), stored, "«\(typed)»")
        }
    }

    /// Whatever is typed, nothing here may trap: the form would be gone with the app.
    func testNoTextOverflowsADurationOrPassesForAnotherOne() {
        for typed in ["inf", "nan", "-inf", "1e300", "99999999999999999999", "9999999999999999:00", "40000000", "99999999999999999999:00"] {
            let kept = FieldInputValue.kept(typed, type: .duration)
            XCTAssertNil(FieldInputValue.stored(typed, type: .duration), "«\(typed)»")
            XCTAssertFalse(FieldInputValue.isValid(kept, type: .duration), "«\(kept)»")
            XCTAssertNil(FieldInputValue.wholeSeconds(kept), "«\(kept)»")
        }
        XCTAssertEqual(FieldInputValue.typed("1e300", type: .duration), "1e300", "a stored one opens as it is")
        XCTAssertEqual(FieldInputValue.kept("45", type: .duration), "2700")
        XCTAssertEqual(FieldInputValue.kept("долго", type: .duration), "долго")
    }

    @MainActor
    func testTheWheelOfMinutesKeepsHoursItCannotShow() {
        var turned: [Int] = []
        let wheels = TimeWheels(wheels: TimeWheels.Wheel.durationParts, values: [25, 0, 0]) { turned = $0 }
        let coordinator = wheels.makeCoordinator()
        let picker = UIPickerView()
        picker.dataSource = coordinator
        picker.delegate = coordinator
        picker.selectRow(23, inComponent: 0, animated: false)
        picker.selectRow(10, inComponent: 1, animated: false)
        coordinator.pickerView(picker, didSelectRow: 10, inComponent: 1)
        XCTAssertEqual(turned, [25, 10, 0])
        coordinator.pickerView(picker, didSelectRow: 23, inComponent: 0)
        XCTAssertEqual(turned.first, 23, "the wheel of hours itself was turned")
    }

    func testADefaultInWordsGoesInTheServersForm() {
        let plank = habit([
            field(1, "Подходы", .number),
            FieldDTO(id: 2, name: "Время", fieldType: .duration, isRequired: false, defaultValue: "1m", options: nil, order: 2),
        ])
        XCTAssertEqual(TodayQuickAdd.defaultValues(for: plank, except: 1), [2: "60"])
    }

    func testAStoredDurationOpensAsATextThatReadsBackAsItself() {
        for seconds in [0, 45, 60, 65, 2700, 3600, 4805, 90_000] {
            let typed = FieldInputValue.typed(String(seconds), type: .duration)
            XCTAssertEqual(FieldInputValue.stored(typed, type: .duration), String(seconds), "«\(typed)»")
        }
        XCTAssertEqual(FieldInputValue.typed("4800", type: .duration), "1:20")
        XCTAssertEqual(FieldInputValue.typed("1m", type: .duration), "1m", "an old value in words is not lost")
    }

    func testATimeOfDay() {
        let read: [(String, String?)] = [
            ("7:30", "07:30"), ("07.30", "07:30"), ("730", "07:30"), ("2146", "21:46"), ("7", "07:00"), ("23:59", "23:59"),
            ("24:00", nil), ("7:60", nil), ("2560", nil), ("утром", nil), ("", ""),
        ]
        for (typed, stored) in read {
            XCTAssertEqual(FieldInputValue.stored(typed, type: .time), stored, "«\(typed)»")
        }
    }

    func testNumbersAndMoments() {
        XCTAssertEqual(FieldInputValue.stored("2,5", type: .number), "2.5")
        XCTAssertEqual(FieldInputValue.stored("2,", type: .number), "2")
        XCTAssertNil(FieldInputValue.stored("две", type: .number))
        XCTAssertEqual(FieldInputValue.typed("2.5", type: .number), "2,5")
        XCTAssertEqual(FieldInputValue.stored("2026-12-27 7:30", type: .datetime), "2026-12-27T07:30")
        XCTAssertEqual(FieldInputValue.typed("2026-12-27T07:30", type: .datetime), "2026-12-27 07:30")
    }

    func testOnlyWhatTheServerCanStoreIsValid() {
        XCTAssertTrue(FieldInputValue.isValid("", type: .number), "an empty field is a field left out")
        XCTAssertTrue(FieldInputValue.isValid("19.24", type: .duration))
        XCTAssertFalse(FieldInputValue.isValid("1m", type: .duration))
        XCTAssertFalse(FieldInputValue.isValid("730", type: .time))
        XCTAssertTrue(FieldInputValue.isValid("07:30", type: .time))
        XCTAssertFalse(FieldInputValue.isValid("nan", type: .number))
        XCTAssertTrue(FieldInputValue.isValid("что угодно", type: .text))
    }

    func testARecordKeepsItsSeconds() {
        XCTAssertEqual(ValueText.value("65", type: .duration), "1 мин 5 с")
        XCTAssertEqual(ValueText.value("4800", type: .duration), "1 ч 20 мин")
        XCTAssertEqual(ValueText.value("0", type: .duration), "0 мин")
        XCTAssertEqual(ValueText.value("1m", type: .duration), "1m")
        XCTAssertEqual(ValueText.value("2026-12-27T07:30:00", type: .datetime), "07:30")
    }
}

final class HabitSearchTests: XCTestCase {
    func testTheCaseTheDotsAndTheOrderOfWordsDoNotMatter() {
        XCTAssertTrue(HabitSearch.matches("Morning Walk", "walk"))
        XCTAssertTrue(HabitSearch.matches("Morning Walk", " walk MOR "))
        XCTAssertTrue(HabitSearch.matches("Зелёный чай", "зеленый"))
        XCTAssertTrue(HabitSearch.matches("Зеленый чай", "зелёный"))
        XCTAssertFalse(HabitSearch.matches("Morning Walk", "walk run"))
    }

    func testAnEmptyQueryFindsEveryHabit() {
        XCTAssertTrue(HabitSearch.matches("Вода", "  "))
    }
}

final class FieldRulesTests: XCTestCase {
    private let what = field(1, "Что", .text)
    private let count = field(2, "Было", .number)
    private let box = field(3, "Сорвался", .boolean)

    func testTheRelapseFieldIsTheServersChoice() {
        XCTAssertEqual(FieldRules.relapseField(of: habit([what, count, box], avoid: true))?.id, 3, "a box before a count")
        XCTAssertEqual(FieldRules.relapseField(of: habit([what, count, box], avoid: true, primary: 2))?.id, 2)
        XCTAssertEqual(FieldRules.relapseField(of: habit([what, count], avoid: true, primary: 1))?.id, 2, "a text cannot hold it")
        XCTAssertNil(FieldRules.relapseField(of: habit([what], avoid: true)))
        XCTAssertNil(FieldRules.relapseField(of: habit([box])))
    }

    func testAHabitOfTextsIsNotOfferedAKindThatRewritesItsPast() {
        XCTAssertEqual(FieldRules.newKinds(for: habit([what], avoid: true)), [.text, .select, .time, .date])
        XCTAssertEqual(FieldRules.newKinds(for: habit([what, count], avoid: true)), FieldRules.kinds)
        XCTAssertEqual(FieldRules.newKinds(for: habit([what])), FieldRules.kinds)
        XCTAssertEqual(FieldRules.newKinds(for: habit([], avoid: true)), FieldRules.kinds, "empty records stay relapses")
    }

    func testWhichRecordIsARelapse() {
        func record(_ values: [Int: String]) -> EntryDTO {
            EntryDTO(id: 1, categoryId: 7, entryDate: "2026-12-27", values: values.map { EntryValueDTO(fieldId: $0.key, value: $0.value) })
        }
        let alcohol = habit([what, count, box], avoid: true)
        XCTAssertTrue(FieldRules.isRelapse(record([:]), of: alcohol))
        XCTAssertTrue(FieldRules.isRelapse(record([2: "2", 3: "false"]), of: alcohol))
        XCTAssertTrue(FieldRules.isRelapse(record([3: "true"]), of: alcohol))
        XCTAssertFalse(FieldRules.isRelapse(record([2: "0", 3: "false"]), of: alcohol))
        XCTAssertFalse(FieldRules.isRelapse(record([1: "пиво"]), of: alcohol))
        XCTAssertTrue(FieldRules.isRelapse(record([1: "пиво"]), of: habit([what], avoid: true)))
    }
}

@MainActor
final class FieldsEditorViewModelTests: XCTestCase {
    private final class StubAPI: FieldsEditorAPI {
        var current: [CategoryDTO]
        var entries: Result<[EntryDTO], Error> = .success([])
        var error: Error?
        private(set) var sent: [CategoryUpdateDTO] = []

        init(_ current: CategoryDTO) { self.current = [current] }

        func fetchCategories() async throws -> [CategoryDTO] { current }
        func fetchEntries(categoryId: Int?) async throws -> [EntryDTO] { try entries.get() }

        func updateCategory(id: Int, _ payload: CategoryUpdateDTO) async throws -> CategoryDTO {
            if let error { throw error }
            sent.append(payload)
            return current[0]
        }
    }

    private let water = habit([
        field(1, "Объём", .number, unit: "мл", steps: [250]), field(2, "Где", .select, options: #"["дом","офис"]"#),
    ])

    private func editor(_ category: CategoryDTO, _ api: StubAPI, changes: CategoryChanges? = nil) -> FieldsEditorViewModel {
        FieldsEditorViewModel(category: category, apiProvider: { api }, changes: changes ?? CategoryChanges())
    }

    func testANewFieldGoesWithTheOldOnesUntouched() async {
        let api = StubAPI(water)
        let changes = CategoryChanges()
        var announced: [Int] = []
        let listening = changes.changed.sink { announced.append($0.id) }
        defer { listening.cancel() }
        let model = editor(water, api, changes: changes)
        XCTAssertFalse(model.isChanged)
        model.add(.text)
        model.rows[2].name = " Заметка "

        let saved = await model.save()

        XCTAssertTrue(saved)
        XCTAssertEqual(api.sent.first?.fields, [
            FieldUpsertDTO(
                id: 1, name: "Объём", fieldType: .number, isRequired: false, defaultValue: nil, options: nil, order: 0,
                unit: "мл", quickSteps: [250]
            ),
            FieldUpsertDTO(
                id: 2, name: "Где", fieldType: .select, isRequired: false, defaultValue: nil, options: #"["дом","офис"]"#, order: 1,
                unit: nil, quickSteps: nil
            ),
            FieldUpsertDTO(
                id: nil, name: "Заметка", fieldType: .text, isRequired: false, defaultValue: nil, options: nil, order: 2,
                unit: nil, quickSteps: nil
            ),
        ])
        XCTAssertNil(api.sent.first?.name, "nothing but the fields is written")
        XCTAssertEqual(announced, [7])
    }

    func testAFieldAddedElsewhereMeanwhileIsKept() async {
        let api = StubAPI(water)
        let model = editor(water, api)
        model.rows[0].name = "Сколько"
        api.current = [habit(water.fields + [field(9, "С телефона", .text)])]
        let saved = await model.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(api.sent.first?.fields?.map(\.id), [1, 2, 9], "left out of the set it would be deleted with its values")
        XCTAssertEqual(api.sent.first?.fields?.first?.name, "Сколько")
    }

    /// The web splits the answers by commas: a list nobody touched goes back letter for letter.
    func testTheAnswersOfAListAreWrittenAsTheOthersReadThem() async {
        let mood = habit([
            field(1, "Настроение", .select, options: "плохо,средне,отлично"), field(2, "Объём", .select, options: #"["0,5 л","1 л"]"#),
        ])
        let api = StubAPI(mood)
        let model = editor(mood, api)
        model.rows[0].name = "Как день"
        _ = await model.save()
        XCTAssertEqual(api.sent.last?.fields?.map(\.options), ["плохо,средне,отлично", #"["0,5 л","1 л"]"#])

        model.rows[0].options += ", супер"
        model.rows[1].options += "\n2 л"
        model.add(.select)
        model.rows[2].name = "Где"
        model.rows[2].options = "дом, офис"
        _ = await model.save()
        XCTAssertEqual(api.sent.last?.fields?.map(\.options), ["плохо,средне,отлично,супер", #"["0,5 л","1 л","2 л"]"#, "дом,офис"])
    }

    func testWhatWasChangedElsewhereAndNotHereIsKept() async {
        let api = StubAPI(water)
        let model = editor(water, api)
        model.rows[1].name = "Место"
        api.current = [habit([
            field(1, "Объём", .number, unit: "л", steps: [0.5]), field(2, "Где", .select, options: "дом,офис,парк"),
        ])]
        _ = await model.save()
        let sent = api.sent.first?.fields
        XCTAssertEqual(sent?[0].unit, "л")
        XCTAssertEqual(sent?[0].quickSteps, [0.5])
        XCTAssertEqual(sent?[1].name, "Место")
        XCTAssertEqual(sent?[1].options, "дом,офис,парк")
    }

    func testASaveWhoseAnswerWasLostDoesNotAddTheFieldTwice() async {
        let api = StubAPI(water)
        let model = editor(water, api)
        model.add(.text)
        model.rows[2].name = "С кем"
        api.error = APIClientError.timeout
        _ = await model.save()
        api.error = nil
        api.current = [habit(water.fields + [field(9, "С кем", .text)])]
        _ = await model.save()
        XCTAssertEqual(api.sent.last?.fields?.map(\.id), [1, 2, 9])
    }

    func testTheLastFieldThatCanSayNoStaysAndClaimsOfCleanDaysAreCounted() async {
        let socials = habit([field(1, "Сколько", .duration), field(2, "Где", .text)], avoid: true)
        let api = StubAPI(socials)
        api.entries = .success([
            EntryDTO(id: 1, categoryId: 7, entryDate: "2026-12-25", values: [EntryValueDTO(fieldId: 2, value: "дом")]),
            EntryDTO(id: 2, categoryId: 7, entryDate: "2026-12-26", values: [
                EntryValueDTO(fieldId: 1, value: "0"), EntryValueDTO(fieldId: 2, value: "дом"),
            ]),
        ])
        let model = editor(socials, api)
        model.remove(model.rows[0])
        XCTAssertEqual(model.rows.count, 2)
        XCTAssertEqual(model.errorMessage, FieldsEditorViewModel.relapseFieldMessage)
        await model.countValues()
        XCTAssertEqual(model.lossText(model.rows[1]), "Вместе с полем пропадут его значения: 2. Чистых дней станет срывами: 1.")
    }

    func testAFieldDeletedElsewhereDoesNotComeBack() async {
        let api = StubAPI(water)
        let model = editor(water, api)
        model.rows[0].name = "Сколько"
        api.current = [habit([water.fields[0]])]
        _ = await model.save()
        XCTAssertEqual(api.sent.first?.fields?.map(\.id), [1])
    }

    func testOrderAndRemoval() async {
        let api = StubAPI(water)
        api.entries = .success([
            EntryDTO(id: 1, categoryId: 7, entryDate: "2026-12-26", values: [EntryValueDTO(fieldId: 2, value: "дом")]),
            EntryDTO(id: 2, categoryId: 7, entryDate: "2026-12-27", values: [EntryValueDTO(fieldId: 2, value: "")]),
        ])
        let model = editor(water, api)
        XCTAssertEqual(model.lossText(model.rows[1]), "Вместе с полем пропадут все его значения.")
        await model.countValues()
        XCTAssertEqual(model.lossText(model.rows[1]), "Вместе с полем пропадут его значения: 1.")
        XCTAssertNil(model.lossText(model.rows[0]))
        model.move(from: IndexSet(integer: 1), to: 0)
        XCTAssertTrue(model.isChanged)
        model.remove(model.rows[1])
        _ = await model.save()
        XCTAssertEqual(api.sent.first?.fields?.map(\.id), [2])
    }

    func testWhatCannotBeSavedIsSaidAndNotSent() async {
        let api = StubAPI(water)
        let model = editor(water, api)
        model.add(.text)
        XCTAssertEqual(model.problem(), "Назовите поле 3.")
        model.rows[2].name = "объем"
        XCTAssertEqual(model.problem(), "Поле «объем» уже есть.")
        model.rows[2].name = "Вкус"
        model.rows[1].options = " , "
        XCTAssertEqual(model.problem(), "Полю «Где» нужен хотя бы один вариант.")
        let saved = await model.save()
        XCTAssertFalse(saved)
        XCTAssertTrue(api.sent.isEmpty)
        XCTAssertNotNil(model.errorMessage)
    }

    func testTheFieldOfTheRelapseStaysAndKeepsItsPlace() async {
        let alcohol = habit([field(1, "Было", .number), field(2, "Что", .text)], avoid: true)
        let api = StubAPI(alcohol)
        let model = editor(alcohol, api)
        model.remove(model.rows[0])
        XCTAssertEqual(model.rows.count, 2)
        XCTAssertEqual(model.errorMessage, FieldsEditorViewModel.relapseFieldMessage)

        model.rows[1].name = "Что пил"
        _ = await model.save()
        XCTAssertNil(api.sent.last?.primaryFieldId, "the server picks the same field by itself")

        model.add(.boolean)
        model.rows[2].name = "С друзьями"
        _ = await model.save()
        XCTAssertEqual(api.sent.last?.primaryFieldId, 1, "a new box would take the relapses over")
    }

    func testAFailedSaveKeepsWhatWasTyped() async {
        let api = StubAPI(water)
        api.error = APIClientError.timeout
        let model = editor(water, api)
        model.rows[0].name = "Сколько"
        let saved = await model.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(model.rows[0].name, "Сколько")
        XCTAssertTrue(model.errorMessage?.hasPrefix(FieldsEditorViewModel.saveFailedMessage) == true)
    }

    func testTheUpdateIsWrittenInTheServersWords() throws {
        let update = CategoryUpdateDTO(name: nil, color: nil, icon: nil, displayMode: nil, fields: [
            FieldUpsertDTO(
                id: 1, name: "Объём", fieldType: .number, isRequired: false, defaultValue: nil, options: nil, order: 0,
                unit: "мл", quickSteps: [250]
            ),
        ], primaryFieldId: 1)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(update)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["fields", "primary_field_id"])
        let sent = try XCTUnwrap((json["fields"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(sent.keys), ["id", "name", "field_type", "is_required", "order", "unit", "quick_steps"])
    }
}
