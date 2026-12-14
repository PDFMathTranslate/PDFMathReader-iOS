import Combine

@MainActor
final class ReaderTab: Identifiable {
  let session: DocumentSession
  nonisolated let id: String

  private let library: LibraryModel
  private var modelInitialized = false

  lazy var model: ReaderViewModel = {
    modelInitialized = true
    return ReaderViewModel(session: session, library: library)
  }()

  lazy var annotations: ReaderAnnotationViewModel = ReaderAnnotationViewModel(session: session)
  lazy var drawings: ReaderDrawingModel = ReaderDrawingModel(session: session)

  init(session: DocumentSession, library: LibraryModel) {
    self.id = session.id
    self.session = session
    self.library = library
  }

  func persistModelIfInitialized() {
    guard modelInitialized else { return }
    model.persistReadingState()
  }
}

@MainActor
final class ReaderTabsModel: ObservableObject {
  @MainActor
  final class ClosedHistory: ObservableObject {
    private static let limit = 20
    @Published private var entries: [ReaderWindowValue] = []
    @Published fileprivate var isReopening = false

    var canReopen: Bool { !entries.isEmpty && !isReopening }

    fileprivate func push(_ value: ReaderWindowValue) {
      entries.append(value)
      if entries.count > Self.limit { entries.removeFirst() }
    }

    fileprivate func pop() -> ReaderWindowValue? { entries.popLast() }
  }

  @Published private(set) var tabs: [ReaderTab] = []
  @Published private(set) var selectedID: String?
  private let closedHistory: ClosedHistory

  init(closedHistory: ClosedHistory = ClosedHistory()) {
    self.closedHistory = closedHistory
  }

  var selectedTab: ReaderTab? {
    guard let selectedID else { return nil }
    return tabs.first { $0.id == selectedID }
  }

  func open(_ session: DocumentSession, library: LibraryModel) {
    if let existing = tabs.first(where: { $0.id == session.id }) {
      select(existing.id)
      return
    }

    let tab = ReaderTab(session: session, library: library)
    tabs.append(tab)
    select(tab.id)
  }

  func select(_ id: String) {
    guard let tab = tabs.first(where: { $0.id == id }), selectedID != id else { return }
    selectedTab?.persistModelIfInitialized()
    // Loading a reader updates library metadata. Do that in the action,
    // before SwiftUI evaluates the selected reader's body.
    _ = tab.model
    _ = tab.annotations
    _ = tab.drawings
    selectedID = id
  }

  func selectAdjacentTab(movingForward: Bool) {
    guard tabs.count > 1 else { return }
    guard let index = tabs.firstIndex(where: { $0.id == selectedID }) else {
      select(tabs[movingForward ? 0 : tabs.count - 1].id)
      return
    }
    let offset = movingForward ? 1 : -1
    select(tabs[(index + offset + tabs.count) % tabs.count].id)
  }

  func reopenClosedTab(library: LibraryModel) async {
    guard closedHistory.canReopen else { return }
    closedHistory.isReopening = true
    defer { closedHistory.isReopening = false }

    while !Task.isCancelled, let entry = closedHistory.pop() {
      if tabs.contains(where: { $0.id == entry.documentID }) {
        select(entry.documentID)
        return
      }
      if let session = await library.reopenClosedTab(entry) {
        open(session, library: library)
        return
      }
    }
  }

  func close(_ id: String, showStartPage: Bool = false) {
    guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
    let wasSelected = selectedID == id
    let tab = tabs[index]
    tab.persistModelIfInitialized()
    closedHistory.push(ReaderWindowValue(documentID: tab.id, url: tab.session.url))

    tabs.remove(at: index)
    if showStartPage {
      selectedTab?.persistModelIfInitialized()
      selectedID = nil
      return
    }
    guard wasSelected else { return }
    selectedID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
  }
}
