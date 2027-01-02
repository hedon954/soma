import SwiftData
import SwiftUI

struct CoachMemoryListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CoachMemory.updatedAt, order: .reverse) private var memories: [CoachMemory]
    @State private var errorMessage: String?

    var body: some View {
        List {
            if memories.isEmpty {
                ContentUnavailableView(
                    "还没有教练记忆", systemImage: "brain",
                    description: Text("在聊天里纠正教练的理解后，值得以后沿用的内容会记在这里。")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(memories, id: \.id) { memory in
                        NavigationLink {
                            CoachMemoryDetailView(memory: memory)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(memory.topic).font(.subheadline.weight(.medium))
                                Text(memory.conclusion).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .padding(.vertical, 2)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                delete(memory)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("教练处理相关的事时会参考这些记忆。你当下说的话优先。")
                }
                .listRowBackground(AppTheme.cardBackground)
            }
        }
        .scrollContentBackground(.hidden)
        .appPageBackground()
        .navigationTitle("教练记忆")
        .navigationBarTitleDisplayMode(.inline)
        .alert("删除失败", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func delete(_ memory: CoachMemory) {
        do {
            try CoachMemoryStore.delete(memory, in: modelContext)
        } catch {
            errorMessage = AppErrorMessage.message(for: error, operation: .delete)
        }
    }
}

struct CoachMemoryDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let memory: CoachMemory
    private let evidence: [CoachMemoryEvidence]
    @State private var topic: String
    @State private var usage: String
    @State private var conclusion: String
    @State private var errorMessage: String?

    init(memory: CoachMemory) {
        self.memory = memory
        evidence = memory.evidence.reversed()
        _topic = State(initialValue: memory.topic)
        _usage = State(initialValue: memory.usage)
        _conclusion = State(initialValue: memory.conclusion)
    }

    private var hasChanges: Bool {
        topic != memory.topic || usage != memory.usage || conclusion != memory.conclusion
    }

    var body: some View {
        Form {
            Group {
                field(.topic, $topic)
                field(.usage, $usage)
                field(.conclusion, $conclusion)
                ForEach(Array(evidence.enumerated()), id: \.offset) { _, item in
                    Section {
                        evidenceRow(item)
                    } header: {
                        Text("依据 · \(item.recordedAt.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
            }
            .listRowBackground(AppTheme.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .appPageBackground()
        .navigationTitle("记忆详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasChanges {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                }
            }
        }
        .alert("未能保存", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func field(_ field: CoachMemoryPolicy.Field, _ text: Binding<String>) -> some View {
        Section {
            TextField(field.title, text: text, axis: .vertical)
                .accessibilityLabel(field.title)
        } header: {
            Text(field.title)
        } footer: {
            if text.wrappedValue.count > field.limit {
                Text("最多 \(field.limit) 个字，当前 \(text.wrappedValue.count) 个").foregroundStyle(AppTheme.destructive)
            }
        }
    }

    @ViewBuilder
    private func evidenceRow(_ item: CoachMemoryEvidence) -> some View {
        Text("“\(item.userQuote)”").font(.subheadline)
        if !item.previousUnderstanding.isEmpty {
            labeled("原来的理解", item.previousUnderstanding)
        }
        labeled("纠正后", item.correctedResult)
        if let type = item.recordType, let id = item.recordID {
            if let record = CoachMemoryStore.linkedRecord(type, id: id, in: modelContext) {
                NavigationLink("查看相关记录") { destination(record) }
            } else {
                Text("相关记录已删除").font(.footnote).foregroundStyle(.secondary)
            }
        } else if let sessionID = item.sourceSessionID, !sessionExists(sessionID) {
            Text("原对话已删除").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func destination(_ record: CoachMemoryLinkedRecord) -> some View {
        switch record {
        case let .workout(entry): WorkoutRecordDetailView(workout: entry)
        case let .meal(entry): MealRecordDetailView(meal: entry)
        case let .body(entry): BodyRecordDetailView(entry: entry)
        case let .exercise(entry): ExerciseDetailView(exercise: entry)
        }
    }

    private func sessionExists(_ id: UUID) -> Bool {
        ((try? modelContext.fetchCount(FetchDescriptor<ConversationSession>(predicate: #Predicate { $0.id == id }))) ?? 0) > 0
    }

    private func save() {
        do {
            try CoachMemoryStore.save(memory, topic: topic, usage: usage, conclusion: conclusion, in: modelContext)
            dismiss()
        } catch {
            errorMessage = AppErrorMessage.message(for: error, operation: .save)
        }
    }
}
