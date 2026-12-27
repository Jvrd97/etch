// [review:need-review] PHASE-03/328
// summary: tests of the workout of the day — wire format of the five calls, the model (load, old server, proposal and its failure, sets sent as a whole list and kept while offline, finish only after the sets arrived, a stepped day), the draft and its checks, the words of the card
import XCTest
@testable import HabitTracker

@MainActor
private final class FakeWorkoutAPI: WorkoutPlanAPI {
    var day: Result<WorkoutPlanDayDTO, Error> = .success(WorkoutPlanDayDTO(date: "2026-12-27", plan: nil, allowedExercises: []))
    var answer: Result<WorkoutPlanDTO, Error> = .failure(APIClientError.invalidResponse)
    var progressError: Error?
    var beforeProgressAnswer: (() -> Void)?
    private(set) var asks: [WorkoutProposeDTO] = []
    private(set) var statuses: [WorkoutStatus] = []
    private(set) var progress: [[Int]] = []
    private(set) var writes: [WorkoutPlanWriteDTO] = []
    private(set) var log: [String] = []

    func fetchWorkoutPlan(date: String) async throws -> WorkoutPlanDayDTO {
        log.append("get \(date)")
        return try day.get()
    }

    func proposeWorkout(date: String, _ ask: WorkoutProposeDTO) async throws -> WorkoutPlanDTO {
        asks.append(ask)
        return try answer.get()
    }

    func saveWorkoutPlan(date: String, _ plan: WorkoutPlanWriteDTO) async throws -> WorkoutPlanDTO {
        writes.append(plan)
        return try answer.get()
    }

    func setWorkoutStatus(date: String, _ status: WorkoutStatus) async throws -> WorkoutPlanDTO {
        log.append("status \(status.rawValue)")
        statuses.append(status)
        var plan = try answer.get()
        plan.status = status
        return plan
    }

    func putWorkoutProgress(date: String, doneSets: [Int]) async throws -> WorkoutPlanDTO {
        log.append("progress \(doneSets)")
        progress.append(doneSets)
        beforeProgressAnswer?()
        await Task.yield()
        if let progressError { throw progressError }
        var plan = try answer.get()
        for index in doneSets.indices { plan.exercises[index].doneSets = doneSets[index] }
        return plan
    }
}

private func makePlan(_ status: WorkoutStatus, done: [Int] = [0, 0], date: String = "2026-12-27") -> WorkoutPlanDTO {
    WorkoutPlanDTO(
        date: date, status: status, source: "ai", title: "Спина и корпус", minutes: 45, why: "Спал хорошо", rir: "2",
        volumeFactor: 1,
        exercises: [
            WorkoutExerciseDTO(name: "Подтягивания", pattern: .pull, sets: 4, reps: "6-8", weightKg: nil, note: nil, doneSets: done[0]),
            WorkoutExerciseDTO(name: "Планка", pattern: .core, sets: 3, reps: "40 сек", weightKg: nil, note: nil, doneSets: done[1]),
        ],
        excluded: [], gates: []
    )
}

@MainActor
final class WorkoutPlanViewModelTests: XCTestCase {
    private let day = "2026-12-27"

