import PDFKit
import ReaderCore
import SwiftUI
import UIKit

enum ReaderComparePageStatus: Equatable {
  case idle
  case queued
  case translating(Double?)
  case ready
  case failed(String?)
}

struct ReaderComparePageContent: Equatable {
  let blocks: [ExportParagraphBlock]
  let replacementData: Data?
  let status: ReaderComparePageStatus
}

struct ReaderCompareView: View {
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @ObservedObject var coordinator: ReaderTranslationCoordinator
  let document: PDFDocument
  @Binding var currentPage: Int
  private let onShowOverlay: (() -> Void)?

  init(
    document: PDFDocument,
    coordinator: ReaderTranslationCoordinator,
    currentPage: Binding<Int> = .constant(1),
    onShowOverlay: (() -> Void)? = nil
  ) {
    self.document = document
    self.coordinator = coordinator
    _currentPage = currentPage
    self.onShowOverlay = onShowOverlay
  }

  var body: some View {
    GeometryReader { proxy in
      // Size classes inside presented views can be compact even when the
      // window has room for two readable columns.
      if horizontalSizeClass == .regular || proxy.size.width >= 600 {
        ReaderCompareRegularView(
          document: document,
          currentPage: $currentPage,
          coordinator: coordinator,
          translationRevision: coordinator.translationRevision,
          configurationMessage: coordinator.configurationMessage
        )
        .id(ObjectIdentifier(document))
        .background {
          // The reader underneath cannot present the system download prompt
          // while this sheet covers it.
          ReaderAppleTranslationPreparation(coordinator: coordinator)
        }
      } else {
        compactFallback
      }
    }
    .navigationTitle(L10n.string("ios.compareTranslations"))
    .navigationBarTitleDisplayMode(.inline)
  }

  private var compactFallback: some View {
    ContentUnavailableView {
      Label(L10n.string("ios.compareIPad"), systemImage: "rectangle.split.2x1")
    } description: {
      Text(L10n.string("ios.compareIPadDescription"))
    } actions: {
      Button(L10n.string("ios.showTranslationOverlay")) {
        if let onShowOverlay {
          onShowOverlay()
        } else {
          coordinator.toggleTranslations()
        }
      }
      .buttonStyle(.borderedProminent)
    }
    .padding()
  }
}

private struct ReaderCompareRegularView: View {
  let document: PDFDocument
  @Binding var currentPage: Int
  /// Read per lazy row. The revision and message make SwiftUI re-evaluate
  /// rows when translation results change.
  let coordinator: ReaderTranslationCoordinator
  let translationRevision: Int
  let configurationMessage: String?

  @State private var thumbnails: ReaderCompareThumbnailCache
  @State private var lastDetectedPage = 0
  @State private var requestedViewport: [Int] = []
  @State private var didScrollToInitialPage = false

  private let horizontalPadding: CGFloat = 24
  private let columnGap: CGFloat = 16
  private let rowGap: CGFloat = 18

  init(
    document: PDFDocument,
    currentPage: Binding<Int>,
    coordinator: ReaderTranslationCoordinator,
    translationRevision: Int,
    configurationMessage: String?
  ) {
    self.document = document
    _currentPage = currentPage
    self.coordinator = coordinator
    self.translationRevision = translationRevision
    self.configurationMessage = configurationMessage
    _thumbnails = State(initialValue: ReaderCompareThumbnailCache(sourceURL: document.documentURL))
  }

