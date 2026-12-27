// [review:need-review] PHASE-03/336
// [review:need-review] PHASE-03/327
// summary: tests of the refresh — the progress of the day, the words of the date, one number per day out of the table, bars, the charts overview (one read for every period, none on the way back from a chart), the bars of Today cards, and the groups of More
import XCTest
@testable import HabitTracker

private func field(_ id: Int, _ type: FieldTypeDTO, order: Int = 0) -> FieldDTO {
    FieldDTO(id: id, name: "f\(id)", fieldType: type, isRequired: false, defaultValue: nil, options: nil, order: order)
}

private func category(
    _ id: Int, _ name: String, fields: [FieldDTO] = [], avoid: Bool = false, active: Bool = true
) -> CategoryDTO {
    CategoryDTO(
        id: id, name: name, icon: nil, color: nil, displayMode: "form",
        streakMode: avoid ? CategoryDTO.avoidStreakMode : CategoryDTO.buildStreakMode, isActive: active, fields: fields
    )
}

private func entry(_ category: Int, _ values: [String?], field: Int = 1) -> EntryDTO {
    EntryDTO(id: category * 10, categoryId: category, entryDate: "2026-12-27", values: values.map { EntryValueDTO(fieldId: field, value: $0) })
}

private func day(_ date: String, _ cells: [TableCellDTO]) -> TableDayDTO { TableDayDTO(date: date, cells: cells) }

private func cell(_ category: Int, _ field: Int, _ value: String?, count: Int = 1) -> TableCellDTO {
    TableCellDTO(categoryId: category, fieldId: field, aggregatedValue: value, entryCount: count)
}

final class TodayProgressTests: XCTestCase {
    func testCountsHabitsWithARecordAndNamesTheRest() {
        let progress = TodayProgress(
            categories: [category(1, "Вода"), category(2, "Йога"), category(3, "Бег"), category(4, "Сон")],
            entries: [entry(1, ["2"])]
        )
        XCTAssertEqual(progress.done, 1)
        XCTAssertEqual(progress.total, 4)
        XCTAssertEqual(progress.line, "Осталось 3: Йога, Бег и ещё 1")
        XCTAssertEqual(progress.fraction, 0.25, accuracy: 0.001)
    }

    func testAnUntickedBoxIsNotDoneAndAPlainMarkIs() {
        let progress = TodayProgress(
            categories: [category(1, "Витамины"), category(2, "Зарядка")], entries: [entry(1, ["false"]), entry(2, [])]
        )
        XCTAssertEqual(progress.left, ["Витамины"])
    }

    func testAnAvoidCategoryIsNotExpectedToHaveARecord() {
        let progress = TodayProgress(categories: [category(1, "Сахар", avoid: true)], entries: [])
        XCTAssertEqual(progress.total, 0)
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertEqual(progress.line, "Привычек на сегодня нет")
    }

    func testEverythingDone() {
        XCTAssertEqual(TodayProgress(categories: [category(1, "Вода")], entries: [entry(1, ["2"])]).line, "Всё отмечено")
    }

    func testTheDateIsSaidAsPeopleSayIt() {
        XCTAssertEqual(TodayDateText.weekday("2026-12-27"), "Воскресенье")
        XCTAssertEqual(TodayDateText.dayMonth("2026-12-27"), "27 декабря")
        XCTAssertEqual(TodayDateText.dayMonth("не дата"), "не дата")
    }

    func testTheDeviceDayFollowsItsZone() {
        let lateEveningUTC = Date(timeIntervalSince1970: 1_798_412_400) // 2026-12-27 23:00 UTC
        XCTAssertEqual(DeviceDay.today(now: lateEveningUTC, timeZone: TimeZone(identifier: "UTC")!), "2026-12-27")
        XCTAssertEqual(DeviceDay.today(now: lateEveningUTC, timeZone: TimeZone(identifier: "Europe/Berlin")!), "2026-12-28")
    }
}

