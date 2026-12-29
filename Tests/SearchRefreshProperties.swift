import Foundation

/// Runs against the same state and sort keys used by AppKit and SwiftUI.
enum SearchRefreshProperties {
  static func run() throws {
    // Include date aliases, property/content filters, compound expressions and
    // names unknown to the UI. A new engine keyword must not silently go stale.
    let keys = """
      size dm datemodified dc datecreated da dateaccessed frn fileid tag tags title artist author authors album
      genre track comment width height bitdepth orientation pages keywords camera codec creator uti findercomment
      dimension dimensions pixels duration content utf8content utf16content utf16lecontent utf16becontent dupe
      namedupe sizedupe dmdupe attribdupe unique distinct attrib attributes macroWithSize futureMetadataType
      """.split(whereSeparator: \.isWhitespace)
    var expressions = 0
    for key in keys {
      for prefix in ["", "test ", "(", "!"] {
        for name in [String(key), key.uppercased()] {
          let expression = prefix + name + ":example"
          for inDirectory in [false, true] {
            let query = inDirectory ? "report" : expression
            let directory = inDirectory ? expression : ""
            precondition(SearchState.dependsOnMetadata(query: query, directory: directory, collection: .all,
              sortKey: SavedSearchSort.relevance), expression)
            expressions += 1
          }
        }
      }
    }
    let byName = ["", "filename", "fullPath", SavedSearchSort.relevance]
    let byAttributes = ["logicalSize", "size", "mtime", "ctime", "futureAttribute"]
    for collection in FileCollection.allCases {
      for key in byName + byAttributes {
        for query in ["", "project.zip", "笔记", "a ?", "  ", "*.pdf", "regular", "ABCD"] {
          let refresh = SearchState.dependsOnMetadata(query: query, directory: "/Fixtures",
            collection: collection, sortKey: key)
          precondition(refresh == (byAttributes.contains(key) || collection == .recent))
        }
      }
    }
    for tenths in 0...110 {
      let elapsed = TimeInterval(tenths) / 10
      precondition(SearchState.refreshDue(after: elapsed) == (tenths >= 10))
      precondition(SearchState.refreshDue(after: elapsed, backfilling: true) == (tenths >= 100))
    }
    // Older saved searches omit the optional modes. Toggling fuzzy must preserve
    // unrelated flags and exclude simultaneous path, word or regex matching.
    let legacy = Data(#"{"query":"海记","directory":"","sensitive":false}"#.utf8)
    let decoded = try JSONDecoder().decode(SearchState.self, from: legacy)
    precondition(decoded.flags == nil && decoded.query == "海记" && decoded.collectionID == nil)
    for flags in UInt8.min...UInt8.max {
      let fuzzy = SearchState.setting(SearchState.fuzzy, enabled: true, in: flags)
      precondition(fuzzy & 7 == 0 && fuzzy & SearchState.fuzzy != 0)
      precondition((flags ^ fuzzy) & ~(7 | SearchState.fuzzy) == 0)
      for bit: UInt8 in [1, 2, 4] {
        let value = SearchState.setting(bit, enabled: true, in: fuzzy)
        precondition(value & SearchState.fuzzy == 0 && value & bit != 0)
      }
    }
    print("Search refresh properties passed (\(expressions) filter cases, \(FileCollection.allCases.count) collections, 256 flag sets)")
  }
}
