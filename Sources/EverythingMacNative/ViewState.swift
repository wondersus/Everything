import SwiftUI

// The 27 SDK also exports a State macro whose plug-in ships only in full Xcode.
// This explicit reference selects the public SwiftUI DynamicProperty wrapper.
typealias ViewState<Value> = SwiftUI.State<Value>