final class TrendTableTests: XCTestCase {
    private let table = TrendTable(TableResponseDTO(categories: [], days: [
        day("2026-12-25", [cell(1, 1, "2.5"), cell(2, 5, "true"), cell(2, 6, "true"), cell(3, 9, nil, count: 2)]),
        day("2026-12-27", [cell(1, 1, "4"), cell(2, 5, "false")]),
    ]))

    func testANumberFieldGivesItsValueAndAMissingDayIsAGap() {
        let water = category(1, "Вода", fields: [field(1, .number)])
        XCTAssertEqual(table.values(of: water, today: "2026-12-27", days: 3), [2.5, nil, 4])
    }

    func testTicksAreCountedAndAnUntickedDayIsAGap() {
        let vitamins = category(2, "Витамины", fields: [field(5, .boolean), field(6, .boolean, order: 1)])
        XCTAssertEqual(table.values(of: vitamins, today: "2026-12-27", days: 3), [2, nil, nil])
    }

    func testWithoutANumberOrABoxTheEntriesAreCounted() {
        let notes = category(3, "Заметки", fields: [field(9, .text)])
        XCTAssertEqual(table.values(of: notes, today: "2026-12-27", days: 3), [2, nil, nil])
    }

    func testCaptions() {
        XCTAssertEqual(TrendText.caption([2.5, nil, 4], average: .number), "2 из 3 дней · в среднем 3,3")
        XCTAssertEqual(TrendText.caption([1, nil], average: .none), "1 из 2 дней")
        XCTAssertEqual(TrendText.caption([2, nil, 2.4], average: .minutes), "2 из 3 дней · в среднем 2 мин 12 с")
        XCTAssertEqual(TrendText.caption([443.3], average: .minutes), "1 из 1 дней · в среднем 7 ч 23 мин")
        XCTAssertEqual(TrendText.caption([nil, nil], average: .number), "нет записей")
        XCTAssertEqual(TrendText.number(40), "40")
    }

    func testBarsScaleToTheTallestAndAFlatWindowDoesNotDivideByZero() {
        XCTAssertEqual(SparkBars.fractions([1, nil, 4]), [0.25, nil, 1])
        XCTAssertEqual(SparkBars.fractions([0, 0]), [0, 0])
        XCTAssertEqual(SparkBars.fractions([-1, 2]), [0, 1])
        XCTAssertEqual(SparkBars.fractions([]), [])
    }
}

@MainActor
final class ChartsViewModelTests: XCTestCase {
    private final class StubAPI: ChartsAPI {
        var tableReads: [(String, String)] = []
        var error: Error?

        func fetchCategories() async throws -> [CategoryDTO] {
            if let error { throw error }
            return [
                category(1, "Пусто", fields: [field(1, .number)]), category(2, "Вода", fields: [field(2, .number)]),
                category(3, "Старая", active: false),
            ]
        }

        func fetchTable(dateFrom: String, dateTo: String) async throws -> TableResponseDTO {
            tableReads.append((dateFrom, dateTo))
            return TableResponseDTO(categories: [], days: [day("2026-12-01", [cell(2, 2, "3")]), day("2026-12-27", [cell(2, 2, "1")])])
        }
    }

    func testFilledCategoriesComeFirstAndThePeriodSwitchAsksNothing() async {
        let api = StubAPI()
        let model = ChartsViewModel(apiProvider: { api }, today: { "2026-12-27" })

        await model.load()

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.rows.map(\.category.name), ["Вода", "Пусто"])
        XCTAssertEqual(model.rows[0].caption, "2 из 30 дней · в среднем 2")
        XCTAssertEqual(api.tableReads.map(\.0), ["2026-09-29"])

