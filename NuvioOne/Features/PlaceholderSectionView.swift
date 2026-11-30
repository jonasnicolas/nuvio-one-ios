import SwiftUI

/// Stand-in screen for a section whose port phase has not landed yet.
struct PlaceholderSectionView: View {
    let section: AppSection

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label(section.title, systemImage: section.icon)
            } description: {
                Text("This section arrives in phase \(section.phase) of the port.")
            }
            .navigationTitle(section.title)
        }
    }
}
