import Foundation

/// Detects a reference-list heading ("References", "参考文献", "Bibliographie", ...)
/// among one page's layout paragraphs, so translation can stop at the reference list.
/// Mirrors the desktop app's `shared/translation/references-section.mjs`.
public enum ReferencesSection {
  static let titles: [String] = [
    // English
    "references",
    "reference",
    "reference list",
    "references cited",
    "references and notes",
    "notes and references",
    "bibliography",
    "select bibliography",
    "works cited",
    "literature cited",
    "cited literature",
    // Chinese, Japanese, Korean
    "参考文献",
    "參考文獻",
    "参考资料",
    "參考資料",
    "引用文献",
    "引用文獻",
    "主要参考文献",
    "主要參考文獻",
    "참고문헌",
    "인용문헌",
    // European languages
    "références",
    "références bibliographiques",
    "bibliographie",
    "referencias",
    "referencias bibliográficas",
    "bibliografía",
    "referências",
    "referências bibliográficas",
    "bibliografia",
    "riferimenti bibliografici",
    "literatur",
    "literaturverzeichnis",
    "quellenverzeichnis",
    "literaturangaben",
    "referenzen",
    "referenties",
    "literatuurlijst",
    "literatuur",
    "piśmiennictwo",
    "kaynaklar",
    "kaynakça",
    "литература",
    "список литературы",
    "список использованной литературы",
    "библиография",
    "список источников",
    "література",
    "список літератури",
    // Other scripts
    "المراجع",
    "قائمة المراجع",
    "المصادر والمراجع",
    "संदर्भ",
    "संदर्भ सूची",
    "ग्रंथसूची",
    "তথ্যসূত্র",
    "গ্রন্থপঞ্জি",
    "حوالہ جات",
    "کتابیات",
    "tài liệu tham khảo",
    "daftar pustaka",
    "referensi",
  ]

  private static let titleKeys = Set(titles.map(compact))

  // Section numbering ("7", "7.", "VII.", "A.", "§ 5", "第五章").
  private static let numbering = try! NSRegularExpression(
    pattern: #"^(?:§\s*)?(?:[0-9]+(?:\.[0-9]+)*|[IVXLC]+|[A-Z])[.):]?\s+|^第[一二三四五六七八九十百0-9]+[章节節]\s*"#
  )
  // Trailing colons or periods.
  private static let trailing = try! NSRegularExpression(pattern: #"[\s:：.。]+$"#)

  /// Spaces are dropped before comparing, so letter-spaced and small-caps headings such as
  /// "R EFERENCES" or "参 考 文 献" match too.
  static func compact(_ text: String) -> String {
    String(
      text.precomposedStringWithCompatibilityMapping
        .lowercased()
        .unicodeScalars
        .filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
    )
  }

  private static func replacingFirst(_ regex: NSRegularExpression, in text: String) -> String {
    let range = NSRange(text.startIndex..., in: text)
    guard let match = regex.firstMatch(in: text, range: range),
          let matched = Range(match.range, in: text) else { return text }
    return text.replacingCharacters(in: matched, with: "")
  }

  public static func isReferencesHeading(_ text: String?) -> Bool {
    let value = replacingFirst(
      trailing,
      in: (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    )
    guard !value.isEmpty, value.utf16.count <= 48 else { return false }
    // Try the text as is too: "R EFERENCES" would otherwise lose "R" as a section letter.
    return titleKeys.contains(compact(value))
      || titleKeys.contains(compact(replacingFirst(numbering, in: value)))
  }

  /// Index of the last heading on the page; reference lists rarely restart within a page.
  public static func headingIndex(in paragraphs: [LayoutParagraph]) -> Int? {
    paragraphs.lastIndex { isReferencesHeading($0.text) }
  }

  /// Indices of the paragraphs that come before the heading in reading order, plus the
  /// heading itself. Returns every index when the page has no heading.
  ///
  /// A paragraph in a column to the right of the heading's column comes after it, one in a
  /// column to its left comes before it, and otherwise vertical order decides. The column's
  /// right edge is the median over paragraphs aligned with the heading, so a full-width
  /// running header or title cannot widen it. A heading centred over the text area heads
  /// the whole page, so only vertical order decides. Coordinates use a top-left origin.
  public static func indicesBeforeReferences(_ paragraphs: [LayoutParagraph]) -> [Int] {
    let all = Array(paragraphs.indices)
    guard let headingIndex = headingIndex(in: paragraphs) else { return all }
    let heading = paragraphs[headingIndex]
    let size = heading.fontSize > 0 ? heading.fontSize : 10
    let tolerance = max(2, size * 0.5)
    let left = paragraphs.map(\.x).min() ?? 0
    let right = paragraphs.map { $0.x + $0.width }.max() ?? 0
    let middle = (left + right) / 2
    if heading.x > left + size * 2,
       heading.x - tolerance <= middle,
       middle <= heading.x + heading.width + tolerance {
      return all.filter { $0 == headingIndex || paragraphs[$0].y < heading.y }
    }
    let edges = all
      .filter { $0 != headingIndex && abs(paragraphs[$0].x - heading.x) < size * 1.5 }
      .map { paragraphs[$0].x + paragraphs[$0].width }
      .sorted()
    let columnRight = max(
      heading.x + heading.width,
      edges.isEmpty ? 0 : edges[edges.count / 2]
    )
    return all.filter { index in
      if index == headingIndex { return true }
      let paragraph = paragraphs[index]
      if paragraph.x >= columnRight - tolerance { return false }
      if paragraph.x + paragraph.width <= heading.x + tolerance { return true }
      return paragraph.y < heading.y
    }
  }

  /// First one-based page searched for the reference list. Only the second half of the
  /// document is searched, so a table of contents listing "References" cannot match.
  public static func firstSearchedPage(pageCount: Int) -> Int {
    max(1, (pageCount + 1) / 2)
  }
}