    private func makeModel(_ api: FakeWorkoutAPI, plan: WorkoutPlanDTO?) async -> WorkoutPlanViewModel {
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: plan, allowedExercises: []))
        if let plan { api.answer = .success(plan) }
        let model = WorkoutPlanViewModel(apiProvider: { api })
        await model.show(date: day)
        return model
    }

    func testAnOlderServerHidesTheFeature() async {
        let api = FakeWorkoutAPI()
        api.day = .failure(APIClientError.unexpectedStatus(404))
        let model = WorkoutPlanViewModel(apiProvider: { api })
        await model.show(date: day)
        XCTAssertEqual(model.state, .unsupported)
    }

    func testAFailedRereadKeepsThePlanOnScreen() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.day = .failure(APIClientError.timeout)
        await model.show(date: day)
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.plan?.title, "Спина и корпус")
        XCTAssertNotNil(model.message)
    }

    func testProposalSendsTrimmedWishAndOmitsAnEmptyOne() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: nil)
        api.answer = .success(makePlan(.proposed))
        await model.propose(wish: "  спина ", minutes: 45)
        await model.propose(wish: "  ", minutes: nil)
        XCTAssertEqual(api.asks, [WorkoutProposeDTO(wish: "спина", minutes: 45), WorkoutProposeDTO(wish: nil, minutes: nil)])
        XCTAssertEqual(model.plan?.status, .proposed)
        XCTAssertFalse(model.isProposing)
    }

    func testAFailedProposalKeepsTheEarlierOne() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.proposed))
        api.answer = .failure(APIClientError.unexpectedStatus(502))
        await model.propose(wish: "", minutes: nil)
        XCTAssertEqual(model.plan, makePlan(.proposed))
        XCTAssertEqual(model.message, "AI ответил неудачно. Попробуйте ещё раз.")
        XCTAssertFalse(model.isProposing)
    }

    func testTapFillsUpToTheDotAndTakesTheLastOneBack() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        await model.tapSet(exercise: 0, number: 3)
        XCTAssertEqual(model.plan?.exercises[0].doneSets, 3)
        await model.tapSet(exercise: 0, number: 3)
        XCTAssertEqual(model.plan?.exercises[0].doneSets, 2)
        await model.tapSet(exercise: 1, number: 1)
        XCTAssertEqual(api.progress, [[3, 0], [2, 0], [2, 1]])
        XCTAssertFalse(model.hasUnsentSets)
    }

    func testOnlyAnAcceptedPlanCanBeTicked() async {
        let api = FakeWorkoutAPI()
        for status in [WorkoutStatus.proposed, .done, .skipped] {
            let model = await makeModel(api, plan: makePlan(status))
            await model.tapSet(exercise: 0, number: 1)
        }
        XCTAssertEqual(api.progress, [])
    }

    func testSetsTickedOfflineStayAndGoOutOnTheNextRead() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = APIClientError.transport(code: -1009)
        await model.tapSet(exercise: 0, number: 2)
        XCTAssertEqual(model.plan?.exercises[0].doneSets, 2)
        XCTAssertTrue(model.hasUnsentSets)
        XCTAssertEqual(model.message, WorkoutFormat.progressWaitsMessage)

        api.progressError = nil
        // The server still answers with zero sets: the ticks on screen are newer.
        await model.show(date: day)
        XCTAssertEqual(model.plan?.exercises[0].doneSets, 2)
        XCTAssertEqual(api.progress.last, [2, 0])
        XCTAssertFalse(model.hasUnsentSets)
        XCTAssertNil(model.message)
    }

    func testATickMadeDuringASendGoesOutAfterIt() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        var second: Task<Void, Never>?
        api.beforeProgressAnswer = { [weak api] in
            api?.beforeProgressAnswer = nil
            second = Task { await model.tapSet(exercise: 1, number: 2) }
        }
        await model.tapSet(exercise: 0, number: 1)
        await second?.value
        XCTAssertEqual(api.progress.last, [1, 2])
        XCTAssertEqual(model.plan?.exercises.map(\.doneSets), [1, 2])
        XCTAssertFalse(model.hasUnsentSets)
    }

    func testFinishSendsTheSetsBeforeTheEnd() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted, done: [1, 0]))
        await model.finish(markAll: true)
        XCTAssertEqual(api.log.suffix(2), ["progress [4, 3]", "status done"])
        XCTAssertEqual(model.plan?.status, .done)
    }

    func testFinishStopsWhenTheSetsDidNotArrive() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = APIClientError.timeout
        await model.finish(markAll: true)
        XCTAssertEqual(api.statuses, [])
        XCTAssertEqual(model.plan?.status, .accepted)
        XCTAssertTrue(model.hasUnsentSets)
    }

    func testTicksOfAPlanReplacedElsewhereAreDropped() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = APIClientError.timeout
        await model.tapSet(exercise: 0, number: 2)
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: makePlan(.done, done: [4, 3]), allowedExercises: []))
        await model.show(date: day)
        XCTAssertEqual(model.plan?.exercises.map(\.doneSets), [4, 3])
        XCTAssertFalse(model.hasUnsentSets)
    }

    func testAnotherDayStartsClean() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.day = .success(WorkoutPlanDayDTO(date: "2026-12-28", plan: nil, allowedExercises: []))
        await model.show(date: "2026-12-28")
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.date, "2026-12-28")
        XCTAssertEqual(model.state, .loaded)
    }

    func testARefusedSaveReportsAndKeepsThePlan() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.answer = .failure(APIClientError.unexpectedStatus(422))
        let isSaved = await model.save(WorkoutDraft(plan: makePlan(.accepted)))
        XCTAssertFalse(isSaved)
        XCTAssertEqual(model.plan, makePlan(.accepted))
        XCTAssertNotNil(model.message)
        XCTAssertFalse(model.isSaving)
    }
}

