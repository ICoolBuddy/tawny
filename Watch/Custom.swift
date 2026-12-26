import SwiftUI
import TawnyKit

/// Every page of the main screen with one tap: opened by the name at the top left.
struct PagesView: View {
    let page: String
    let go: (String) -> Void
    let edit: () -> Void
    @ObservedObject private var lists = Lists.shared

    var body: some View {
        let all = lists.timelines.entries
        NavigationStack {
            PanePage {
                Button { go(Root.menu) } label: { row("Menu", "square.grid.2x2", page == Root.menu || page == Root.end, .all) }.accessibilityIdentifier("pages.menu").padding(.bottom, 4)
                ForEach(spots("page", all.map(\.id))) { spot in
                    let entry = all[spot.at]
                    Button { go(entry.id) } label: { row(entry.title, entry.feed.image, page == entry.id, Outer.row(spot.at, of: all.count)) }.accessibilityIdentifier("pages.\(entry.id)")
                }
                Button(action: edit) { RowLabel(image: "slider.horizontal.3", title: "Change the lists").pane() }.padding(.top, 4).accessibilityIdentifier("pages.edit")
            }
            .buttonStyle(.safe)
            .screenTitle("Go to")
            .accessibilityIdentifier("pages")
        }
    }

    private func row(_ title: String, _ image: String, _ on: Bool, _ outer: Outer) -> some View {
        RowLabel(image: image, title: title, color: on ? .ink : .amber, words: on ? .ink : .words).pane(outer, on ? Color.amber : .pane).accessibilityAddTraits(on ? .isSelected : [])
    }
}
