import SwiftUI

/// Floating glass capsule at the top of each tab: its name, the state badge, "방금 갱신".
struct TitlePill: View {
    let title: String
    var badge: String? = nil
    var badgeTint: Tint = .inactive
    var updated: Date? = nil

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 17, weight: .bold))
            if let badge {
                HStack(spacing: 5) {
                    Circle().fill(Theme.color(badgeTint)).frame(width: 7, height: 7)
                    Text(badge)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.badgeText(badgeTint))
                }
            }
            if let updated {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Format.updatedAgo(updated, now: context.date))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: Theme.pillHeight)
        .glassSurface(Capsule())
    }
}
