import SwiftUI

struct FilterBar: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        HStack(spacing: 10) {
            Button { library.showStarredOnly.toggle() } label: {
                Label("Starred", systemImage: library.showStarredOnly ? "star.fill" : "star")
                    .chip(selected: library.showStarredOnly)
            }
            .buttonStyle(.plain)

            Menu {
                Picker("Author", selection: $library.authorFilter) {
                    Text("All authors").tag(String?.none)
                    ForEach(library.authors, id: \.self) { author in
                        Text(author).tag(String?.some(author))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(library.authorFilter ?? "All authors").lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .chip(selected: library.authorFilter != nil)
            }
            .disabled(library.authors.isEmpty)

            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Theme.background)
    }
}

private extension View {
    func chip(selected: Bool) -> some View {
        font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Theme.background : Theme.text)
            .background(selected ? Theme.accent : Theme.surface, in: Capsule())
    }
}
