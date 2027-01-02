import SwiftData
import SwiftUI
import UIKit

/// ADR 0160：进展页底部 3×2 网格中的「常吃标品」轻量审查列表。
/// 支持首图实拍配图缩略图、关键词搜索、进入即编辑与系统左滑删除。
struct FoodProfileListView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var profiles: [FoodProfile] = []
    @State private var searchText = ""
    @State private var deleteError: String?

    private var filteredProfiles: [FoodProfile] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return profiles }
        return profiles.filter { profile in
            profile.canonicalName.localizedCaseInsensitiveContains(query)
                || (profile.variantSpec?.localizedCaseInsensitiveContains(query) ?? false)
                || (profile.barcode?.localizedCaseInsensitiveContains(query) ?? false)
                || profile.aliases.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        List {
            if filteredProfiles.isEmpty {
                ContentUnavailableView(
                    profiles.isEmpty ? "还没有常吃标品" : "没有匹配的标品",
                    systemImage: "tag",
                    description: Text(
                        profiles.isEmpty
                            ? "拍照记录带营养成分表的饮品或包装食品时可顺手沉淀，也可以在任意饮食详情页一键存为常吃标品。"
                            : "试试更换商品名、口味规格或别名关键词。"
                    )
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(filteredProfiles, id: \.id) { profile in
                    NavigationLink {
                        FoodProfileDetailView(profile: profile, onUpdated: reload)
                    } label: {
                        FoodProfileRow(profile: profile)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            delete(profile)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: "搜索商品名、口味或别名")
        .navigationTitle("常吃标品")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await Task.yield()
            reload()
        }
        .alert("删除失败", isPresented: Binding(get: { deleteError != nil }, set: {
            if !$0 {
                deleteError = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func reload() {
        var descriptor = FetchDescriptor<FoodProfile>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 200
        profiles = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func delete(_ profile: FoodProfile) {
        do {
            try FoodProfileStore.delete(profile, in: modelContext)
            reload()
        } catch {
            deleteError = AppErrorMessage.message(for: error, operation: .delete)
        }
    }
}

private struct FoodProfileRow: View {
    let profile: FoodProfile

    var body: some View {
        HStack(spacing: 12) {
            FoodProfileCoverThumbnail(path: profile.coverImagePath, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .lineLimit(1)
                Text(profile.referenceSummary)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(profile.displayTitle)，\(profile.referenceSummary)")
    }
}

struct FoodProfileCoverThumbnail: View {
    let path: String?
    var size: CGFloat = 48
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppTheme.insetBackground)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "tag.fill")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(AppTheme.mealEmphasis)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppTheme.separator, lineWidth: 0.5)
        }
        .saveableImage(image == nil ? nil : path.map(SaveableImageSource.storedPath))
        .task(id: path) {
            image = nil
            guard let path else { return }
            let loaded = await ImagePipeline.shared.image(
                atStoredPath: path,
                maxPixelSize: 256
            )
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

struct FoodProfileDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let profile: FoodProfile
    var onUpdated: () -> Void = {}

    @State private var canonicalName: String
    @State private var variantSpec: String
    @State private var aliasesText: String
    @State private var referenceAmountText: String
    @State private var referenceUnit: FoodReferenceUnit
    @State private var servingGramsText: String
    @State private var caloriesText: String
    @State private var proteinText: String
    @State private var carbsText: String
    @State private var fatText: String
    @State private var barcode: String
    @State private var notes: String
    @State private var coverPath: String?
    @State private var attachments: [MediaAttachmentReference]
    @State private var showsPhotoPicker = false
    @State private var showsHistoryPhotoPicker = false
    @State private var errorMessage: String?

    init(profile: FoodProfile, onUpdated: @escaping () -> Void = {}) {
        self.profile = profile
        self.onUpdated = onUpdated
        _canonicalName = State(initialValue: profile.canonicalName)
        _variantSpec = State(initialValue: profile.variantSpec ?? "")
        _aliasesText = State(initialValue: profile.aliases.joined(separator: "、"))
        _referenceAmountText = State(initialValue: Self.text(profile.referenceAmount))
        _referenceUnit = State(initialValue: profile.referenceUnit)
        _servingGramsText = State(initialValue: Self.text(profile.servingGrams))
        _caloriesText = State(initialValue: Self.text(profile.caloriesPerReference))
        _proteinText = State(initialValue: Self.text(profile.proteinPerReference))
        _carbsText = State(initialValue: Self.text(profile.carbsPerReference))
        _fatText = State(initialValue: Self.text(profile.fatPerReference))
        _barcode = State(initialValue: profile.barcode ?? "")
        _notes = State(initialValue: profile.notes)
        _coverPath = State(initialValue: profile.coverImagePath)
        _attachments = State(initialValue: profile.mediaAttachments)
    }

    private var hasUnsavedChanges: Bool {
        canonicalName != profile.canonicalName
            || variantSpec != (profile.variantSpec ?? "")
            || aliasesText != profile.aliases.joined(separator: "、")
            || referenceAmountText != Self.text(profile.referenceAmount)
            || referenceUnit != profile.referenceUnit
            || servingGramsText != (Self.text(profile.servingGrams))
            || caloriesText != (Self.text(profile.caloriesPerReference))
            || proteinText != (Self.text(profile.proteinPerReference))
            || carbsText != (Self.text(profile.carbsPerReference))
            || fatText != (Self.text(profile.fatPerReference))
            || barcode != (profile.barcode ?? "")
            || notes != profile.notes
            || coverPath != profile.coverImagePath
            || attachments != profile.mediaAttachments
    }

    var body: some View {
        Form {
            Section("实拍配图与营养表") {
                HStack(spacing: 14) {
                    Menu {
                        Button {
                            showsHistoryPhotoPicker = true
                        } label: {
                            Label("从历史饮食与聊天照片选择", systemImage: "clock.arrow.circlepath")
                        }
                        Button {
                            showsPhotoPicker = true
                        } label: {
                            Label("从系统相册选择", systemImage: "photo.on.rectangle")
                        }
                        if coverPath != nil {
                            Button(role: .destructive) {
                                coverPath = nil
                                attachments = []
                            } label: {
                                Label("清除封面图", systemImage: "trash")
                            }
                        }
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            FoodProfileCoverThumbnail(path: coverPath, size: 72)
                            Image(systemName: "camera.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.onAccent)
                                .padding(5)
                                .background(AppTheme.accent, in: Circle())
                                .offset(x: 4, y: 4)
                        }
                    }
                    .accessibilityLabel("修改标品封面图")

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            showsHistoryPhotoPicker = true
                        } label: {
                            Label("选用历史记录照片", systemImage: "clock.arrow.circlepath")
                                .font(.subheadline)
                        }
                        Button {
                            showsPhotoPicker = true
                        } label: {
                            Label(coverPath == nil ? "从相册添加配图" : "从相册更换配图", systemImage: "photo")
                                .font(.subheadline)
                        }
                    }
                }
                if !attachments.isEmpty {
                    StoredMediaStrip(attachments: attachments)
                }
            }

            Section("商品信息") {
                TextField("规范商品名", text: $canonicalName)
                TextField("规格 / 口味（如 大杯480mL、原味）", text: $variantSpec)
                TextField("常见别名（顿号分隔）", text: $aliasesText)
                TextField("条码（可选）", text: $barcode)
            }

            Section {
                HStack {
                    Text("基准量")
                    Spacer()
                    TextField("100", text: $referenceAmountText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Picker("基准单位", selection: $referenceUnit) {
                    ForEach(FoodReferenceUnit.allCases) { unit in
                        Text(unit.displayName).tag(unit)
                    }
                }
                HStack {
                    Text("单份克重 / 毫升（可选）")
                    Spacer()
                    TextField("未填写", text: $servingGramsText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("营养表基准")
            } footer: {
                Text("更正标品档案只影响之后的引用缩放，不会回改历史餐食快照。")
            }

            Section("每基准营养（未知留空）") {
                nutrientRow("热量 (kcal)", text: $caloriesText)
                nutrientRow("蛋白质 (g)", text: $proteinText)
                nutrientRow("碳水 (g)", text: $carbsText)
                nutrientRow("脂肪 (g)", text: $fatText)
            }

            Section("备注") {
                TextField("可选营养表依据说明", text: $notes, axis: .vertical)
                    .lineLimit(2 ... 5)
            }

            Section {
                Button(role: .destructive) {
                    do {
                        try FoodProfileStore.delete(profile, in: modelContext)
                        onUpdated()
                        dismiss()
                    } catch {
                        errorMessage = AppErrorMessage.message(for: error, operation: .delete)
                    }
                } label: {
                    Label("删除常吃标品", systemImage: "trash")
                }
            }
        }
        .navigationTitle(profile.canonicalName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasUnsavedChanges {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
        }
        .sheet(isPresented: $showsPhotoPicker) {
            MediaPicker(source: .library, allowsVideo: false, selectionLimit: 2) { picked in
                handlePickedImages(picked)
            }
        }
        .sheet(isPresented: $showsHistoryPhotoPicker) {
            FoodProfileHistoricalPhotoPickerSheet { selectedPath in
                handlePickedHistoricalImage(path: selectedPath)
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func nutrientRow(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("—", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }

    private func handlePickedImages(_ picked: [PickedMedia]) {
        var added: [MediaAttachmentReference] = []
        for item in picked {
            if case let .image(data) = item,
               let path = try? MediaStore.saveImage(data)
            {
                added.append(MediaAttachmentReference(kind: .image, path: path))
            }
        }
        guard !added.isEmpty else { return }
        attachments = added
        coverPath = added.first?.path
    }

    private func handlePickedHistoricalImage(path: String) {
        let copy = FoodProfileStore.cloneImageAttachments([
            MediaAttachmentReference(kind: .image, path: path)
        ])
        guard let newCover = copy.coverPath else {
            errorMessage = "无法读取该历史原图，请尝试其他照片。"
            return
        }
        attachments = copy.cloned
        coverPath = newCover
    }

    /// 不加千分位，保证 `Double` 能读回。
    private static func text(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(0 ... 1)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) ?? ""
    }

    private func syncDraft() {
        canonicalName = profile.canonicalName
        variantSpec = profile.variantSpec ?? ""
        aliasesText = profile.aliases.joined(separator: "、")
        referenceAmountText = Self.text(profile.referenceAmount)
        servingGramsText = Self.text(profile.servingGrams)
        caloriesText = Self.text(profile.caloriesPerReference)
        proteinText = Self.text(profile.proteinPerReference)
        carbsText = Self.text(profile.carbsPerReference)
        fatText = Self.text(profile.fatPerReference)
        barcode = profile.barcode ?? ""
        notes = profile.notes
    }

    private func save() {
        let trimmedName = canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "商品名称不能为空。"
            return
        }
        guard let amount = Double(referenceAmountText.trimmingCharacters(in: .whitespacesAndNewlines)),
              amount > 0
        else {
            errorMessage = "基准量必须是大于 0 的数字。"
            return
        }
        profile.canonicalName = trimmedName
        let trimmedSpec = variantSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.variantSpec = trimmedSpec.isEmpty ? nil : trimmedSpec
        profile.aliases = aliasesText
            .components(separatedBy: CharacterSet(charactersIn: "、,，"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        profile.referenceAmount = amount
        profile.referenceUnit = referenceUnit
        profile.servingGrams = Double(servingGramsText.trimmingCharacters(in: .whitespacesAndNewlines))
        profile.caloriesPerReference = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines))
        profile.proteinPerReference = Double(proteinText.trimmingCharacters(in: .whitespacesAndNewlines))
        profile.carbsPerReference = Double(carbsText.trimmingCharacters(in: .whitespacesAndNewlines))
        profile.fatPerReference = Double(fatText.trimmingCharacters(in: .whitespacesAndNewlines))
        let trimmedBarcode = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.barcode = trimmedBarcode.isEmpty ? nil : trimmedBarcode
        profile.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.mediaAttachments = attachments
        profile.coverImagePath = coverPath
        profile.updatedAt = .now
        do {
            try modelContext.save()
            syncDraft()
            onUpdated()
        } catch {
            modelContext.rollback(refreshing: profile)
            errorMessage = AppErrorMessage.message(for: error, operation: .save)
        }
    }
}

private struct FoodProfileHistoricalPhotoPickerSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let onSelect: (String) -> Void

    @State private var photoPaths: [String] = []

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        NavigationStack {
            Group {
                if photoPaths.isEmpty {
                    ContentUnavailableView(
                        "暂无可复用的历史照片",
                        systemImage: "photo.on.rectangle.angled",
                        description: Text("你拍照记录饮食或发给教练的照片都会显示在这里，无需重复拍摄。")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(photoPaths, id: \.self) { path in
                                Button {
                                    onSelect(path)
                                    dismiss()
                                } label: {
                                    FoodProfileCoverThumbnail(path: path, size: 110)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("选用这张历史照片作为标品封面")
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .background(AppTheme.pageBackground)
            .navigationTitle("选择历史照片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                await Task.yield()
                loadHistoricalPhotos()
            }
        }
    }

    private func loadHistoricalPhotos() {
        var seen = Set<String>()
        var collected: [String] = []

        var mealDescriptor = FetchDescriptor<MealEntry>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        mealDescriptor.fetchLimit = 60
        let meals = (try? modelContext.fetch(mealDescriptor)) ?? []
        for meal in meals {
            for attachment in meal.mediaAttachments where attachment.kind == .image {
                if seen.insert(attachment.path).inserted {
                    collected.append(attachment.path)
                }
            }
        }

        var messageDescriptor = FetchDescriptor<CoachMessage>(
            predicate: #Predicate { !$0.isFromCoach },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        messageDescriptor.fetchLimit = 80
        let messages = (try? modelContext.fetch(messageDescriptor)) ?? []
        for message in messages {
            for attachment in message.mediaAttachments where attachment.kind == .image {
                if seen.insert(attachment.path).inserted {
                    collected.append(attachment.path)
                }
            }
        }

        photoPaths = Array(collected.prefix(60))
    }
}
