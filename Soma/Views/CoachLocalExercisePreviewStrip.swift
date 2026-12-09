import SwiftData
import SwiftUI

struct CoachLocalExercisePreviewStrip: View {
    @Environment(\.modelContext) private var modelContext
    let exerciseIDs: [Int64]
    @State private var exercises: [ExerciseDefinition] = []

    var body: some View {
        if !exercises.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(exercises, id: \.id) { exercise in
                    NavigationLink {
                        ExerciseDetailView(exercise: exercise)
                    } label: {
                        card(for: exercise)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看离线动作图：\(exercise.canonicalName)")
                }
            }
            .task(id: exerciseIDs) {
                loadExercises()
            }
        } else {
            Color.clear
                .frame(width: 0, height: 0)
                .task(id: exerciseIDs) {
                    loadExercises()
                }
        }
    }

    private func card(for exercise: ExerciseDefinition) -> some View {
        HStack(spacing: 12) {
            ExerciseArtworkView(
                reference: exercise.preferredActionIllustration,
                contentMode: .fill
            )
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(AppTheme.separator, lineWidth: 0.5)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(exercise.canonicalName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .lineLimit(1)

                let muscles = MuscleGroupMapping.displayNames(exercise.primaryMuscles)
                if !muscles.isEmpty {
                    Text(muscles.prefix(3).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text("离线动作示意图 · 点击查看要点与历史")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(AppTheme.separator, lineWidth: 0.5)
        }
    }

    private func loadExercises() {
        var resolved: [ExerciseDefinition] = []
        for businessID in exerciseIDs {
            var descriptor = FetchDescriptor<ExerciseDefinition>(
                predicate: #Predicate { $0.businessID == businessID }
            )
            descriptor.fetchLimit = 1
            if let found = try? modelContext.fetch(descriptor).first, !found.isArchived {
                resolved.append(found)
            }
        }
        exercises = resolved
    }
}