final class WorkoutDraftTests: XCTestCase {
    func testDraftKeepsThePlanAndReadsAWeightWithAComma() {
        var draft = WorkoutDraft(plan: makePlan(.proposed))
        draft.lines[0].weight = "7,5"
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.payload.exercises.map(\.name), ["Подтягивания", "Планка"])
        XCTAssertEqual(draft.payload.exercises.map(\.weightKg), [7.5, nil])
        XCTAssertEqual(draft.payload.minutes, 45)
    }

    func testDraftNamesWhatIsMissing() {
        var draft = WorkoutDraft(plan: nil)
        XCTAssertEqual(draft.problem, "Добавьте хотя бы одно упражнение")
        draft.add(WorkoutMovementDTO(name: "Бег", pattern: .run))
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.lines[0].sets, 1)
        draft.lines[0].weight = "много"
        XCTAssertEqual(draft.problem, "Бег: вес — это число")
        draft.lines[0].weight = ""
        draft.lines[0].reps = " "
        XCTAssertEqual(draft.problem, "Бег: сколько повторов?")
        draft.title = " "
        XCTAssertEqual(draft.problem, "Назовите тренировку")
    }

    func testWordsOfTheCard() {
        XCTAssertEqual(WorkoutFormat.name("тяга гантели"), "Тяга гантели")
        XCTAssertEqual(WorkoutFormat.reserve("RIR 1-2"), "запас повторов 1-2")
        XCTAssertNil(WorkoutFormat.reserve(""))
        XCTAssertEqual(WorkoutFormat.cardLine(nil), "Плана на этот день нет")
        XCTAssertEqual(WorkoutFormat.cardLine(makePlan(.proposed)), "AI предлагает · 45 мин · 2 упражнения")
        XCTAssertEqual(WorkoutFormat.cardLine(makePlan(.accepted, done: [2, 1])), "45 мин · подходы 3 из 7")
        XCTAssertEqual(WorkoutFormat.line(sets: 3, reps: "8-10", weightKg: 42.5), "3 × 8-10 · 42,5 кг")
        XCTAssertEqual(WorkoutFormat.line(sets: 3, reps: "8-10", weightKg: nil), "3 × 8-10")
    }
}

final class WorkoutPlanAPIClientTests: XCTestCase {
    private static let plan = """
    {"date":"2026-12-27","status":"accepted","source":"ai","title":"Спина","minutes":40,"why":"","rir":"2-3","volume_factor":0.8,
     "exercises":[{"name":"Тяга","pattern":"pull","sets":3,"reps":"8","weight_kg":40.5,"note":null,"done_sets":1}],
     "excluded":[{"exercise":"Жим","gate":"complaint","reason":"плечо"}],
     "gates":[{"code":"volume","reason":"потолок недели"}],"updated_at":"2026-12-27T10:00:00Z"}
    """

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    private func client(answer: String, seen: @escaping (URLRequest) -> Void) -> APIClient {
        MockURLProtocol.requestHandler = { request in
            seen(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(answer.utf8))
        }
        return APIClient(
            baseURL: URL(string: "http://localhost:8000")!, apiKeyProvider: { "secret" }, session: MockURLProtocol.makeSession()
        )
    }

    func testReadDecodesThePlanAndTheAllowedMovements() async throws {
        var path: String?
        let api = client(answer: """
        {"date":"2026-12-27","plan":\(Self.plan),"allowed_exercises":[{"name":"Планка","pattern":"core"}]}
        """) { path = $0.url?.path }
        let day = try await api.fetchWorkoutPlan(date: "2026-12-27")
        XCTAssertEqual(path, "/api/v1/training/plan/2026-12-27")
        XCTAssertEqual(day.plan?.exercises.first?.weightKg, 40.5)
        XCTAssertEqual(day.plan?.volumeFactor, 0.8)
        XCTAssertEqual(day.plan?.doneSets, 1)
        XCTAssertEqual(day.allowedExercises, [WorkoutMovementDTO(name: "Планка", pattern: .core)])
    }

    func testADayWithoutAPlanDecodes() async throws {
        let api = client(answer: #"{"date":"2026-12-27","plan":null,"allowed_exercises":[]}"#) { _ in }
        let day = try await api.fetchWorkoutPlan(date: "2026-12-27")
        XCTAssertNil(day.plan)
    }

    func testWritesGoToTheirOwnPaths() async throws {
        var calls: [String] = []
        let api = client(answer: Self.plan) { calls.append("\($0.httpMethod ?? "") \($0.url?.path ?? "")") }
        _ = try await api.proposeWorkout(date: "2026-12-27", WorkoutProposeDTO(wish: "спина", minutes: 40))
        _ = try await api.saveWorkoutPlan(date: "2026-12-27", WorkoutDraft(plan: makePlan(.accepted)).payload)
        _ = try await api.setWorkoutStatus(date: "2026-12-27", .done)
        _ = try await api.putWorkoutProgress(date: "2026-12-27", doneSets: [2])
        XCTAssertEqual(calls, [
            "POST /api/v1/training/plan/2026-12-27/propose",
            "PUT /api/v1/training/plan/2026-12-27",
            "POST /api/v1/training/plan/2026-12-27/status",
            "PUT /api/v1/training/plan/2026-12-27/progress",
        ])
    }

    func testBodiesAreSnakeCase() throws {
        let body = try APIJSONCoding.makeEncoder().encode(WorkoutProgressDTO(doneSets: [1, 2]))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"done_sets":[1,2]}"#)
    }
}
