import DMCore
import SwiftUI

struct ReactionBadge: View {
    let reactions: [MessageReaction]
    let palette: ThemePalette?

    private var emojis: [String] { Array(Set(reactions.map(\.emoji))).sorted() }
    private var summary: String {
        emojis.map { emoji in
            let count = reactions.filter { $0.emoji == emoji }.count
            return "\(emoji): \(count) \(count == 1 ? "reaction" : "reactions")"
        }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(emojis.prefix(3)), id: \.self) { Text($0).font(.system(size: 18)) }
            if reactions.count > 1 { Text(reactions.count.formatted()).font(.caption2.weight(.semibold)) }
        }
        .fixedSize()
        .foregroundStyle(palette?.incomingText ?? .primary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(palette?.incoming ?? Color(nsColor: .controlBackgroundColor), in: Capsule())
        .overlay { Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .help(summary)
    }

}
