import SwiftData
import SwiftUI

struct GymLibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \GymProfile.createdAt) private var gyms: [GymProfile]
    @Query(sort: \GymEquipment.createdAt) private var equipment: [GymEquipment]

    init() {
        var gymDescriptor = FetchDescriptor<GymProfile>(
            sortBy: [SortDescriptor(\.createdAt)]
        )
        gymDescriptor.fetchLimit = 100
        _gyms = Query(gymDescriptor)

        var equipmentDescriptor = FetchDescriptor<GymEquipment>(
            sortBy: [SortDescriptor(\.createdAt)]
        )
        equipmentDescriptor.fetchLimit = 1000
        _equipment = Query(equipmentDescriptor)
    }

    var body: some View {
        let equipmentCounts = Dictionary(grouping: equipment, by: \.gymID)
            .mapValues(\.count)
        List {
            if gyms.isEmpty {
                ContentUnavailableView(
                    "还没有健身房",
                    systemImage: "dumbbell",
                    description: Text("在教练对话里发送健身房照片，AI 会自动创建并识别器械。")
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(gyms) { gym in
                        HStack(spacing: 10) {
                            NavigationLink {
                                GymDetailView(gym: gym)
                            } label: {
                                GymLibraryRow(
                                    gym: gym,
                                    equipmentCount: equipmentCounts[gym.id, default: 0]
                                )
                            }

                            Button {
                                StructuredDataStore.activateGym(gym, in: modelContext)
                            } label: {
                                Image(systemName: gym.isCurrent ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(gym.isCurrent ? AppTheme.trainingAccent : Color.secondary.opacity(0.45))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(gym.isCurrent ? "当前健身房" : "设为当前健身房")
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                StructuredDataStore.deleteGym(
                                    gym,
                                    in: modelContext
                                )
                            } label: {
                                Image(systemName: "trash")
                            }
                            .accessibilityLabel("删除健身房")
                            .tint(.red)
                        }
                    }
                } footer: {
                    Text("新建和更新都通过教练对话完成；点右侧圆圈可直接切换当前健身房。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .appPageBackground()
        .navigationTitle("健身房")
    }
}

private struct GymLibraryRow: View {
    let gym: GymProfile
    let equipmentCount: Int

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if gym.coverImagePath != nil {
                    LocalImageView(path: gym.coverImagePath)
                } else {
                    ZStack {
                        AppTheme.trainingSoftTint
                        Image(systemName: "dumbbell.fill")
                            .foregroundStyle(AppTheme.trainingAccent)
                    }
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(gym.name)
                        .font(.headline)
                    if gym.isCurrent {
                        Text("当前")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.trainingAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppTheme.trainingSoftTint, in: Capsule())
                    }
                }
                Text("\(equipmentCount) 件器械 · \(gym.notes.isEmpty ? "等待 AI 解析" : gym.notes)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

struct GymDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var equipment: [GymEquipment]
    @Query private var media: [GymMedia]
    let gym: GymProfile
    @State private var editingGym: GymProfile?
    @State private var editingEquipment: GymEquipment?
    @State private var deletingEquipment: GymEquipment?
    @Namespace private var mediaZoomNamespace
    @State private var presentedPhoto: MediaAttachmentReference?
    @State private var confirmsGymDeletion = false

    init(gym: GymProfile) {
        self.gym = gym
        let gymID = gym.id
        _equipment = Query(FetchDescriptor<GymEquipment>(
            predicate: #Predicate { $0.gymID == gymID },
            sortBy: [SortDescriptor(\.createdAt)]
        ))
        _media = Query(FetchDescriptor<GymMedia>(
            predicate: #Predicate { $0.gymID == gymID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        ))
    }

    private var photos: [MediaAttachmentReference] {
        let recorded = media
            .map { MediaAttachmentReference(kind: .image, path: $0.path) }
        if !recorded.isEmpty {
            return recorded
        }
        return gym.coverImagePath.map {
            [MediaAttachmentReference(kind: .image, path: $0)]
        } ?? []
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                gymPhoto

                if !gym.notes.isEmpty {
                    AppCard {
                        VStack(alignment: .leading, spacing: 7) {
                            Label("AI 环境解析", systemImage: "sparkles")
                                .font(.headline)
                                .foregroundStyle(AppTheme.trainingAccent)
                            Text(gym.notes)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("支持的器械")
                            .font(.headline)
                        Spacer()
                        Text("\(equipment.count) 件")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if equipment.isEmpty {
                        EmptyStateCard(
                            icon: "viewfinder",
                            title: "等待识别",
                            message: "把这个健身房的器械照片发给教练，AI 解析结果会出现在这里。"
                        )
                    } else {
                        AppCard {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(equipment.enumerated()), id: \.element.id) { index, item in
                                    HStack(alignment: .top, spacing: 8) {
                                        EquipmentReviewRow(item: item)

                                        Menu {
                                            Button("编辑", systemImage: "pencil") {
                                                editingEquipment = item
                                            }
                                            Button("删除", systemImage: "trash", role: .destructive) {
                                                deletingEquipment = item
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .frame(width: 30, height: 36)
                                        }
                                        .accessibilityLabel("\(item.name)操作")
                                    }
                                    if index < equipment.count - 1 {
                                        Divider().padding(.leading, 52)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .appPageBackground()
        .navigationTitle(gym.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(uiColor: .systemGroupedBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !gym.isCurrent {
                        Button("设为当前健身房", systemImage: "checkmark.circle") {
                            StructuredDataStore.activateGym(gym, in: modelContext)
                        }
                    }
                    Button("编辑健身房", systemImage: "pencil") {
                        editingGym = gym
                    }
                    Button("删除健身房", systemImage: "trash", role: .destructive) {
                        confirmsGymDeletion = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("健身房操作")
            }
        }
        .sheet(item: $editingGym) { item in
            GymProfileEditor(gym: item)
        }
        .sheet(item: $editingEquipment) { item in
            GymEquipmentEditor(item: item)
        }
        .mediaViewerCover(
            item: $presentedPhoto,
            attachments: photos,
            namespace: mediaZoomNamespace,
            deletionTitle: "从健身房中移除这张照片？",
            deletionMessage: "只会从健身房档案解除关联；聊天中的原始照片和系统相册不会删除。",
            onDelete: {
                MediaAssociationStore.detachGymPhoto(
                    at: $0.path,
                    from: gym,
                    equipment: equipment,
                    media: media,
                    in: modelContext
                )
            }
        )
        .alert("删除这个健身房？", isPresented: $confirmsGymDeletion) {
            Button("删除", role: .destructive) {
                StructuredDataStore.deleteGym(
                    gym,
                    in: modelContext
                )
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("健身房、AI 环境解析和器械列表会被删除，原始聊天与媒体文件仍会保留。")
        }
        .alert(
            "删除器械？",
            isPresented: Binding(
                get: { deletingEquipment != nil },
                set: {
                    if !$0 {
                        deletingEquipment = nil
                    }
                }
            ),
            presenting: deletingEquipment
        ) { item in
            Button("删除", role: .destructive) {
                modelContext.delete(item)
                try? modelContext.save()
                deletingEquipment = nil
            }
            Button("取消", role: .cancel) {
                deletingEquipment = nil
            }
        } message: { item in
            Text("“\(item.name)”会从这个健身房的支持器械中移除。")
        }
    }

    @ViewBuilder
    private var gymPhoto: some View {
        if !photos.isEmpty {
            AppCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("上传的照片")
                            .font(.headline)
                        Spacer()
                        Text("\(photos.count) 张")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(photos) { photo in
                                Button {
                                    presentedPhoto = photo
                                } label: {
                                    LocalImageView(path: photo.path)
                                }
                                .buttonStyle(.plain)
                                .mediaZoomSource(id: photo.id, in: mediaZoomNamespace)
                                .accessibilityLabel("放大查看这张健身房照片")
                                .containerRelativeFrame(.horizontal, count: 1, spacing: 10)
                                .frame(height: 176)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .frame(height: 176)
                }
            }
        } else {
            EmptyStateCard(
                icon: "photo.badge.plus",
                title: "还没有健身房照片",
                message: "直接在教练对话中拍照或选择照片，AI 会自动归入当前健身房。"
            )
        }
    }
}

private struct GymProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(LocationContextService.self) private var locationContext
    let gym: GymProfile
    @State private var name: String
    @State private var notes: String
    @State private var latitude: Double?
    @State private var longitude: Double?
    @State private var locationLabel: String?
    @State private var locationAccuracy: Double?
    @State private var locationUpdatedAt: Date?
    @State private var matchRadiusMeters: Double
    @State private var locationMessage: String?
    @State private var saveError: String?

    init(gym: GymProfile) {
        self.gym = gym
        _name = State(initialValue: gym.name)
        _notes = State(initialValue: gym.notes)
        _latitude = State(initialValue: gym.latitude)
        _longitude = State(initialValue: gym.longitude)
        _locationLabel = State(initialValue: gym.locationLabel)
        _locationAccuracy = State(initialValue: gym.locationAccuracy)
        _locationUpdatedAt = State(initialValue: gym.locationUpdatedAt)
        _matchRadiusMeters = State(initialValue: gym.matchRadiusMeters)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("健身房") {
                    TextField("名称", text: $name)
                    TextField("AI 环境解析（可空）", text: $notes, axis: .vertical)
                        .lineLimit(2 ... 8)
                }

                Section {
                    if latitude != nil, longitude != nil {
                        LabeledContent(
                            "已绑定",
                            value: locationLabel?.nilIfEmpty ?? "当前位置"
                        )
                        Stepper(
                            "匹配范围 \(Int(matchRadiusMeters)) 米",
                            value: $matchRadiusMeters,
                            in: 50 ... 500,
                            step: 50
                        )
                        Button("移除场馆位置", systemImage: "location.slash", role: .destructive) {
                            latitude = nil
                            longitude = nil
                            locationLabel = nil
                            locationAccuracy = nil
                            locationUpdatedAt = nil
                            locationMessage = nil
                        }
                    }

                    Button {
                        captureLocation()
                    } label: {
                        if locationContext.isRequesting {
                            HStack {
                                ProgressView()
                                Text("正在获取当前位置…")
                            }
                        } else {
                            Label(
                                latitude == nil ? "绑定当前位置" : "更新当前位置",
                                systemImage: "location.fill"
                            )
                        }
                    }
                    .disabled(locationContext.isRequesting)

                    if let locationMessage {
                        Text(locationMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("场馆位置")
                } footer: {
                    Text("只用于发送时识别本次健身房，不会持续跟踪，也不会自动改变全局当前健身房。")
                }
            }
            .scrollContentBackground(.hidden)
            .appPageBackground()
            .navigationTitle("编辑健身房")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        gym.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        gym.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        gym.latitude = latitude
                        gym.longitude = longitude
                        gym.locationLabel = locationLabel
                        gym.locationAccuracy = locationAccuracy
                        gym.locationUpdatedAt = locationUpdatedAt
                        gym.matchRadiusMeters = matchRadiusMeters
                        do {
                            try modelContext.save()
                            dismiss()
                        } catch {
                            modelContext.rollback(refreshing: gym)
                            saveError = AppErrorMessage.message(for: error, operation: .save)
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !hasChanges)
                }
            }
            .editorSaveFailureAlert($saveError)
        }
    }

    private var hasChanges: Bool {
        name != gym.name || notes != gym.notes || latitude != gym.latitude || longitude != gym.longitude
            || locationUpdatedAt != gym.locationUpdatedAt || matchRadiusMeters != gym.matchRadiusMeters
    }

    private func captureLocation() {
        Task {
            guard let snapshot = await locationContext.requestSnapshot() else {
                locationMessage = "未能获取位置；请检查系统定位权限后重试。"
                return
            }
            latitude = snapshot.latitude
            longitude = snapshot.longitude
            locationLabel = snapshot.displayName
            locationAccuracy = snapshot.horizontalAccuracy
            locationUpdatedAt = snapshot.capturedAt
            locationMessage = "已获取 \(snapshot.displayName)，保存后生效。"
        }
    }
}

private struct GymEquipmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let item: GymEquipment
    @State private var name: String
    @State private var category: String
    @State private var capabilities: String
    @State private var saveError: String?

    init(item: GymEquipment) {
        self.item = item
        _name = State(initialValue: item.name)
        _category = State(initialValue: item.category)
        _capabilities = State(initialValue: item.capabilities)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("器械解析") {
                    TextField("名称", text: $name)
                    TextField("分类", text: $category)
                    TextField("支持动作与能力", text: $capabilities, axis: .vertical)
                        .lineLimit(2 ... 8)
                }
            }
            .scrollContentBackground(.hidden)
            .appPageBackground()
            .navigationTitle("编辑器械")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        item.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        item.category = category.trimmingCharacters(in: .whitespacesAndNewlines)
                        item.capabilities = capabilities.trimmingCharacters(in: .whitespacesAndNewlines)
                        do {
                            try modelContext.save()
                            dismiss()
                        } catch {
                            modelContext.rollback(refreshing: item)
                            saveError = AppErrorMessage.message(for: error, operation: .save)
                        }
                    }
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || (name == item.name && category == item.category && capabilities == item.capabilities)
                    )
                }
            }
            .editorSaveFailureAlert($saveError)
        }
    }
}

private struct EquipmentReviewRow: View {
    let item: GymEquipment

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                AppTheme.trainingSoftTint
                Image(systemName: "dumbbell.fill")
                    .foregroundStyle(AppTheme.trainingAccent)
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                Text(item.category)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.trainingAccent)
                Text(item.capabilities)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
