import Foundation

public enum ReaderAnnotationExportFormat: String, CaseIterable, Sendable {
  case markdown
  case markdownOutline = "markdown-outline"
  case text
  case markdownContext = "markdown-context"
  case textContext = "text-context"

  public var fileExtension: String {
    switch self {
    case .markdown, .markdownOutline, .markdownContext: "md"
    case .text, .textContext: "txt"
    }
  }

  public var includesContext: Bool {
    self == .markdownContext || self == .textContext
  }
}

/// An entry in the document outline, in depth-first display order.
public struct ReaderAnnotationExportOutlineEntry: Sendable {
  public let title: String
  public let page: Int?
  public let depth: Int

  public init(title: String, page: Int?, depth: Int) {
    self.title = title
    self.page = page
    self.depth = depth
  }
}

public enum ReaderAnnotationExport {
  public static func format(
    _ annotations: [ReaderAnnotation],
    as format: ReaderAnnotationExportFormat,
    title: String = "",
    outline: [ReaderAnnotationExportOutlineEntry] = [],
    context: ((ReaderAnnotation) -> String?)? = nil
  ) -> String {
    let items = annotations.sorted(by: readingOrder).compactMap { annotation -> Item? in
      let item = Item(
        page: annotation.page,
        text: oneLine(annotation.text),
        comment: oneLine(annotation.comment),
        context: format.includesContext ? oneLine(context?(annotation) ?? "") : ""
      )
      return item.excerpt.isEmpty && item.context.isEmpty ? nil : item
    }
    let heading = oneLine(title)
    switch format {
    case .text, .textContext:
      let lines = (heading.isEmpty ? [] : [heading, ""]) + items.flatMap(\.plainText)
      return lines.joined(separator: "\n").trimmingCharacters(in: whitespace) + "\n"
    case .markdown, .markdownContext, .markdownOutline:
      let body = format == .markdownOutline
        ? outlineMarkdown(items, outline: outline)
        : items.flatMap { $0.markdown(depth: 0) }
      return ((heading.isEmpty ? [] : ["# \(heading)", ""]) + body).joined(separator: "\n") + "\n"
    }
  }

  public static func fileName(title: String, format: ReaderAnnotationExportFormat) -> String {
    var base = oneLine(title)
    if [".pdf", ".epub"].contains(where: { base.lowercased().hasSuffix($0) }),
      let extensionStart = base.lastIndex(of: ".")
    {
      base = String(base.prefix(upTo: extensionStart))
    }
    base = base.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: "-")
    let suffix = format.includesContext ? "annotations with context" : "annotations"
    return "\(base.isEmpty ? "Document" : base) \(suffix).\(format.fileExtension)"
  }

  /// Returns the same bounded snippet as the desktop for a known paragraph.
  public static func contextSnippet(in paragraph: String, around selection: String) -> String? {
    let text = oneLine(paragraph) as NSString
    let quote = oneLine(selection)
    guard !quote.isEmpty else { return nil }
    let match = text.range(of: quote, options: .literal)
    guard match.location != NSNotFound else { return nil }
    return contextSnippet(in: text, at: match)
  }

  /// Uses the start of the paragraph as the anchor for a standalone note.
  public static func contextSnippet(forNoteIn paragraph: String) -> String? {
    contextSnippet(in: oneLine(paragraph) as NSString, at: NSRange(location: 0, length: 0))
  }

  private static func contextSnippet(in text: NSString, at match: NSRange) -> String? {
    let end = NSMaxRange(match)
    guard match.location > 0 || end < text.length else { return nil }
    let start = max(0, match.location - 120)
    let stop = end + min(120, text.length - end)
    let snippet = if stop - start > 400 {
      text.substring(with: NSRange(location: start, length: match.location - start))
        + "…" + text.substring(with: NSRange(location: end, length: stop - end))
    } else {
      text.substring(with: NSRange(location: start, length: stop - start))
    }
    return (start > 0 ? "…" : "") + snippet.trimmingCharacters(in: whitespace)
      + (stop < text.length ? "…" : "")
  }

  private static func readingOrder(_ lhs: ReaderAnnotation, _ rhs: ReaderAnnotation) -> Bool {
    if lhs.page != rhs.page { return lhs.page < rhs.page }
    let lhsY = lhs.rects.first?.y ?? 0
    let rhsY = rhs.rects.first?.y ?? 0
    if lhsY != rhsY { return lhsY < rhsY }
    let lhsX = lhs.rects.first?.x ?? 0
    let rhsX = rhs.rects.first?.x ?? 0
    if lhsX != rhsX { return lhsX < rhsX }
    return lhs.createdAt.compare(rhs.createdAt, locale: Locale(identifier: "en")) == .orderedAscending
  }

  private static func outlineMarkdown(_ items: [Item], outline: [ReaderAnnotationExportOutlineEntry]) -> [String] {
    let depths = outline.map { max(0, $0.depth) }
    var lines: [String] = []
    var buckets: [Int: [Item]] = [:]
    for item in items {
      var selected: (index: Int, page: Int)?
      for (index, entry) in outline.enumerated() {
        guard let page = entry.page, page <= item.page else { continue }
        if selected.map({ page >= $0.page }) ?? true {
          selected = (index, page)
        }
      }
      if let selected {
        buckets[selected.index, default: []].append(item)
      } else {
        lines.append(contentsOf: item.markdown(depth: 0))
      }
    }

    var kept = Set(buckets.keys)
    for index in buckets.keys {
      var depth = depths[index]
      for parent in (0..<index).reversed() where depth > 0 {
        guard depths[parent] < depth else { continue }
        kept.insert(parent)
        depth = depths[parent]
      }
    }

    for index in outline.indices where kept.contains(index) {
      let title = oneLine(outline[index].title)
      let depth = depths[index]
      let pad = String(repeating: "  ", count: depth)
      lines.append("\(pad)- **\(title.isEmpty ? "Untitled" : title)**")
      for item in buckets[index, default: []] {
        lines.append(contentsOf: item.markdown(depth: depth + 1))
      }
    }
    return lines
  }

  // ECMAScript's whitespace set includes BOM and excludes next-line (U+0085).
  private static let whitespace = CharacterSet(
    charactersIn: "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
  )

  private static func oneLine(_ value: String) -> String {
    value.components(separatedBy: whitespace).filter { !$0.isEmpty }.joined(separator: " ")
  }

  private struct Item {
    let page: Int
    let text: String
    let comment: String
    let context: String

    var excerpt: String { text.isEmpty ? comment : text }
    private var hasNestedComment: Bool { !text.isEmpty && !comment.isEmpty }

    func markdown(depth: Int) -> [String] {
      let pad = String(repeating: "  ", count: depth)
      let prefix = excerpt.isEmpty ? "" : excerpt + " "
      var lines = ["\(pad)- \(prefix)(p. \(page))"]
      if hasNestedComment { lines.append("\(pad)  - \(comment)") }
      if !context.isEmpty { lines.append("\(pad)  - Context: \(context)") }
      return lines
    }

    var plainText: [String] {
      var lines = ["p. \(page)"]
      if !excerpt.isEmpty { lines.append(excerpt) }
      if hasNestedComment { lines.append("Comment: \(comment)") }
      if !context.isEmpty { lines.append("Context: \(context)") }
      lines.append("")
      return lines
    }
  }
}
