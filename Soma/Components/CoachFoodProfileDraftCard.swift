import SwiftData
import SwiftUI
import UIKit

/// 教练对话流内的「推荐存为常吃标品」一键确认卡：
/// 当记录的餐食中包含带营养成分表/固定规格的标品且本地尚未建档时展示，
/// 用户只需轻点一次即可直接把该标品（不含同餐非标品）及首拍配图存入「常吃标品」。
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
                Text(savedProfile == nil ? "发现新标品 · 可一键存入常吃标品" : "已存入常吃标品")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(savedProfile == nil ? AppTheme.mealEmphasis : AppTheme.success)
                Spacer()
            }

            HStack(alignment: .top, spacing: 12) {
                FoodProfileCoverThumbnail(path: savedProfile?.coverImagePath ?? payload.coverImagePath, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(payload.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(payload.referenceSummary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let servingHint = payload.servingHint {
                        Text(servingHint)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let savedProfile {
                NavigationLink {
                    FoodProfileDetailView(profile: savedProfile)
                } label: {
                    HStack(spacing: 6) {
                        Text("查看标品档案")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: AppTheme.minimumTapTarget)
                    .background(AppTheme.insetBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    confirmSave()
                } label: {
                    Label("确认存为标品", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .appPrimaryButtonStyle()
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
