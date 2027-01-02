import SwiftData
import SwiftUI

struct TrainingDayIndexEditor: View {
    private struct TagDraft: Identifiable, Equatable {
        let id = UUID()
        var tag: TrainingDayTag
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(TrainingDayIndexScheduler.self) private var scheduler
    let day: String
    @State private var original = TrainingDayContent()
    @State private var draft = TrainingDayContent()
    @State private var tags: [TagDraft] = []
    @State private var status: TrainingDayIndexStatus?
    @State private var hasManual = false
    @State private var confirmsRegenerate = false
    @State private var errorMessage: String?

    private var edited: TrainingDayContent {
        var content = draft
        content.tags = tags.map(\.tag)
        if !content.tags.contains(where: { $0.value == content.primaryTag }) {
            content.primaryTag = content.tags.first?.value ?? ""
        }
        return content.normalized()
    }

    private var hasChanges: Bool {
        edited != original
    }

    var body: some View {
        Form {
            Group {
                Section("摘要") {
                    TextField("一句话概括这一天", text: $draft.summary, axis: .vertical)
                }
                Section("性质") {
                    Picker("性质", selection: $draft.nature) {
                        ForEach(TrainingDayNature.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                tagSection
                if !edited.tags.isEmpty {
                    Section {
                        Picker("训练类型", selection: Binding(get: { edited.primaryTag }, set: { draft.primaryTag = $0 })) {
                            ForEach(Array(Set(edited.tags.map(\.value))).sorted(), id: \.self) { Text($0).tag($0) }
                        }
                    } footer: {
                        Text("用于筛选和查找上次同类训练。")
                    }
                }
                if scheduler.isAvailable {
                    generationSection
                }
            }
            .listRowBackground(AppTheme.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .appPageBackground()
        .navigationTitle(DayKeyText.title(day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasChanges {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(edited.primaryTag.isEmpty)
                }
            }
        }
        .onAppear { load() }
        .onChange(of: scheduler.revision) {
            if !hasChanges {
                load()
            }
        }
        .confirmationDialog("重新生成会覆盖这一天的全部内容，包括你手动改过的部分。", isPresented: $confirmsRegenerate, titleVisibility: .visible) {
            Button("重新生成", role: .destructive) {
                load()
                scheduler.regenerate(day, overwrite: true)
            }
        }
        .alert("未能保存", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private var tagSection: some View {
        Section {
            ForEach($tags) { $item in
                HStack {
                    TextField("名称", text: $item.tag.key).frame(maxWidth: 110).foregroundStyle(.secondary)
                        .accessibilityLabel("标签名称")
                    Divider()
                    TextField("内容", text: $item.tag.value).accessibilityLabel("标签内容")
                }
            }
            .onDelete { tags.remove(atOffsets: $0) }
            if tags.count < TrainingDayContent.tagLimit {
                Button("添加标签", systemImage: "plus") { tags.append(TagDraft(tag: .init(key: tags.isEmpty ? "类型" : "", value: ""))) }
            }
        } header: {
            Text("标签")
        } footer: {
            Text(hasManual ? "你改过的内容不会被自动更新覆盖。" : "修改后，自动更新会保留你改过的内容。")
        }
    }

    private var generationSection: some View {
        Section {
            if scheduler.isQueued(day) {
                HStack { ProgressView(); Text("正在整理…").foregroundStyle(.secondary) }
            } else if original.primaryTag.isEmpty || status == .failed {
                Button(status == .failed ? "重试" : "自动整理这一天") { scheduler.regenerate(day, overwrite: false) }
            } else {
                Button("重新生成") { confirmsRegenerate = true }
            }
        } footer: {
            if status == .failed {
                Text("上次整理没有成功，原有内容已保留。")
            }
        }
    }

    private func load() {
        let index = TrainingDayStore.index(day, in: modelContext)
        original = index?.content ?? TrainingDayContent()
        draft = original
        tags = original.tags.map { TagDraft(tag: $0) }
        status = index?.status
        hasManual = !(index?.manualFields.isEmpty ?? true)
    }

    private func save() {
        do {
            try TrainingDayStore.saveManual(edited, day: day, in: modelContext)
            dismiss()
        } catch {
            errorMessage = AppErrorMessage.message(for: error, operation: .save)
        }
    }
}
