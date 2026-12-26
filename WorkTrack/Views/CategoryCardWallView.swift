import SwiftUI
import UIKit

struct CategoryCardWallView: View {
    let tasks: [WorkTask]
    let onSelectCategory: (String) -> Void
    let onCreateNewTask: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private struct CategoryBucket: Identifiable {
        let id: String
        let name: String
        let tasks: [WorkTask]
        let accentColor: TaskTagColor
        let overdueCount: Int
    }

    private var buckets: [CategoryBucket] {
        let grouped = Dictionary(grouping: tasks) { task in
            let trimmed = task.categoryTag.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "日常工作" : trimmed
        }

        return grouped
            .map { name, items in
                let sorted = items.sorted {
                    if $0.isOverdue != $1.isOverdue { return $0.isOverdue && !$1.isOverdue }
                    if $0.priority.rawValue != $1.priority.rawValue { return $0.priority.rawValue > $1.priority.rawValue }
                    return $0.updatedAt > $1.updatedAt
                }
                return CategoryBucket(
                    id: name,
                    name: name,
                    tasks: sorted,
                    accentColor: sorted.first?.tagColor ?? .sky,
                    overdueCount: sorted.filter(\.isOverdue).count
                )
            }
            .sorted {
                if $0.tasks.count != $1.tasks.count { return $0.tasks.count > $1.tasks.count }
                return $0.name < $1.name
            }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155), spacing: 14)],
                spacing: 14
            ) {
                ForEach(buckets) { bucket in
                    Button {
                        onSelectCategory(bucket.name)
                    } label: {
                        paperCategoryCard(bucket)
                    }
                    .buttonStyle(.plain)
                }

                // Trailing "+ 新建待办" paper card
                Button(action: onCreateNewTask) {
                    VStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("新建待办")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 176)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.65))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(
                                        Color.primary.opacity(0.14),
                                        style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])
                                    )
                            )
                    )
                }
                .buttonStyle(.plain)
            }
            .adaptiveScreenContainer()
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
    }

    private func paperCategoryCard(_ bucket: CategoryBucket) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Subtle top accent bar
            Capsule()
                .fill(bucket.accentColor.gradient)
                .frame(width: 28, height: 3.5)

            // Preview task lines
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(bucket.tasks.prefix(5))) { item in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(item.tagColor.swiftUIColor)
                            .frame(width: 4.5, height: 4.5)
                        Text(item.title)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(item.tagColor.swiftUIColor)
                            .lineLimit(1)
                    }
                }
                if bucket.tasks.count > 5 {
                    Text("还有 \(bucket.tasks.count - 5) 项...")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 9)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 4)

            HStack(alignment: .center) {
                Text(bucket.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if bucket.overdueCount > 0 {
                    Circle()
                        .fill(TaskTagColor.coral.swiftUIColor)
                        .frame(width: 7, height: 7)
                }

                Text("\(bucket.tasks.count)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(bucket.accentColor.swiftUIColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(bucket.accentColor.swiftUIColor.opacity(0.14))
                    )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 176, maxHeight: 176, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    bucket.accentColor.swiftUIColor.opacity(colorScheme == .dark ? 0.12 : 0.06),
                                    Color.clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(bucket.accentColor.swiftUIColor.opacity(0.20), lineWidth: 1)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.05),
                    radius: 8,
                    x: 0,
                    y: 4
                )
        )
    }
}
