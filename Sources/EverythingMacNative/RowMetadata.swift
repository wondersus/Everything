import Foundation

@available(macOS 14, *)
extension Model {
  func cancelMetadata() {
    guard !pendingMetadata.isEmpty else { return }
    metadataQueue.cancelAllOperations()
    pendingMetadata.removeAll()
  }

  /// AppKit can scroll, lay out and refill cells in one main-loop turn.
  /// Enqueue filesystem work for the final viewport only.
  func scheduleVisibleMetadata() {
    guard !metadataScheduled else { return }
    metadataScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.metadataScheduled = false
      self.loadVisibleMetadata(self.visibleRows)
    }
  }

  func loadVisibleMetadata(_ range: NSRange) {
    guard !closed, !offlineCatalog, rowsBelongToCurrentIndex, range.location != NSNotFound else { return }
    let hidden = prefs.hiddenColumns
    if hidden.contains("Size") && hidden.contains("Modified") && hidden.contains("Created") {
      cancelMetadata()
      return
    }
    for (index, operation) in pendingMetadata where !NSLocationInRange(index, range) {
      operation.cancel()
      pendingMetadata.removeValue(forKey: index)
    }
    guard range.location < total else { return }
    let ticket = displayedGeneration
    let metaRev = metadataRevision
    for index in range.location..<min(NSMaxRange(range), total) {
      guard let row = rows[index], !row.metadata_loaded, pendingMetadata[index] == nil else { continue }
      let operation = RowMetadataOperation(row: row) { [weak self] operation, loaded in
        guard let self = self, self.pendingMetadata[index] === operation else { return }
        self.pendingMetadata.removeValue(forKey: index)
        guard !self.closed, !operation.isCancelled, self.displayedGeneration == ticket,
          self.metadataRevision == metaRev, let current = self.rows[index],
          current.id == loaded.id, current.path == loaded.path, !current.metadata_loaded else { return }
        self.rows[index] = loaded
        self.dirtyRows.insert(index)
        self.invalidateTable()
      }
      pendingMetadata[index] = operation
      metadataQueue.addOperation(operation)
    }
  }
}
