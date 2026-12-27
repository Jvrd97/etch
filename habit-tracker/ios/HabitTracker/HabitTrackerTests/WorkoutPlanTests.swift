// [review:need-review] PHASE-03/328
// summary: round 4 — an own plan of an empty day is saved, dropped ticks are named, an ask and its re-read belong to one server
// summary: round 3 — a plan nobody saw is not closed, two tabs of one day know the same sets, ticks belong to the server they were made on, a tick made during a refused send still goes out
// summary: round 2 — slow answers (a stepped day, a read older than a write, a proposal of another day), a cut proposal, ticks sent before any other write, ticks of another list or of another day, one store of ticks for every screen, the day held by an open sheet, what is not read again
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
    private(set) var progressDates: [String] = []
    private(set) var writes: [WorkoutPlanWriteDTO] = []
    private(set) var log: [String] = []
    /// Answers of single dates; a date not named here gets `day`.
    var days: [String: WorkoutPlanDayDTO] = [:]
    /// Run once inside the next read or ask, after its answer is fixed and before it returns: a slow server.
    var duringFetch: (@MainActor () async -> Void)?
    var duringPropose: (@MainActor () async -> Void)?

    func fetchWorkoutPlan(date: String) async throws -> WorkoutPlanDayDTO {
        log.append("get \(date)")
        let result = days[date].map { .success($0) } ?? day
        if let hook = duringFetch {
            duringFetch = nil
            await hook()
        }
        return try result.get()
    }

    func proposeWorkout(date: String, _ ask: WorkoutProposeDTO) async throws -> WorkoutPlanDTO {
        asks.append(ask)
        let result = answer
        if let hook = duringPropose {
            duringPropose = nil
            await hook()
        }
        return try result.get()
    }

    func saveWorkoutPlan(date: String, _ plan: WorkoutPlanWriteDTO) async throws -> WorkoutPlanDTO {
        log.append("save")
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
        progressDates.append(date)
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
    private let nextDay = "2026-12-28"
    private let offline = APIClientError.transport(code: -1009)

    private func makeModel(
        _ api: FakeWorkoutAPI, plan: WorkoutPlanDTO?, store: WorkoutStore? = nil, server: @escaping () -> String = { "one" }
    ) async -> WorkoutPlanViewModel {
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: plan, allowedExercises: []))
        if let plan { api.answer = .success(plan) }
        let model = WorkoutPlanViewModel(apiProvider: { api }, store: store ?? WorkoutStore(), server: server)
        await model.show(date: day)
        return model
    }

    func testAnOlderServerHidesTheFeature() async {
        let api = FakeWorkoutAPI()
        api.day = .failure(APIClientError.unexpectedStatus(404))
        let model = WorkoutPlanViewModel(apiProvider: { api }, store: WorkoutStore())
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
        XCTAssertEqual(model.message, APIClientError.timeout.userMessage)

        api.day = .success(WorkoutPlanDayDTO(date: day, plan: makePlan(.accepted), allowedExercises: []))
        await model.show(date: day)
        XCTAssertNil(model.message, "a read that works takes back the line of the one that failed")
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

    // MARK: Slow answers

    func testTheAnswerOfADayLeftBehindDoesNotReplaceTheOneOnScreen() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: nil)
        api.days = [
            day: WorkoutPlanDayDTO(date: day, plan: makePlan(.accepted), allowedExercises: [WorkoutMovementDTO(name: "Бег", pattern: .run)]),
            nextDay: WorkoutPlanDayDTO(date: nextDay, plan: nil, allowedExercises: []),
        ]
        api.duringFetch = { [nextDay] in await model.show(date: nextDay) }
        await model.show(date: day)
        XCTAssertEqual(model.date, nextDay)
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.allowed, [])
        XCTAssertEqual(model.state, .loaded)
    }

    func testThePlanOfTheOldDayLeavesTheScreenBeforeTheNewAnswer() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        var seen: (WorkoutPlanDTO?, WorkoutPlanViewModel.LoadState)?
        api.duringFetch = { seen = (model.plan, model.state) }
        await model.show(date: nextDay)
        XCTAssertNil(seen?.0)
        XCTAssertEqual(seen?.1, .loading)
    }

    func testAReadOlderThanAWriteDoesNotUndoIt() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.proposed))
        api.duringFetch = { await model.accept() }
        await model.show(date: day)
        XCTAssertEqual(model.plan?.status, .accepted)
    }

    func testAProposalOfAnotherDayIsNotShownAndASecondAskIsNotMade() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: nil)
        api.answer = .success(makePlan(.proposed))
        api.duringPropose = { [day, nextDay] in
            await model.show(date: nextDay)
            XCTAssertFalse(model.isProposing)
            await model.show(date: day)
            XCTAssertTrue(model.isProposing, "the ask of this day is still on its way")
            await model.propose(wish: "ещё раз", minutes: nil)
            await model.show(date: nextDay)
        }
        await model.propose(wish: "", minutes: nil)
        XCTAssertEqual(api.asks.count, 1)
        XCTAssertNil(model.plan)
        await model.show(date: day)
        XCTAssertFalse(model.isProposing)
    }

    // MARK: A cut link

    func testAProposalFinishedWithoutUsIsReadAndNoErrorIsShown() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: nil)
        api.answer = .failure(APIClientError.transport(code: -1005))
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: makePlan(.proposed), allowedExercises: []))
        await model.propose(wish: "", minutes: nil)
        XCTAssertEqual(model.plan?.status, .proposed)
        XCTAssertNil(model.message)
        XCTAssertFalse(model.isProposing)
    }

    func testAProposalNotReadyAfterTheCutSaysSoUntilThePlanComes() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: nil)
        api.answer = .failure(APIClientError.timeout)
        await model.propose(wish: "", minutes: nil)
        XCTAssertEqual(model.message, WorkoutFormat.proposalCutMessage)

        api.day = .success(WorkoutPlanDayDTO(date: day, plan: makePlan(.proposed), allowedExercises: []))
        await model.show(date: day)
        XCTAssertEqual(model.plan?.status, .proposed)
        XCTAssertNil(model.message)
    }

    // MARK: Ticks that wait

    func testWaitingTicksGoOutBeforeAnEditOrASkip() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = offline
        await model.tapSet(exercise: 0, number: 3)

        let isSavedOffline = await model.save(WorkoutDraft(plan: makePlan(.accepted)))
        XCTAssertFalse(isSavedOffline)
        await model.skip()
        XCTAssertEqual(api.writes, [])
        XCTAssertEqual(api.statuses, [])
        XCTAssertEqual(model.message, WorkoutFormat.progressWaitsMessage)
        XCTAssertEqual(model.plan?.exercises[0].doneSets, 3)

        api.progressError = nil
        let isSaved = await model.save(WorkoutDraft(plan: makePlan(.accepted)))
        XCTAssertTrue(isSaved)
        XCTAssertEqual(api.log.suffix(2), ["progress [3, 0]", "save"])
    }

    func testTicksDoNotMoveToAnotherMovement() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = offline
        await model.tapSet(exercise: 0, number: 4)

        var replaced = makePlan(.accepted)
        replaced.exercises[0].name = "Приседания"
        api.progressError = nil
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: replaced, allowedExercises: []))
        let sentBefore = api.progress.count
        await model.show(date: day)
        XCTAssertEqual(model.plan, replaced)
        XCTAssertFalse(model.hasUnsentSets)
        XCTAssertEqual(api.progress.count, sentBefore)
    }

    func testRefusedTicksAreDroppedAndThePlanIsReadAgain() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = APIClientError.unexpectedStatus(422)
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: makePlan(.accepted, done: [1, 1]), allowedExercises: []))
        await model.tapSet(exercise: 0, number: 4)
        XCTAssertFalse(model.hasUnsentSets)
        XCTAssertEqual(model.plan?.exercises.map(\.doneSets), [1, 1])
        XCTAssertEqual(model.message, WorkoutFormat.progressRefusedMessage)
    }

    func testTicksOfYesterdayGoOutWhileTodayIsOnScreen() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = offline
        await model.tapSet(exercise: 0, number: 2)
        api.progressError = nil
        api.days = [nextDay: WorkoutPlanDayDTO(date: nextDay, plan: nil, allowedExercises: [])]
        await model.show(date: nextDay)
        XCTAssertEqual(api.progressDates.last, day)
        XCTAssertEqual(api.progress.last, [2, 0])
        XCTAssertNil(model.plan, "yesterday's answer does not land on today")
        XCTAssertNil(model.message)
    }

    func testTicksOfYesterdayAreDroppedWhenItsPlanWasReplaced() async {
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let model = await makeModel(api, plan: makePlan(.accepted), store: store)
        api.progressError = offline
        await model.tapSet(exercise: 0, number: 2)
        api.progressError = nil
        let sentBefore = api.progress.count
        api.days = [
            day: WorkoutPlanDayDTO(date: day, plan: makePlan(.done), allowedExercises: []),
            nextDay: WorkoutPlanDayDTO(date: nextDay, plan: nil, allowedExercises: []),
        ]
        await model.show(date: nextDay)
        XCTAssertEqual(api.progress.count, sentBefore)
        XCTAssertTrue(store.waiting.isEmpty)
    }

    func testTicksOutliveTheScreenThatMadeThem() async {
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let first = await makeModel(api, plan: makePlan(.accepted), store: store)
        api.progressError = offline
        await first.tapSet(exercise: 0, number: 2)
        // The lock took the screens away; the new ones start from the server.
        api.progressError = nil
        let second = await makeModel(api, plan: makePlan(.accepted), store: store)
        XCTAssertEqual(second.plan?.exercises[0].doneSets, 2)
        XCTAssertEqual(api.progress.last, [2, 0])
        XCTAssertTrue(store.waiting.isEmpty)
    }

    // MARK: A plan replaced elsewhere

    /// The plan on the server is another one, and it refuses the ticks of the one on screen.
    private func makeModelBehindTheServer(_ api: FakeWorkoutAPI) async -> WorkoutPlanViewModel {
        let model = await makeModel(api, plan: makePlan(.accepted))
        var replaced = makePlan(.accepted)
        replaced.exercises[0].name = "Приседания"
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: replaced, allowedExercises: []))
        api.progressError = APIClientError.unexpectedStatus(422)
        return model
    }

    func testTheOwnVersionOfAnEmptyDayIsSaved() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: nil)
        api.answer = .success(makePlan(.accepted))
        var draft = WorkoutDraft(plan: nil)
        draft.add(WorkoutMovementDTO(name: "Бег", pattern: .run))
        let isSaved = await model.save(draft)
        XCTAssertTrue(isSaved)
        XCTAssertEqual(api.writes, [draft.payload])
        XCTAssertEqual(model.plan?.status, .accepted)
        XCTAssertNil(model.message)
    }

    func testAnEditOfAWorkoutFinishedElsewhereSaysSoAndShowsIt() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.answer = .failure(APIClientError.unexpectedStatus(409))
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: makePlan(.done, done: [4, 3]), allowedExercises: []))
        let isSaved = await model.save(WorkoutDraft(plan: makePlan(.accepted)))
        XCTAssertFalse(isSaved)
        XCTAssertEqual(model.message, WorkoutFormat.finishedElsewhereMessage)
        XCTAssertEqual(model.plan?.status, .done)
    }

    func testTicksDroppedByAReadOfAnotherPlanAreNotDroppedInSilence() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = offline
        await model.tapSet(exercise: 0, number: 2)
        XCTAssertEqual(model.message, WorkoutFormat.progressWaitsMessage)

        var replaced = makePlan(.accepted)
        replaced.exercises[0].name = "Приседания"
        api.day = .success(WorkoutPlanDayDTO(date: day, plan: replaced, allowedExercises: []))
        await model.show(date: day)
        XCTAssertEqual(model.plan?.exercises[0].name, "Приседания")
        XCTAssertEqual(model.message, WorkoutFormat.progressRefusedMessage)
    }

    func testACutProposalOfOneServerIsNotReadFromAnother() async {
        var server = "one"
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let model = await makeModel(api, plan: makePlan(.accepted), store: store, server: { server })
        api.progressError = offline
        await model.tapSet(exercise: 0, number: 2)
        api.answer = .failure(APIClientError.timeout)
        api.duringPropose = {
            server = "two"
            api.day = .success(WorkoutPlanDayDTO(date: self.day, plan: nil, allowedExercises: []))
        }
        await model.propose(wish: "", minutes: nil)
        let first = WorkoutStore.Key(server: "one", day: day)
        XCTAssertNotNil(store.waiting[first], "the sets of the first server still wait for it")
        XCTAssertEqual(store.current(first)??.exercises[0].doneSets, 2)
    }

    func testAnAskToOneServerDoesNotHoldTheOther() async {
        var server = "one"
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: nil, server: { server })
        api.answer = .success(makePlan(.proposed))
        api.duringPropose = {
            server = "two"
            await model.show(date: self.day)
            XCTAssertFalse(model.isProposing)
            await model.propose(wish: "ноги", minutes: nil)
        }
        await model.propose(wish: "спина", minutes: nil)
        XCTAssertEqual(api.asks.map(\.wish), ["спина", "ноги"])
    }

    func testFinishDoesNotCloseAPlanThePersonHasNotSeen() async {
        let api = FakeWorkoutAPI()
        let model = await makeModelBehindTheServer(api)
        await model.finish(markAll: true)
        XCTAssertEqual(api.statuses, [], "the new plan would be done with no sets")
        XCTAssertEqual(model.plan?.exercises[0].name, "Приседания")
        XCTAssertEqual(model.message, WorkoutFormat.progressRefusedMessage)
    }

    func testAnEditOrASkipDoesNotLandOnAPlanThePersonHasNotSeen() async {
        for isSkip in [true, false] {
            let api = FakeWorkoutAPI()
            let model = await makeModelBehindTheServer(api)
            api.progressError = offline
            await model.tapSet(exercise: 0, number: 2)
            api.progressError = APIClientError.unexpectedStatus(422)
            if isSkip {
                await model.skip()
            } else {
                let isSaved = await model.save(WorkoutDraft(plan: makePlan(.accepted)))
                XCTAssertFalse(isSaved)
            }
            XCTAssertEqual(api.statuses, [])
            XCTAssertEqual(api.writes, [])
            XCTAssertEqual(model.message, WorkoutFormat.progressRefusedMessage)
        }
    }

    func testATickMadeDuringARefusedSendStillGoesOut() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = APIClientError.unexpectedStatus(422)
        var second: Task<Void, Never>?
        api.duringFetch = { [weak api] in
            api?.progressError = nil
            second = Task { await model.tapSet(exercise: 1, number: 2) }
            await Task.yield()
        }
        await model.tapSet(exercise: 0, number: 1)
        await second?.value
        XCTAssertEqual(api.progress.last, [0, 2])
        XCTAssertFalse(model.hasUnsentSets)
    }

    func testATickMadeWhileTheRefusedOneWasOnItsWayStillGoesOut() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        api.progressError = APIClientError.unexpectedStatus(422)
        var second: Task<Void, Never>?
        api.beforeProgressAnswer = { [weak api] in
            api?.beforeProgressAnswer = nil
            second = Task { await model.tapSet(exercise: 1, number: 2) }
        }
        api.duringFetch = { [weak api] in api?.progressError = nil }
        await model.tapSet(exercise: 0, number: 1)
        await second?.value
        XCTAssertEqual(api.progress, [[1, 0], [1, 2]])
        XCTAssertFalse(model.hasUnsentSets)
    }

    // MARK: Two tabs of one day

    func testAnotherTabKnowsTheSetsThatWaitThoughItsReadFails() async {
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let dayTab = await makeModel(api, plan: makePlan(.accepted), store: store)
        let today = await makeModel(api, plan: makePlan(.accepted), store: store)
        api.progressError = offline
        api.day = .failure(offline)
        await today.tapSet(exercise: 0, number: 3)

        await dayTab.follow(day: day)
        XCTAssertEqual(dayTab.plan?.exercises.map(\.doneSets), [3, 0])
        await dayTab.tapSet(exercise: 1, number: 1)
        XCTAssertEqual(api.progress.last, [3, 1])
    }

    func testAnotherTabKnowsTheSetsThatArrivedThoughItsReadFails() async {
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let dayTab = await makeModel(api, plan: makePlan(.accepted), store: store)
        let today = await makeModel(api, plan: makePlan(.accepted), store: store)
        await today.tapSet(exercise: 0, number: 3)
        ServerWrites.note()
        api.day = .failure(offline)

        await dayTab.follow(day: day)
        await dayTab.tapSet(exercise: 1, number: 1)
        XCTAssertEqual(api.progress.last, [3, 1])
    }

    func testATapCountsFromTheDotsThePersonSaw() async {
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let dayTab = await makeModel(api, plan: makePlan(.accepted), store: store)
        let today = await makeModel(api, plan: makePlan(.accepted), store: store)
        await today.tapSet(exercise: 0, number: 3)
        // The other tab still draws no sets: its third dot fills, it does not take one back.
        await dayTab.tapSet(exercise: 0, number: 3)
        XCTAssertEqual(api.progress.last, [3, 0])
    }

    func testTheLineAboutWaitingSetsGoesOnceAnotherTabHasSentThem() async {
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let today = await makeModel(api, plan: makePlan(.accepted), store: store)
        api.progressError = offline
        await today.tapSet(exercise: 0, number: 2)
        XCTAssertEqual(today.message, WorkoutFormat.progressWaitsMessage)

        api.progressError = nil
        _ = await makeModel(api, plan: makePlan(.accepted), store: store)
        XCTAssertTrue(store.waiting.isEmpty)
        await today.show(date: day)
        XCTAssertNil(today.message)
    }

    // MARK: Another server

    func testTicksStayWithTheServerTheyWereMadeOn() async {
        let first = FakeWorkoutAPI()
        let second = FakeWorkoutAPI()
        first.day = .success(WorkoutPlanDayDTO(date: day, plan: makePlan(.accepted), allowedExercises: []))
        first.answer = .success(makePlan(.accepted))
        second.day = first.day
        second.answer = first.answer
        var server = "one"
        let model = WorkoutPlanViewModel(
            apiProvider: { server == "one" ? first : second }, store: WorkoutStore(), server: { server }
        )
        await model.show(date: day)
        first.progressError = offline
        await model.tapSet(exercise: 0, number: 2)

        server = "two"
        await model.follow(day: day)
        XCTAssertEqual(second.progress, [], "the other server never saw these sets")
        XCTAssertEqual(model.plan?.exercises[0].doneSets, 0)
        XCTAssertNil(model.message)

        first.progressError = nil
        server = "one"
        await model.follow(day: day)
        XCTAssertEqual(first.progress.last, [2, 0])
    }

    func testASendStopsWhenTheServerChangesUnderIt() async {
        var server = "one"
        let api = FakeWorkoutAPI()
        let store = WorkoutStore()
        let model = await makeModel(api, plan: makePlan(.accepted), store: store, server: { server })
        var later: [Task<Void, Never>] = []
        api.beforeProgressAnswer = { [weak api] in
            api?.beforeProgressAnswer = nil
            later.append(Task { await model.tapSet(exercise: 1, number: 2) })
            later.append(Task { server = "two" })
        }
        await model.tapSet(exercise: 0, number: 1)
        for task in later { await task.value }
        XCTAssertEqual(api.progress, [[1, 0]], "the second tick belongs to the first server")
        XCTAssertFalse(store.waiting.isEmpty)
    }

    func testAnotherServerIsReadAtOnceAndTheOldPlanLeavesTheScreen() async {
        var server = "one"
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted), server: { server })
        server = "two"
        // Before anything was read from the new server, a tap must not reach it.
        await model.skip()
        await model.tapSet(exercise: 0, number: 1)
        await model.finish(markAll: true)
        XCTAssertEqual(api.progress, [])
        XCTAssertEqual(api.statuses, [])

        api.day = .failure(offline)
        await model.follow(day: day)
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.state, .failure(offline.userMessage))
    }

    // MARK: The card

    func testAnOpenSheetKeepsItsDayPastMidnight() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        var sheet: NSObject? = NSObject()
        model.openSheet = sheet
        await model.follow(day: nextDay)
        XCTAssertEqual(model.date, day)
        XCTAssertEqual(model.plan?.status, .accepted)

        // Torn down without closing, as the lock does: nothing holds the day any more.
        sheet = nil
        XCTAssertNil(sheet)
        await model.follow(day: nextDay)
        XCTAssertEqual(model.date, nextDay)
    }

    func testComingBackAMomentLaterAsksNothingUntilSomethingIsWritten() async {
        let api = FakeWorkoutAPI()
        let model = await makeModel(api, plan: makePlan(.accepted))
        await model.follow(day: day)
        XCTAssertEqual(api.log, ["get \(day)"])
        ServerWrites.note()
        await model.follow(day: day)
        XCTAssertEqual(api.log.count, 2)
    }
}

final class WorkoutDraftTests: XCTestCase {
    func testOpeningTheEditorDoesNotRoundAWeight() {
        var plan = makePlan(.accepted)
        plan.exercises[0].weightKg = 41.25
        let draft = WorkoutDraft(plan: plan)
        XCTAssertEqual(draft.lines[0].weight, "41,25")
        XCTAssertEqual(draft.payload.exercises[0].weightKg, 41.25)
        XCTAssertEqual(WorkoutFormat.line(sets: 3, reps: "8", weightKg: 41.25), "3 × 8 · 41,25 кг")
        XCTAssertEqual(WorkoutFormat.weight(1000), "1000")
    }

    func testTheLimitsOfTheServerAreNamedBeforeTheSave() {
        var draft = WorkoutDraft(plan: makePlan(.accepted))
        draft.lines[0].weight = "1001"
        XCTAssertEqual(draft.problem, "Подтягивания: вес не больше 1000 кг")
        draft.lines[0].weight = "1000"
        XCTAssertNil(draft.problem)
        draft.lines[1].reps = String(repeating: "8", count: 41)
        XCTAssertEqual(draft.problem, "Планка: повторы короче, до 40 знаков")
    }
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