        model.period = .sevenDays
        XCTAssertEqual(model.rows[0].values.count, 7)
        XCTAssertEqual(model.rows[0].caption, "1 из 7 дней · в среднем 1")
        XCTAssertEqual(api.tableReads.count, 1)
    }

    /// The chart of a sleep habit takes its first time field: 23:10 has no average, the hours slept beside it do.
    func testAnAverageIsSaidOfTheFieldThatIsDrawn() {
        XCTAssertEqual(TrendTable.average(of: category(1, "Сон", fields: [field(1, .time), field(2, .duration)])), .none)
        XCTAssertEqual(TrendTable.average(of: category(1, "Планка", fields: [field(1, .duration)])), .minutes)
        XCTAssertEqual(TrendTable.average(of: category(1, "Бег", fields: [field(1, .time), field(2, .number)])), .number)
        XCTAssertEqual(TrendTable.average(of: category(1, "Йога", fields: [field(1, .boolean)])), .none)
    }

    func testAFailedFirstReadSaysSoAndALaterOneKeepsTheRows() async {
        let api = StubAPI()
        api.error = APIClientError.timeout
        let model = ChartsViewModel(apiProvider: { api }, today: { "2026-12-27" })
        await model.load()
        guard case .failure = model.state else { return XCTFail("the first failure must be on screen") }

        api.error = nil
        await model.load()
        api.error = APIClientError.timeout
        await model.load()

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.rows.count, 2)
    }

    func testComingBackFromAChartReadsNothingUntilSomethingIsWritten() async {
        let api = StubAPI()
        var today = "2026-12-27"
        let model = ChartsViewModel(apiProvider: { api }, today: { today })
        await model.appear()
        await model.appear()
        XCTAssertEqual(api.tableReads.count, 1)
        ServerWrites.note()
        await model.appear()
        XCTAssertEqual(api.tableReads.count, 2)
        today = "2026-12-28"
        await model.appear()
        XCTAssertEqual(api.tableReads.count, 3)
    }

    func testWithoutAServerTheScreenSaysWhereToSetIt() async {
        let model = ChartsViewModel(apiProvider: { nil }, today: { "2026-12-27" })
        await model.load()
        XCTAssertEqual(model.state, .failure(ChartsViewModel.notConfiguredMessage))
    }
}

final class MoreGroupTests: XCTestCase {
    func testEveryScreenStandsInExactlyOneGroup() {
        let listed = MoreGroup.allCases.flatMap(\.screens)
        XCTAssertEqual(listed.count, MoreDestination.allCases.count)
        XCTAssertEqual(Set(listed), Set(MoreDestination.allCases))
    }
}

@MainActor
final class TodayBarsTests: XCTestCase {
    private let water = category(1, "Вода", fields: [field(1, .number)])
    /// 2026-12-27 12:00 UTC.
    private let noon = Date(timeIntervalSince1970: 1_798_372_800)

    private func makeScreen(_ api: MockTodayAPI, store: CacheStore = InMemoryCacheStore()) -> TodayViewModel {
        api.categoriesResult = .success([water])
        api.tableResult = .success(TableResponseDTO(categories: [], days: [day("2026-12-27", [cell(1, 1, "2")])]))
        // Today's bar is the records on the phone, whatever the table said when it was read.
        api.entriesResult = .success([entry(1, ["2"])])
        return TodayViewModel(
            apiProvider: { api }, cacheStore: store, timeZone: TimeZone(identifier: "UTC")!, now: { [noon] in noon },
            usageReadLimit: .milliseconds(20)
        )
    }

    func testBarsComeWithTheLoadAndTodayStandsLast() async {
        let api = MockTodayAPI()
        let screen = makeScreen(api)
        await screen.load()
        XCTAssertEqual(screen.trends[1]?.count, TodayOrdering.trendDays)
        XCTAssertEqual(screen.trends[1]?.last, 2)
        await screen.loadTrendsIfMissing()
        XCTAssertEqual(api.tableRanges.count, 1)
    }

