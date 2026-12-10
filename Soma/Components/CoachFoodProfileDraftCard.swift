import SwiftData
import SwiftUI
import UIKit

/// 教练对话流内的「推荐存为常吃标品」一键确认卡：
/// 与 `MealInlineEditorCards` 保持一致的柔和语义按钮与紧凑卡片视觉语言，
/// 并订阅 `ModelContext.didSave` 保持已存入状态实时同步。
struct CoachFoodProfileDraftCard: View {
    @Environment(\.modelContext) private var modelContext
    let payload: FoodProfileDraftPayload

    @State private var savedProfile: FoodProfile?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: savedProfile == nil ? "tag.fill" : "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(savedProfile == nil ? AppTheme.mealEmphasis : AppTheme.success)
                Text(savedProfile == nil ? "推荐存为常吃标品" : "已存入常吃标品")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(savedProfile == nil ? AppTheme.mealEmphasis : AppTheme.success)
                Spacer()
                if let servingHint = payload.servingHint {
                    Text(servingHint)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                FoodProfileCoverThumbnail(path: savedProfile?.coverImagePath ?? payload.coverImagePath, size: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(payload.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(payload.referenceSummary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let savedProfile {
                NavigationLink {
                    FoodProfileDetailView(profile: savedProfile)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.success)
                        Text("已存入常吃标品 · 查看档案")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(
                        AppTheme.insetBackground,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            } else {
                Button {
                    confirmSave()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                            .font(.caption.weight(.semibold))
                        Text("存入常吃标品")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(
                        AppTheme.mealSoftTint,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .foregroundStyle(AppTheme.mealAccent)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("确认将\(payload.displayTitle)存为常吃标品")
                .accessibilityIdentifier("coach-food-profile-draft-confirm")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(AppTheme.separator, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .task(id: payload.variantIdentityKey) {
            lookupExistingProfile()
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { notification in
            guard let source = notification.object as? ModelContext,
                  source.container === modelContext.container
            else { return }
            lookupExistingProfile()
        }
        .alert("标品未保存", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func lookupExistingProfile() {
        let targetKey = payload.variantIdentityKey
        let profiles = (try? modelContext.fetch(FetchDescriptor<FoodProfile>())) ?? []
        savedProfile = profiles.first { $0.variantIdentityKey == targetKey }
    }

    private func confirmSave() {
        do {
            let result = try FoodProfileStore.saveOrUpdate(payload.saveInput(), in: modelContext)
            savedProfile = result.profile
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch {
            errorMessage = AppErrorMessage.message(for: error, operation: .save)
        }
    }
}
