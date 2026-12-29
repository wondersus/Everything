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
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  private var useGlass: Bool {
    if #available(macOS 26, *) { return !reduceTransparency && contrast != .increased }
    return false
  }
  var body: some View {
    let active = model.tabs[model.tabIndex].id
    HStack(spacing: 8) {
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          ControlGlassGroup {
            LazyHStack(spacing: 8) {
              ForEach(model.tabs) { tab in
                tabButton(tab.id, state: tab.id == active ? model.currentSearchState : tab.state,
                  selected: tab.id == active)
              }
            }.padding(.horizontal, 3)
          }
        }.frame(height: 38).scrollIndicators(.hidden)
          .onChange(of: active, initial: true) { _, id in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { proxy.scrollTo(id) }
          }
      }
      Button {
        model.newQueryTab()
      } label: {
        Image(systemName: "plus").frame(width: FieldMetrics.labelHeight, height: FieldMetrics.labelHeight)
      }
      .everythingButtonStyle(shape: .circle).controlSize(.regular)
      .accessibilityLabel("新建搜索标签页").help("新建搜索标签页（⌘T）")
    }.font(BrandType.body).padding(.horizontal, 14).padding(.vertical, 2)
  }

  @ViewBuilder private func tabButton(_ id: UUID, state: SearchState, selected: Bool) -> some View {
    let title = state.query.isEmpty
      ? (FileCollection(rawValue: state.collectionID ?? "")?.title ?? "全部文件") : state.query
    let tint = selected ? Color.accentColor.opacity(0.22) : nil
    let controls = HStack(spacing: 0) {
      Button {
        if let i = model.tabs.firstIndex(where: { $0.id == id }) { model.selectQueryTab(i) }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: selected ? "checkmark.circle.fill" : "magnifyingglass")
            .font(.caption).frame(width: 14).accessibilityHidden(true)
          Text(title).lineLimit(1).truncationMode(.tail)
        }.padding(.leading, 11).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).help(title).accessibilityAddTraits(selected ? .isSelected : [])
      Button {
        if let i = model.tabs.firstIndex(where: { $0.id == id }) { model.closeQueryTab(i) }
      } label: {
        Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
          .frame(width: 26, height: 26).contentShape(Rectangle())
      }.buttonStyle(.borderless).buttonBorderShape(.circle)
        .accessibilityLabel("关闭「\(title)」").help("关闭「\(title)」")
    }.padding(.trailing, 3).frame(width: 158)
      .background {
        if !useGlass {
          Capsule().fill(Color(nsColor: .controlBackgroundColor))
            .overlay { Capsule().fill(tint ?? .clear) }
            .overlay {
              Capsule().strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor),
                lineWidth: selected ? 2 : 1)
            }.allowsHitTesting(false)
        }
      }
    if #available(macOS 26, *) {
      controls.glassEffect(useGlass ? .regular.tint(tint).interactive() : .identity, in: .capsule)
    } else {
      controls
    }
  }
}