  var body: some View {
    GeometryReader { viewport in
      ScrollViewReader { proxy in
        ScrollView(.vertical) {
          LazyVStack(spacing: rowGap) {
            let columnWidth = columnWidth(for: viewport.size.width)
            ForEach(0..<document.pageCount, id: \.self) { pageIndex in
              if let page = document.page(at: pageIndex) {
                let content = coordinator.comparePageContent(at: pageIndex)
                ReaderComparePagePair(
                  page: page,
                  pageIndex: pageIndex,
                  blocks: content.blocks,
                  replacementData: content.replacementData,
                  status: content.status,
                  columnWidth: columnWidth,
                  columnGap: columnGap,
                  thumbnails: thumbnails,
                  onRetry: { coordinator.retryTranslation(at: pageIndex) }
                )
                .frame(maxWidth: .infinity, alignment: .center)
                .id(pageIndex)
                .background {
                  GeometryReader { row in
                    Color.clear.preference(
                      key: ReaderComparePageOffsetKey.self,
                      value: [pageIndex: row.frame(in: .named("readerCompareScroll")).midY]
                    )
                  }
                }
                .overlay(alignment: .bottom) {
                  Text(L10n.string("sidebar.page", String(pageIndex + 1)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.bottom, 6)
                }
              }
            }
          }
          .padding(.horizontal, horizontalPadding)
          .padding(.vertical, horizontalPadding)
        }
        .coordinateSpace(name: "readerCompareScroll")
        .background(Color(uiColor: .secondarySystemBackground))
        .onAppear {
          guard !didScrollToInitialPage else { return }
          didScrollToInitialPage = true
          let target = max(0, min(document.pageCount - 1, currentPage - 1))
          proxy.scrollTo(target, anchor: .top)
          requestTranslation(current: target, visible: [target])
        }
        .onChange(of: currentPage) { _, value in
          guard document.pageCount > 0 else { return }
          let target = max(0, min(document.pageCount - 1, value - 1))
          guard target != lastDetectedPage else { return }
          proxy.scrollTo(target, anchor: .top)
        }
        .onPreferenceChange(ReaderComparePageOffsetKey.self) { offsets in
          guard !offsets.isEmpty else { return }
          let center = viewport.size.height / 2
          guard let nearest = offsets.min(by: {
            abs($0.value - center) < abs($1.value - center)
          })?.key else { return }
          lastDetectedPage = nearest
          if currentPage != nearest + 1 {
            currentPage = nearest + 1
          }
          let visible = offsets.filter { abs($0.value - center) <= viewport.size.height * 0.75 }
            .map(\.key)
          requestTranslation(current: nearest, visible: visible)
        }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
      Task { await thumbnails.clear() }
    }
    .overlay(alignment: .top) {
      HStack(spacing: 0) {
        Text(L10n.string("paragraph.original"))
        Spacer()
        Text(L10n.string("sidebar.translated"))
      }
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(.primary)
      .padding(.horizontal, horizontalPadding)
      .padding(.vertical, 10)
      .background(.bar)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(L10n.string("ios.originalTranslatedPages"))
  }

  private func columnWidth(for availableWidth: CGFloat) -> CGFloat {
    max(120, min(920, (availableWidth - horizontalPadding * 2 - columnGap) / 2))
  }

  /// Scroll offsets arrive every frame. Only a changed page set reaches the
  /// coordinator, which then schedules like the reader's own viewport.
  private func requestTranslation(current: Int, visible: [Int]) {
    let pages = Array(Set(visible + [current])).sorted()
    let key = [current] + pages
    guard key != requestedViewport else { return }
    requestedViewport = key
    coordinator.requestCompareTranslation(currentPageIndex: current, visiblePageIndices: pages)
  }
}

private struct ReaderComparePagePair: View {
  private struct ReplacementRequest: Equatable {
    let data: Data?
    let size: CGSize
  }

  let page: PDFPage
  let pageIndex: Int
  let blocks: [ExportParagraphBlock]
  let replacementData: Data?
  let status: ReaderComparePageStatus
  let columnWidth: CGFloat
  let columnGap: CGFloat
  let thumbnails: ReaderCompareThumbnailCache
  let onRetry: () -> Void

  @State private var original: UIImage?
  @State private var translatedRaster: (data: Data, image: UIImage)?

  var body: some View {
    let bounds = page.bounds(for: .cropBox)
    let aspectRatio = bounds.height / bounds.width
    let ratio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 1.4
    let size = CGSize(width: columnWidth, height: columnWidth * ratio)
    // Round the raster width up so small changes during resizing reuse the
    // bitmap, while the page frame and overlay keep the exact layout width.
    let rasterWidth = (columnWidth / 16).rounded(.up) * 16
    let rasterHeight = rasterWidth * ratio
    let reduction = min(1, 2048 / rasterHeight)
    let rasterSize = CGSize(width: max(1, rasterWidth * reduction), height: min(rasterHeight, 2048))
    let request = ReplacementRequest(data: replacementData, size: rasterSize)
    let replacement = translatedRaster.flatMap { $0.data == request.data ? $0.image : nil }

    HStack(alignment: .top, spacing: columnGap) {
      ReaderComparePageSurface(original: original, size: size)
      ReaderComparePageSurface(
        original: original,
        size: size,
        translated: true,
        replacement: replacement,
        blocks: blocks,
        paragraphScale: bounds.width > 0 ? columnWidth / bounds.width : 1
      )
      .overlay(alignment: .topTrailing) {
        ReaderComparePageStatusBadge(status: status, onRetry: onRetry)
          .padding(8)
      }
    }
    .task(id: rasterSize) {
      if let image = await thumbnails.originalImage(at: pageIndex, size: rasterSize) {
        guard !Task.isCancelled else { return }
        original = image
      } else if !Task.isCancelled, let data = page.dataRepresentation {
        // In-memory or unavailable files can still render from a single-page
        // snapshot. The UI's PDFPage stays on the main actor.
        let image = await thumbnails.originalImage(at: pageIndex, size: rasterSize, pageData: data)
        guard !Task.isCancelled else { return }
        original = image
      }
    }
    .task(id: request) {
      if translatedRaster?.data != request.data {
        translatedRaster = nil
      }
      let image = await thumbnails.replacementImage(request.data, at: pageIndex, size: request.size)
      guard !Task.isCancelled else { return }
      if let data = request.data, let image {
        translatedRaster = (data, image)
      } else {
        translatedRaster = nil
      }
    }
    .onDisappear {
      original = nil
      translatedRaster = nil
    }
  }
}

private struct ReaderComparePageStatusBadge: View {
  let status: ReaderComparePageStatus
  let onRetry: () -> Void

  var body: some View {
    switch status {
    case .idle, .ready:
      EmptyView()
    case .queued:
      label(L10n.string("pageStatus.queued"), systemImage: "clock")
    case .translating(let fraction):
      HStack(spacing: 6) {
        ProgressView().controlSize(.mini)
        if let fraction, fraction > 0 {
          Text(L10n.string("toolbar.translating", String(Int(fraction * 100))))
        } else {
          Text(L10n.string("pageStatus.translatingPage"))
        }
      }
      .modifier(ReaderCompareBadgeStyle())
    case .failed(let message):
      HStack(spacing: 8) {
        Label(L10n.string("pageStatus.translationFailed"), systemImage: "exclamationmark.triangle")
          .foregroundStyle(.red)
          .help(message ?? "")
        Button(L10n.string("pageStatus.retry"), action: onRetry)
          .buttonStyle(.borderless)
          .accessibilityIdentifier("compare.retry")
      }
      .modifier(ReaderCompareBadgeStyle())
      .accessibilityHint(message ?? "")
    }
  }

  private func label(_ text: String, systemImage: String) -> some View {
    Label(text, systemImage: systemImage)
      .foregroundStyle(.secondary)
      .modifier(ReaderCompareBadgeStyle())
  }
}

private struct ReaderCompareBadgeStyle: ViewModifier {
  func body(content: Content) -> some View {
    content
      .font(.caption.weight(.medium))
      .lineLimit(1)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(.regularMaterial, in: Capsule())
      .accessibilityIdentifier("compare.pageStatus")
  }
}

private struct ReaderComparePageSurface: View {
  let original: UIImage?
  let size: CGSize
  var translated = false
  var replacement: UIImage?
  var blocks: [ExportParagraphBlock] = []
  var paragraphScale: CGFloat = 1

  var body: some View {
    ZStack(alignment: .topLeading) {
      if let original {
        pageImage(original)
      }
      if let replacement {
        pageImage(replacement)
      } else if translated {
        paragraphOverlay
      }
    }
    .frame(width: size.width, height: size.height)
    .background(Color(uiColor: .systemBackground))
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
    .accessibilityLabel(
      translated ? L10n.string("ios.translatedPage") : L10n.string("ios.originalPage")
    )
  }

  @ViewBuilder
  private var paragraphOverlay: some View {
    let scale = paragraphScale
    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
      let blockWidth = max(1, CGFloat(block.width) * scale)
      let blockHeight = max(CGFloat(block.height), CGFloat(block.fontSize) * 1.1) * scale
      Text(block.translation)
        .font(.system(
          size: max(6, min(36, CGFloat(block.fontSize) * scale)),
          weight: block.bold ? .semibold : .regular
        ))
        .multilineTextAlignment(textAlignment(block.textAlign))
        .lineSpacing(1)
        .lineLimit(nil)
        .minimumScaleFactor(0.45)
        .allowsTightening(true)
        .padding(max(1.5, CGFloat(block.fontSize) * scale * 0.28))
        .frame(width: blockWidth, height: blockHeight, alignment: .topLeading)
        .background(Color(uiColor: .systemBackground).opacity(0.98))
        .position(
          x: (CGFloat(block.x) + CGFloat(block.width) / 2) * scale,
          y: (CGFloat(block.y) + max(CGFloat(block.height), CGFloat(block.fontSize) * 1.1) / 2) * scale
        )
    }
  }

  private func pageImage(_ image: UIImage) -> some View {
    Image(uiImage: image)
      .resizable()
      .interpolation(.high)
      .scaledToFill()
      .frame(width: size.width, height: size.height)
  }

  private func textAlignment(_ value: String?) -> TextAlignment {
    switch value {
    case "center": .center
    case "right": .trailing
    default: .leading
    }
  }
}

/// Each compare view opens its own serially accessed render document.
/// PDFKit objects stay on the actor that opens and renders them.
actor ReaderCompareThumbnailCache {
  private struct Key: Hashable {
    let pageIndex: Int
    let isReplacement: Bool
  }

  private struct Entry {
    let size: CGSize
    let replacementData: Data?
    let image: UIImage?
    let byteCount: Int
    var lastUsed: UInt64
  }

  private let byteLimit = 24 * 1024 * 1024
  private let countLimit = 32
  private let sourceURL: URL?
  private var sourceDocument: (pdf: PDFDocument, access: SecurityScopedAccess)?
  private var entries: [Key: Entry] = [:]
  private var bytes = 0
  private var useCounter: UInt64 = 0

  init(sourceURL: URL?) {
    self.sourceURL = sourceURL
  }

  func originalImage(at pageIndex: Int, size: CGSize, pageData: Data? = nil) -> UIImage? {
    guard !Task.isCancelled else { return nil }
    let key = Key(pageIndex: pageIndex, isReplacement: false)
    if let entry = cachedEntry(for: key, size: size) {
      return entry.image
    }
    let document: PDFDocument?
    if let pageData {
      document = PDFDocument(data: pageData)
    } else {
      if sourceDocument == nil, let sourceURL {
        let access = SecurityScopedAccess(url: sourceURL)
        if let opened = PDFDocument(url: sourceURL), !opened.isLocked {
          sourceDocument = (opened, access)
        }
      }
      document = sourceDocument?.pdf
    }
    guard let document, let page = document.page(at: pageData == nil ? pageIndex : 0) else { return nil }
    let image = withExtendedLifetime(document) { page.thumbnail(of: size, for: .cropBox) }
    store(image, for: key, size: size)
    return image
  }

  func replacementImage(_ data: Data?, at pageIndex: Int, size: CGSize) -> UIImage? {
    guard !Task.isCancelled else { return nil }
    let key = Key(pageIndex: pageIndex, isReplacement: true)
    guard let data else {
      remove(key)
      return nil
    }
    if let entry = cachedEntry(for: key, size: size, replacementData: data) {
      return entry.image
    }
    let image: UIImage?
    if let document = PDFDocument(data: data), let page = document.page(at: 0) {
      image = withExtendedLifetime(document) { page.thumbnail(of: size, for: .cropBox) }
    } else {
      image = nil
    }
    store(image, for: key, size: size, replacementData: data)
    return image
  }

  func clear() {
    entries.removeAll()
    bytes = 0
  }

  private func cachedEntry(for key: Key, size: CGSize, replacementData: Data? = nil) -> Entry? {
    guard var entry = entries[key], entry.size == size, entry.replacementData == replacementData else {
      return nil
    }
    useCounter &+= 1
    entry.lastUsed = useCounter
    entries[key] = entry
    return entry
  }

  private func store(_ image: UIImage?, for key: Key, size: CGSize, replacementData: Data? = nil) {
    remove(key)
    let rasterBytes: Int
    if let image {
      guard let raster = image.cgImage else { return }
      rasterBytes = raster.bytesPerRow * raster.height
    } else {
      rasterBytes = 0
    }
    let byteCount = rasterBytes + (replacementData?.count ?? 0)
    guard byteCount <= byteLimit else { return }

    while entries.count >= countLimit || bytes > byteLimit - byteCount {
      guard let oldest = entries.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key else { break }
      remove(oldest)
    }
    useCounter &+= 1
    entries[key] = Entry(
      size: size, replacementData: replacementData, image: image, byteCount: byteCount, lastUsed: useCounter
    )
    bytes += byteCount
  }

  private func remove(_ key: Key) {
    if let entry = entries.removeValue(forKey: key) {
      bytes -= entry.byteCount
    }
  }
}

private struct ReaderComparePageOffsetKey: PreferenceKey {
  static let defaultValue: [Int: CGFloat] = [:]

  static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
    value.merge(nextValue(), uniquingKeysWith: { _, next in next })
  }
}
