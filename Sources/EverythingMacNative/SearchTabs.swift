import SwiftUI

struct QueryTab: Identifiable {
  let id = UUID()
  var state = SearchState(query: "", directory: "", sensitive: false)
  var back: [SearchState] = []
  var forward: [SearchState] = []
}

@available(macOS 14, *)
extension Model {
  func keepNavigation(_ state: SearchState) {
    guard tabs.indices.contains(tabIndex), tabs[tabIndex].state != state else { return }
    var tab = tabs[tabIndex]
    if tab.back.last != tab.state { tab.back.append(tab.state) }
    if tab.back.count > 100 { tab.back.removeFirst() }
    tab.forward.removeAll()
    tab.state = state
    tabs[tabIndex] = tab
  }
  func newQueryTab() {
    keepNavigation(currentSearchState)
    tabs.append(QueryTab(state: .initial(fuzzy: prefs.defaultFuzzy)))
    tabIndex = tabs.count - 1
    restoreSearch(tabs[tabIndex].state, record: false)
  }
  func selectQueryTab(_ i: Int) {
    guard tabs.indices.contains(i), i != tabIndex else { return }
    keepNavigation(currentSearchState)
    tabIndex = i
    restoreSearch(tabs[i].state, record: false)
  }
  func closeQueryTab(_ i: Int) {
    guard tabs.count > 1, tabs.indices.contains(i) else { return }
    let current = tabIndex
    tabs.remove(at: i)
    tabIndex = i < current ? current - 1 : min(current, tabs.count - 1)
    if i == current { restoreSearch(tabs[tabIndex].state, record: false) }
  }
  func travel(backward: Bool) {
    keepNavigation(currentSearchState)
    var tab = tabs[tabIndex]
    let next = backward ? tab.back.popLast() : tab.forward.popLast()
    guard let next else { return }
    if backward { tab.forward.append(tab.state) } else { tab.back.append(tab.state) }
    tab.state = next
    tabs[tabIndex] = tab
    restoreSearch(next, record: false)
  }
}

@available(macOS 14, *)
struct QueryTabBar: View {
  let model: Model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    HStack(spacing: 4) {
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          HStack(spacing: 4) {
            ForEach(Array(model.tabs.enumerated()), id: \.element.id) { i, tab in
              let state = i == model.tabIndex ? model.currentSearchState : tab.state
              let title =
                state.query.isEmpty
                ? (FileCollection(rawValue: state.collectionID ?? "")?.title ?? "全部文件")
                : state.query
              HStack(spacing: 5) {
                Button {
                  model.selectQueryTab(i)
                } label: {
                  HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.caption2)
                    Text(title).lineLimit(1).truncationMode(.tail)
                  }.padding(.vertical, 5)
                }.buttonStyle(.plain).help(title).accessibilityAddTraits(
                  i == model.tabIndex ? .isSelected : [])
                Button {
                  model.closeQueryTab(i)
                } label: {
                  Image(systemName: "xmark").font(.system(size: 9)).frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("关闭「\(title)」")
              }.padding(.horizontal, 8).frame(maxWidth: 200)
                .background(
                  i == model.tabIndex ? Color.accentColor.opacity(0.15) : .clear, in: Capsule()
                )
                .id(tab.id)
            }
          }
        }.scrollIndicators(.hidden)
          .onChange(of: model.tabs[model.tabIndex].id, initial: true) { _, id in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { proxy.scrollTo(id) }
          }
      }
      Button {
        model.newQueryTab()
      } label: {
        Image(systemName: "plus")
      }
      .controlSize(.small).everythingButtonStyle().accessibilityLabel("新建搜索标签页")
    }.font(BrandType.body).padding(.horizontal, 14).padding(.vertical, 4)
  }
}
