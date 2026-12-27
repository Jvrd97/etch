// [review:need-review] PHASE-03/335
// summary: the news of this phone — a category was changed (every screen that holds a copy of it takes the new one without a read), or its records were (a screen that shows them reads again)
import Combine
import Foundation

@MainActor
final class CategoryChanges {
    static let shared = CategoryChanges()

    private let subject = PassthroughSubject<CategoryDTO, Never>()
    private let recordsSubject = PassthroughSubject<Int, Never>()

    /// The category as the server answered the change.
    var changed: AnyPublisher<CategoryDTO, Never> { subject.eraseToAnyPublisher() }

    /// The id of a category whose records another screen wrote.
    var records: AnyPublisher<Int, Never> { recordsSubject.eraseToAnyPublisher() }

    func announce(_ category: CategoryDTO) { subject.send(category) }

    func announceRecords(of categoryID: Int) { recordsSubject.send(categoryID) }
}
