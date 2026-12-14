import Foundation
import PDFKit
import Testing

@testable import ReaderCore

private final class PipelineFakeProvider: TranslationProvider, @unchecked Sendable {
  let id = "pipeline-test"
  let model = "pipeline-test"
  let cacheIdentity: [String: String]? = ["service": "pipeline-test"]
  private let delayNanoseconds: UInt64
  private let failingCalls: Set<Int>
  private let lock = NSLock()
  private var recordedTexts: [String] = []
  private var callNumber = 0

  init(delayNanoseconds: UInt64 = 0, failingCalls: Set<Int> = []) {
    self.delayNanoseconds = delayNanoseconds
    self.failingCalls = failingCalls
  }

  var calls: [String] {
    lock.withLock { recordedTexts }
  }

  func complete(_ request: TranslationProviderRequest) async throws -> TranslationProviderResponse {
    let source = request.messages.last?.content ?? ""
    let shouldFail = lock.withLock {
      callNumber += 1
      recordedTexts.append(source)
      return failingCalls.contains(callNumber)
    }
    if delayNanoseconds > 0 {
      try await Task.sleep(nanoseconds: delayNanoseconds)
    }
    if shouldFail {
      throw PipelineFakeProviderError()
    }
    let body: [String: Any] = [
      "choices": [[
        "message": ["content": "Translated: \(source)"],
      ]],
    ]
    return TranslationProviderResponse(
      statusCode: 200,
      data: try JSONSerialization.data(withJSONObject: body)
    )
  }
}

private struct PipelineFakeProviderError: Error, LocalizedError, Sendable {
  var errorDescription: String? { "Pipeline fake provider failed" }
}

private func pipelineFixtureData() throws -> Data {
  guard let pdfURL = Bundle.module.url(forResource: "Fixtures/layout/sample.pdf", withExtension: nil) else {
    throw PipelineFakeProviderError()
  }
  return try Data(contentsOf: pdfURL)
}

private func waitForProviderCalls(
  _ provider: PipelineFakeProvider,
  count: Int,
  attempts: Int = 200
) async throws -> Bool {
  for _ in 0..<attempts {
    if provider.calls.count >= count { return true }
    try await Task.sleep(nanoseconds: 1_000_000)
  }
  return false
}

@Test
func pageTranslationPipelinePublishesIncrementalParagraphResults() async throws {
  guard let pdfURL = Bundle.module.url(forResource: "Fixtures/layout/sample.pdf", withExtension: nil) else {
    Issue.record("Missing layout fixture PDF")
    return
  }
  let data = try Data(contentsOf: pdfURL)
  let provider = PipelineFakeProvider()
  let cacheDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("reader-core-pipeline-\(UUID().uuidString)", isDirectory: true)
  let service = TranslationService(provider: provider, cacheDirectory: cacheDirectory)
  let pipeline = try PageTranslationPipeline(
    documentData: data,
    translationService: service,
    pageConcurrency: 1,
    layoutMaxPages: 1,
    layoutMaxBytes: 1_000_000
  )
  let settings = PageTranslationSettings(
    documentID: "fixture",
    sourceLanguage: "en",
    targetLanguage: "fr",
    paragraphConcurrency: 2,
    translationMode: .reading
  )

  let stream = await pipeline.stream(pageIndex: 0, settings: settings)
  var states: [PageTranslationState] = []
  for await state in stream {
    states.append(state)
    if state.status == .ready || state.status == .error { break }
  }

  #expect(states.contains(where: { $0.status == .extracting }))
  #expect(states.contains(where: { $0.status == .translating }))
  let final = states.last
  #expect(final?.status == .ready)
  #expect(final?.paragraphs.isEmpty == false)
  #expect(final?.translatedCount ?? 0 > 0)
  #expect(provider.calls.isEmpty == false)
  let cacheStats = await pipeline.layoutCacheStats()
  #expect(cacheStats.pages == 1)
  await pipeline.close()
}