    func testASlowTableIsWaitedForAndNotAskedTwice() async {
        let api = MockTodayAPI()
        let screen = makeScreen(api)
        api.duringFetchTable = { try? await Task.sleep(for: .milliseconds(200)) }
        await screen.load()
        XCTAssertTrue(screen.trends.isEmpty, "the load does not wait for a slow table")
        await screen.loadTrendsIfMissing()
        XCTAssertEqual(api.tableRanges.count, 1)
        XCTAssertEqual(screen.trends[1]?.last, 2)
    }

    func testBarsOfAnotherServerAreNotShown() async {
        var server = "a"
        let api = MockTodayAPI()
        let screen = makeScreen(api, store: ServerScopedCacheStore(base: InMemoryCacheStore(), server: { server }))
        await screen.load()
        XCTAssertFalse(screen.trends.isEmpty)
        server = "b"
        api.tableResult = .failure(APIClientError.timeout)
        await screen.load()
        XCTAssertTrue(screen.trends.isEmpty)
    }
}

final class ValueTextTests: XCTestCase {
    private func field(_ id: Int, _ name: String, _ type: FieldTypeDTO) -> FieldDTO {
        FieldDTO(id: id, name: name, fieldType: type, isRequired: false, defaultValue: nil, options: nil, order: id)
    }

    func testAnyScreenReadsAValueTheSameWay() {
        let category = CategoryDTO(
            id: 1, name: "Вода", icon: nil, color: nil, displayMode: "form", isActive: true,
            fields: [field(1, "Литры", .number), field(2, "Утром", .boolean)]
        )
        let entry = EntryDTO(id: 1, categoryId: 1, entryDate: "2026-12-27", values: [
            EntryValueDTO(fieldId: 1, value: "1.97"), EntryValueDTO(fieldId: 2, value: "false"), EntryValueDTO(fieldId: 9, value: "старое"),
        ])
        XCTAssertEqual(EntrySummary.line(for: entry, category: category), "Литры: 1,97, Утром: нет, старое")
        XCTAssertEqual(QuickMarkWording.formatTotal(1.97), "1,97")
        XCTAssertEqual(QuickMarkWording.formatTotal(0.1 + 0.2), "0,3")
        XCTAssertEqual(QuickMarkWording.formatTotal(nil), "")
        XCTAssertEqual(PlanFactLogic.valueText(fieldType: "number", raw: "7.4", unit: "км"), "7,4 км")
        XCTAssertEqual(PlanFactLogic.valueText(fieldType: "text", raw: "7.4", unit: nil), "7.4", "a text stays as it was written")
        XCTAssertEqual(DayFormat.title(of: "2026-12-24"), "24 декабря, чт")
    }

    func testDaysAndQuartersAreWrittenInWords() throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        XCTAssertEqual(ValueText.span("2026-12-20", "2026-12-26", today: "2026-12-27"), "20 дек — 26 дек")
        XCTAssertEqual(ValueText.span("2025-12-28", "2026-01-03", today: "2026-01-04"), "28 дек 2025 — 3 янв")
        XCTAssertEqual(ValueText.quarter("2026-Q4"), "4-й квартал 2026")
        XCTAssertEqual(ValueText.quarter("скоро"), "скоро", "an unknown code is shown as it came")
        XCTAssertEqual(ValueText.moment("2026-12-26T23:40:00Z", today: "2026-12-27", in: berlin), "27 дек, вс, 00:40")
        XCTAssertEqual(ValueText.moment("2026-12-26T23:40:00.123456Z", today: "2026-12-27", in: berlin), "27 дек, вс, 00:40")
        XCTAssertEqual(ValueText.moment("2026-12-26T23:40:00", today: "2026-12-27", in: berlin), "26 дек, сб", "no zone — no clock to promise")
    }

    func testTheOfflineLineSpeaksRussian() {
        XCTAssertTrue(OfflineBanner.caption(for: Date()).hasPrefix("Нет связи · данные: сегодня"), OfflineBanner.caption(for: Date()))
    }
}