@Test
func pageTranslationPipelineSkipsNonProseParagraphs() {
  #expect(PageTranslationPipeline.shouldSkipTranslation("12345"))
  #expect(PageTranslationPipeline.shouldSkipTranslation("x^2 + y^2 = z^2"))
  #expect(PageTranslationPipeline.shouldSkipTranslation("A"))
  #expect(!PageTranslationPipeline.shouldSkipTranslation("A short sentence."))
}

@Test
func pageTranslationPipelineRetriesOnlyFailedParagraphs() async throws {
  let data = try pipelineFixtureData()
  let provider = PipelineFakeProvider(failingCalls: [2])
  let cacheDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("reader-core-pipeline-retry-\(UUID().uuidString)", isDirectory: true)
  let service = TranslationService(provider: provider, cacheDirectory: cacheDirectory)
  let pipeline = try PageTranslationPipeline(
    documentData: data,
    translationService: service,
    pageConcurrency: 1,
    layoutMaxPages: 1,
    layoutMaxBytes: 1_000_000
  )
  let settings = PageTranslationSettings(
    documentID: "fixture-retry",
    sourceLanguage: "en",
    targetLanguage: "fr",
    paragraphConcurrency: 1,
    translationMode: .reading
  )

  let stream = await pipeline.stream(pageIndex: 0, settings: settings)
  var iterator = stream.makeAsyncIterator()
  var failedState: PageTranslationState?
  while let state = await iterator.next() {
    if state.status == .error {
      failedState = state
      break
    }
  }

  #expect(failedState?.paragraphs.filter { $0.status == .ready }.count == 1)
  #expect(failedState?.paragraphs.filter { $0.status == .error }.count == 1)
  let callsAfterFailure = provider.calls.count

  await pipeline.schedule(
    settings: settings,
    currentPageIndex: 0,
    visiblePageIndices: [0]
  )

  var retriedState: PageTranslationState?
  while let state = await iterator.next() {
    if state.status == .ready || state.status == .error {
      retriedState = state
      break
    }
  }

  #expect(retriedState?.status == .ready)
  #expect(provider.calls.count == callsAfterFailure + 1)
  #expect(retriedState?.paragraphs.allSatisfy { $0.status == .ready || $0.status == .skipped } == true)
  await pipeline.close()
}

@Test
func pageTranslationPipelineCancellationStopsNewParagraphRequests() async throws {
  let data = try pipelineFixtureData()
  let provider = PipelineFakeProvider(delayNanoseconds: 500_000_000)
  let cacheDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("reader-core-pipeline-cancel-\(UUID().uuidString)", isDirectory: true)
  let service = TranslationService(provider: provider, cacheDirectory: cacheDirectory)
  let pipeline = try PageTranslationPipeline(
    documentData: data,
    translationService: service,
    pageConcurrency: 1,
    layoutMaxPages: 1,
    layoutMaxBytes: 1_000_000
  )
  let settings = PageTranslationSettings(
    documentID: "fixture-cancel",
    sourceLanguage: "en",
    targetLanguage: "fr",
    paragraphConcurrency: 1,
    translationMode: .reading
  )

  let stream = await pipeline.stream(pageIndex: 0, settings: settings)
  var iterator = stream.makeAsyncIterator()
  #expect(try await waitForProviderCalls(provider, count: 1))
  await pipeline.cancel(pageIndex: 0)

  var statuses: [PageTranslationStatus] = []
  for _ in 0..<20 {
    guard let state = await iterator.next() else { break }
    statuses.append(state.status)
    if state.status == .cancelled { break }
  }
  try await Task.sleep(nanoseconds: 50_000_000)

  #expect(statuses.contains(.cancelled))
  #expect(!statuses.contains(.ready))
  #expect(!statuses.contains(.error))
  #expect(provider.calls.count == 1)
  #expect(await pipeline.state(pageIndex: 0)?.status == .cancelled)
  await pipeline.close()
}

@Test
func pageTranslationPipelineCloseDoesNotRepopulateCancelledState() async throws {
  let data = try pipelineFixtureData()
  let provider = PipelineFakeProvider(delayNanoseconds: 500_000_000)
  let cacheDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("reader-core-pipeline-close-\(UUID().uuidString)", isDirectory: true)
  let service = TranslationService(provider: provider, cacheDirectory: cacheDirectory)
  let pipeline = try PageTranslationPipeline(
    documentData: data,
    translationService: service,
    pageConcurrency: 1,
    layoutMaxPages: 1,
    layoutMaxBytes: 1_000_000
  )
  let settings = PageTranslationSettings(
    documentID: "fixture-close",
    sourceLanguage: "en",
    targetLanguage: "fr",
    paragraphConcurrency: 1,
    translationMode: .reading
  )

  _ = await pipeline.stream(pageIndex: 0, settings: settings)
  #expect(try await waitForProviderCalls(provider, count: 1))
  await pipeline.close()
  #expect(await pipeline.state(pageIndex: 0) == nil)
  try await Task.sleep(nanoseconds: 50_000_000)
  #expect(await pipeline.state(pageIndex: 0) == nil)
}

/// Four US Letter pages. The third page ends its body text with a "References" heading.
private func makeReferencesPDF() -> Data {
  let data = NSMutableData()
  let consumer = CGDataConsumer(data: data)!
  var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
  let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)!
  func draw(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false) {
    let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    let attributes: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    context.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, context)
  }
  let pages: [[(String, CGFloat, CGFloat, Bool)]] = [
    [("The introduction explains the problem in some detail.", 700, 10, false)],
    [("The method section describes the experiment we ran.", 700, 10, false)],
    [
      ("The conclusion summarises what the results showed.", 700, 10, false),
      ("References", 500, 14, true),
      ("[1] A. Author. A paper about something. 2020.", 440, 10, false),
    ],
    [("[2] B. Author. Another paper about something. 2021.", 700, 10, false)],
  ]
  for page in pages {
    context.beginPDFPage(nil)
    for (text, y, size, bold) in page {
      draw(text, x: 72, y: y, size: size, bold: bold)
    }
    context.endPDFPage()
  }
  context.closePDF()
  return data as Data
}

private func finalState(
  _ pipeline: PageTranslationPipeline,
  pageIndex: Int,
  settings: PageTranslationSettings
) async -> PageTranslationState? {
  var last: PageTranslationState?
  for await state in await pipeline.stream(pageIndex: pageIndex, settings: settings) {
    last = state
    if state.status == .ready || state.status == .error { break }
  }
  return last
}

@Test
func pageTranslationPipelineStopsAtTheReferencesHeading() async throws {
  let provider = PipelineFakeProvider()
  let cacheDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("reader-core-pipeline-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: cacheDirectory) }
  let pipeline = try PageTranslationPipeline(
    documentData: makeReferencesPDF(),
    translationService: TranslationService(provider: provider, cacheDirectory: cacheDirectory),
    pageConcurrency: 1,
    layoutMaxPages: 4,
    layoutMaxBytes: 4_000_000
  )
  let settings = PageTranslationSettings(
    documentID: "references",
    sourceLanguage: "en",
    targetLanguage: "fr",
    paragraphConcurrency: 1,
    translationMode: .reading,
    skipReferences: true
  )

  let second = await finalState(pipeline, pageIndex: 1, settings: settings)
  #expect(second?.paragraphs.allSatisfy { $0.status == .ready } == true)
  #expect(try await pipeline.referencesStart(through: 2) == nil)

  let third = await finalState(pipeline, pageIndex: 2, settings: settings)
  let thirdTexts = third?.paragraphs.filter { $0.status == .ready }.map(\.paragraph.text) ?? []
  #expect(thirdTexts.contains { $0.hasPrefix("The conclusion") })
  #expect(thirdTexts.contains("References"))
  #expect(third?.paragraphs.contains { $0.paragraph.text.hasPrefix("[1]") && $0.status == .skipped } == true)

  let fourth = await finalState(pipeline, pageIndex: 3, settings: settings)
  #expect(fourth?.paragraphs.isEmpty == false)
  #expect(fourth?.paragraphs.allSatisfy { $0.status == .skipped } == true)
  #expect(try await pipeline.referencesStart(through: 4) == 3)
  #expect(!provider.calls.contains { $0.contains("[1]") || $0.contains("[2]") })
  await pipeline.close()
}
