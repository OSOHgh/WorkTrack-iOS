import SwiftUI
import SwiftData
import UIKit

struct TaskBoardView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var notificationManager: NotificationManager

    @Query(sort: \WorkTask.updatedAt, order: .reverse) private var allTasks: [WorkTask]
    @Query private var allRoutines: [RoutineReminderRule]

    @Binding var externalFilterRequest: BoardFilterRequest?

    @State private var searchText: String = ""
    @State private var selectedQuickFilter: BoardQuickFilter = .allActive
    @State private var selectedColorFilter: TaskTagColor? = nil
    @State private var selectedCategoryFilter: String? = nil

    @AppStorage("worktrack.boardRowStyle") private var useMinimalRowStyle: Bool = true
    @State private var showCategoryWall: Bool = false
    @State private var quickInputText: String = ""
    @FocusState private var isQuickInputFocused: Bool

    @State private var showingNewTaskSheet: Bool = false
    @State private var selectedTaskForDetail: WorkTask?
    @State private var duoSelectedTaskID: UUID? = nil
    @State private var taskForProgressFollowUp: WorkTask?
    @State private var taskForOutcomeDecision: WorkTask?
    @State private var taskForFocusTimer: WorkTask?
    @State private var viewportSize: CGSize = .zero

    private let activeStatuses: [TaskStatus] = [.todo, .inProgress, .waiting, .followUp]

    private var isDuoExpanded: Bool {
        viewportSize.width >= 580
    }

    private var activeDuoTask: WorkTask? {
        if let id = duoSelectedTaskID, let match = filteredTasks.first(where: { $0.id == id }) {
            return match
        }
        return filteredTasks.first
    }

    init(externalFilterRequest: Binding<BoardFilterRequest?> = .constant(nil)) {
        self._externalFilterRequest = externalFilterRequest
    }

    private var availableCategories: [String] {
        let tags = allTasks
            .filter { $0.status.isActive }
            .map { $0.categoryTag.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(Set(tags)).sorted()
    }

    private var activeTasksCount: Int {
        allTasks.filter(\.status.isActive).count
    }

    private var todayFocusTasksCount: Int {
        allTasks.filter { isTodayFocus($0) }.count
    }

    private var overdueTasksCount: Int {
        allTasks.filter { $0.status.isActive && $0.isOverdue }.count
    }

    private var filteredTasks: [WorkTask] {
        allTasks
            .filter { task in
                switch selectedQuickFilter {
                case .allActive:
                    guard task.status.isActive else { return false }
                case .todayFocus:
                    guard isTodayFocus(task) else { return false }
                case .overdue:
                    guard task.status.isActive && task.isOverdue else { return false }
                case .status(let targetStatus):
                    guard task.status == targetStatus else { return false }
                }

                if let colorFilter = selectedColorFilter {
                    guard task.tagColor == colorFilter else { return false }
                }

                if let categoryFilter = selectedCategoryFilter {
                    guard task.categoryTag == categoryFilter else { return false }
                }

                let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !query.isEmpty {
                    let matchesTitle = task.title.localizedCaseInsensitiveContains(query)
                    let matchesDesc = task.taskDescription.localizedCaseInsensitiveContains(query)
                    let matchesTag = task.categoryTag.localizedCaseInsensitiveContains(query)
                    let matchesOutcome = task.outcomeSummary.localizedCaseInsensitiveContains(query)
                    let matchesLogs = task.logs.contains { $0.content.localizedCaseInsensitiveContains(query) }
                    return matchesTitle || matchesDesc || matchesTag || matchesOutcome || matchesLogs
                }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.sortOrder > 0 || rhs.sortOrder > 0 {
                    let lo = lhs.sortOrder > 0 ? lhs.sortOrder : Int.max
                    let ro = rhs.sortOrder > 0 ? rhs.sortOrder : Int.max
                    if lo != ro {
                        return lo < ro
                    }
                }
                if lhs.isOverdue != rhs.isOverdue {
                    return lhs.isOverdue && !rhs.isOverdue
                }
                if lhs.priority.rawValue != rhs.priority.rawValue {
                    return lhs.priority.rawValue > rhs.priority.rawValue
                }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MinimalPaperBackground()

                if showCategoryWall {
                    CategoryCardWallView(
                        tasks: allTasks.filter(\.status.isActive),
                        onSelectCategory: { category in
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                selectedCategoryFilter = category
                                selectedQuickFilter = .allActive
                                selectedColorFilter = nil
                                searchText = ""
                                showCategoryWall = false
                            }
                        },
                        onCreateNewTask: {
                            showingNewTaskSheet = true
                        }
                    )
                } else if isDuoExpanded {
                    HStack(spacing: 0) {
                        taskBoardListView(isDuoPane: true)
                            .frame(width: max(270, min(370, viewportSize.width * 0.42)))

                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 1)
                            .ignoresSafeArea(edges: .bottom)

                        Group {
                            if let activeTask = activeDuoTask {
                                TaskDetailView(task: activeTask, isEmbeddedInDuoPane: true)
                                    .id(activeTask.id)
                            } else {
                                duoEmptyDetailPlaceholder
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    taskBoardListView(isDuoPane: false)
                }
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                if abs(newSize.width - viewportSize.width) > 1 || abs(newSize.height - viewportSize.height) > 1 {
                    viewportSize = newSize
                }
            }
            .onChange(of: isDuoExpanded) { _, expanded in
                if expanded, let pushed = selectedTaskForDetail {
                    duoSelectedTaskID = pushed.id
                    selectedTaskForDetail = nil
                }
            }
            .navigationTitle(showCategoryWall ? "分类卡片墙" : "全部待办")
            .navigationBarTitleDisplayMode(isDuoExpanded ? .inline : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                            showCategoryWall.toggle()
                        }
                    } label: {
                        Label(
                            showCategoryWall ? "清单" : "卡片墙",
                            systemImage: showCategoryWall ? "list.bullet" : "square.grid.2x2"
                        )
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !showCategoryWall {
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                useMinimalRowStyle.toggle()
                            }
                        } label: {
                            Label(
                                useMinimalRowStyle ? "卡片视图" : "极简视图",
                                systemImage: useMinimalRowStyle ? "rectangle.grid.1x2" : "text.alignleft"
                            )
                        }
                    }

                    Button {
                        showingNewTaskSheet = true
                    } label: {
                        Label("新建待办", systemImage: "plus")
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索工作标题、分类标签、进展或结果...")
            .navigationDestination(item: $selectedTaskForDetail) { task in
                TaskDetailView(task: task)
            }
            .onChange(of: externalFilterRequest, initial: true) { _, request in
                guard let request else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    selectedQuickFilter = request.quickFilter
                    selectedCategoryFilter = request.category
                    selectedColorFilter = nil
                    searchText = ""
                    showCategoryWall = false
                }
                externalFilterRequest = nil
            }
            .sheet(isPresented: $showingNewTaskSheet) {
                TaskEditorSheet()
            }
            .sheet(item: $taskForProgressFollowUp) { task in
                ProgressFollowUpSheet(
                    task: task,
                    defaultEnableFollowUp: task.isOverdue,
                    defaultIsOverdueRetry: task.isOverdue
                )
            }
            .sheet(item: $taskForOutcomeDecision) { task in
                OutcomeDecisionSheet(task: task)
            }
            .sheet(item: $taskForFocusTimer) { task in
                FocusTimerSheet(task: task) {
                    taskForOutcomeDecision = task
                }
            }
        }
    }

    @ViewBuilder
    private func taskBoardListView(isDuoPane: Bool) -> some View {
        List {
            Section {
                quickCaptureRow
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: isDuoPane ? 12 : 0, bottom: 4, trailing: isDuoPane ? 12 : 0))
                    .modifier(DuoOptionalAdaptiveContainer(enabled: !isDuoPane))

                filterHeaderSection
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: isDuoPane ? 12 : 0, bottom: 8, trailing: isDuoPane ? 12 : 0))
                    .modifier(DuoOptionalAdaptiveContainer(enabled: !isDuoPane))
            }

            if filteredTasks.isEmpty {
                Section {
                    emptyBoardStateCard
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: isDuoPane ? 12 : 0, bottom: 16, trailing: isDuoPane ? 12 : 0))
                        .modifier(DuoOptionalAdaptiveContainer(enabled: !isDuoPane))
                }
            } else {
                Section {
                    ForEach(filteredTasks) { task in
                        let isSelected = isDuoPane && activeDuoTask?.id == task.id
                        Group {
                            if useMinimalRowStyle {
                                MinimalTaskRow(
                                    task: task,
                                    isSelectedInDuo: isSelected,
                                    onOpenDetail: {
                                        if isDuoPane {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                duoSelectedTaskID = task.id
                                            }
                                        } else {
                                            selectedTaskForDetail = task
                                        }
                                    }
                                )
                            } else {
                                FocusTaskGlassCard(
                                    task: task,
                                    isSelectedInDuo: isSelected,
                                    onOpenDetail: {
                                        if isDuoPane {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                duoSelectedTaskID = task.id
                                            }
                                        } else {
                                            selectedTaskForDetail = task
                                        }
                                    },
                                    onProgressAndFollowUp: {
                                        taskForProgressFollowUp = task
                                    },
                                    onOutcomeDecision: {
                                        taskForOutcomeDecision = task
                                    }
                                )
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(useMinimalRowStyle ? .visible : .hidden)
                        .listRowInsets(
                            useMinimalRowStyle
                                ? EdgeInsets(top: 0, leading: isDuoPane ? 12 : 0, bottom: 0, trailing: isDuoPane ? 12 : 0)
                                : EdgeInsets(top: 6, leading: isDuoPane ? 12 : 0, bottom: 8, trailing: isDuoPane ? 12 : 0)
                        )
                        .modifier(DuoOptionalAdaptiveContainer(enabled: !isDuoPane))
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                taskForOutcomeDecision = task
                            } label: {
                                Label("结果与归档", systemImage: "flag.checkered")
                            }
                            .tint(TaskTagColor.emerald.swiftUIColor)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deleteTask(task)
                            } label: {
                                Label("删除", systemImage: "trash.fill")
                            }

                            Button {
                                taskForProgressFollowUp = task
                            } label: {
                                Label("进展与复追", systemImage: "text.bubble.fill")
                            }
                            .tint(TaskTagColor.sky.swiftUIColor)
                        }
                        .contextMenu {
                            Button {
                                taskForFocusTimer = task
                            } label: {
                                Label("专注计时", systemImage: "timer")
                            }

                            Button {
                                taskForProgressFollowUp = task
                            } label: {
                                Label("进展与复追", systemImage: "text.bubble.fill")
                            }

                            Button {
                                taskForOutcomeDecision = task
                            } label: {
                                Label("结果与归档", systemImage: "flag.checkered")
                            }

                            Divider()

                            ForEach(activeStatuses) { newStatus in
                                Button {
                                    task.status = newStatus
                                    task.addProgressLog(content: "切换工作状态为「\(newStatus.displayName)」", type: .update)
                                    try? modelContext.save()
                                } label: {
                                    Label("设为\(newStatus.displayName)", systemImage: newStatus.systemImage)
                                }
                            }

                            Divider()

                            Button(role: .destructive) {
                                deleteTask(task)
                            } label: {
                                Label("删除该工作待办", systemImage: "trash")
                            }
                        }
                    }
                    .onMove(perform: moveTasks)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, alignment: .trailing) {
            if !useMinimalRowStyle {
                Button {
                    showingNewTaskSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                        Text("新建工作待办")
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, isDuoPane ? 16 : 20)
                    .padding(.vertical, isDuoPane ? 12 : 14)
                    .foregroundStyle(.white)
                    .background(
                        Capsule(style: .continuous)
                            .fill(TaskTagColor.sky.gradient)
                            .shadow(color: TaskTagColor.sky.swiftUIColor.opacity(0.35), radius: 14, x: 0, y: 6)
                    )
                }
                .buttonStyle(.plain)
                .padding(.trailing, isDuoPane ? 12 : 16)
                .padding(.bottom, 8)
            }
        }
    }

    private var quickCaptureRow: some View {
        let parsed = NaturalDateParser.parse(quickInputText)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.body)
                    .foregroundStyle((selectedColorFilter ?? .sky).swiftUIColor)

                TextField("快速记一条待办（如：明早9点半跟进订单）...", text: $quickInputText)
                    .font(.subheadline)
                    .focused($isQuickInputFocused)
                    .submitLabel(.done)
                    .onSubmit {
                        submitQuickTask()
                    }

                if !quickInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        submitQuickTask()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title3)
                            .foregroundStyle((selectedColorFilter ?? .sky).swiftUIColor)
                    }
                    .buttonStyle(.borderless)
                }

                Button {
                    showingNewTaskSheet = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder((selectedColorFilter ?? .sky).swiftUIColor.opacity(isQuickInputFocused ? 0.55 : 0.16), lineWidth: 1)
                    )
            )

            if let detected = parsed.detectedDate {
                HStack(spacing: 5) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.caption2)
                    Text("已识别提醒：\(detected.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2.weight(.semibold))
                    if let expr = parsed.matchedExpression {
                        Text("(\(expr))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle((selectedColorFilter ?? .sky).swiftUIColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill((selectedColorFilter ?? .sky).swiftUIColor.opacity(0.11))
                )
            }
        }
    }

    private var duoEmptyDetailPlaceholder: some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.split.2x1.fill")
                .font(.system(size: 46))
                .foregroundStyle(TaskTagColor.sky.gradient)
            Text("选择左侧待办即可实时查看与追踪")
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
            Text("在展开大屏下，左侧浏览筛选待办，右侧同步管理子步骤、附件与进展复追。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button {
                showingNewTaskSheet = true
            } label: {
                Label("新建工作待办", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .background(Capsule(style: .continuous).fill(TaskTagColor.sky.gradient))
            }
            .buttonStyle(.plain)
        }
        .padding(32)
        .liquidGlassCard(tint: TaskTagColor.sky.swiftUIColor, cornerRadius: 24)
        .padding(24)
    }

    // MARK: - Filter Header

    private var filterHeaderSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Row 1: Quick & Status Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    statusFilterPill(
                        title: "全部活动 (\(activeTasksCount))",
                        icon: "tray.full.fill",
                        isSelected: selectedQuickFilter == .allActive,
                        color: TaskTagColor.sky.swiftUIColor
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                            selectedQuickFilter = .allActive
                        }
                    }

                    statusFilterPill(
                        title: "今日聚焦 (\(todayFocusTasksCount))",
                        icon: "sun.max.fill",
                        isSelected: selectedQuickFilter == .todayFocus,
                        color: TaskTagColor.indigo.swiftUIColor
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                            selectedQuickFilter = (selectedQuickFilter == .todayFocus) ? .allActive : .todayFocus
                        }
                    }

                    statusFilterPill(
                        title: "逾期未处理 (\(overdueTasksCount))",
                        icon: "exclamationmark.circle.fill",
                        isSelected: selectedQuickFilter == .overdue,
                        color: TaskTagColor.coral.swiftUIColor
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                            selectedQuickFilter = (selectedQuickFilter == .overdue) ? .allActive : .overdue
                        }
                    }

                    ForEach(activeStatuses) { status in
                        let count = allTasks.filter { $0.status == status }.count
                        let isSelected = selectedQuickFilter == .status(status)
                        statusFilterPill(
                            title: "\(status.displayName) (\(count))",
                            icon: status.systemImage,
                            isSelected: isSelected,
                            color: status.themeColor
                        ) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                                selectedQuickFilter = isSelected ? .allActive : .status(status)
                            }
                        }
                    }
                }
            }

            // Row 2: Tag Color & Category Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TaskTagColor.allCases) { tagColor in
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                                selectedColorFilter = (selectedColorFilter == tagColor) ? nil : tagColor
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(tagColor.gradient)
                                    .frame(width: 9, height: 9)
                                Text(tagColor.displayName)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(selectedColorFilter == tagColor ? .white : .primary)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        selectedColorFilter == tagColor
                                            ? AnyShapeStyle(tagColor.gradient)
                                            : AnyShapeStyle(tagColor.swiftUIColor.opacity(0.12))
                                    )
                            )
                        }
                        .buttonStyle(.borderless)
                    }

                    if !availableCategories.isEmpty {
                        Divider()
                            .frame(height: 18)

                        ForEach(availableCategories, id: \.self) { category in
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                                    selectedCategoryFilter = (selectedCategoryFilter == category) ? nil : category
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "tag.fill")
                                        .font(.caption2)
                                    Text(category)
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(selectedCategoryFilter == category ? .white : .primary)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(
                                            selectedCategoryFilter == category
                                                ? AnyShapeStyle(TaskTagColor.indigo.gradient)
                                                : AnyShapeStyle(Color.primary.opacity(0.07))
                                        )
                                )
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .padding(14)
        .liquidGlassCard(tint: TaskTagColor.indigo.swiftUIColor, cornerRadius: 20)
    }

    private func statusFilterPill(
        title: String,
        icon: String,
        isSelected: Bool,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? .white : color)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? color : color.opacity(0.13))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(color.opacity(0.35), lineWidth: 0.8)
                    )
            )
        }
        .buttonStyle(.borderless)
    }

    private var emptyBoardStateCard: some View {
        let isAllClear = activeTasksCount == 0 && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 14) {
            if isAllClear {
                Image(systemName: "sparkles")
                    .font(.system(size: 46))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [TaskTagColor.emerald.swiftUIColor, TaskTagColor.sky.swiftUIColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text("今日待办已全部清零")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                Text("享受片刻留白，或在上方输入框随时记下新想法")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "magnifyingglass.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.secondary)
                Text("没有匹配当前筛选条件的工作待办")
                    .font(.subheadline.weight(.semibold))
                if selectedQuickFilter != .allActive || selectedColorFilter != nil || selectedCategoryFilter != nil || !searchText.isEmpty {
                    Button("重置全部筛选条件") {
                        selectedQuickFilter = .allActive
                        selectedColorFilter = nil
                        selectedCategoryFilter = nil
                        searchText = ""
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, isAllClear ? 48 : 28)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background {
            if isAllClear {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                TaskTagColor.emerald.swiftUIColor.opacity(0.08),
                                TaskTagColor.sky.swiftUIColor.opacity(0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
    }

    // MARK: - Helpers

    private func submitQuickTask() {
        let raw = quickInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        let parsed = NaturalDateParser.parse(raw)
        let newTask = WorkTask(
            title: parsed.cleanedTitle,
            categoryTag: selectedCategoryFilter ?? "日常工作",
            tagColor: selectedColorFilter ?? .sky,
            dueDate: parsed.detectedDate,
            sortOrder: 0
        )
        newTask.addProgressLog(
            content: parsed.detectedDate != nil ? "通过快速录入创建并识别提醒时间" : "通过快速录入创建待办",
            type: .update
        )
        modelContext.insert(newTask)
        try? modelContext.save()

        quickInputText = ""
        isQuickInputFocused = false
        if isDuoExpanded {
            duoSelectedTaskID = newTask.id
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let updatedTasks = (try? modelContext.fetch(FetchDescriptor<WorkTask>())) ?? allTasks
        let routines = (try? modelContext.fetch(FetchDescriptor<RoutineReminderRule>())) ?? allRoutines
        Task { @MainActor in
            await notificationManager.syncAllNotifications(tasks: updatedTasks, routines: routines)
        }
    }

    private func moveTasks(from source: IndexSet, to destination: Int) {
        guard searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var reordered = filteredTasks
        reordered.move(fromOffsets: source, toOffset: destination)
        for (idx, item) in reordered.enumerated() {
            item.sortOrder = idx + 1
        }
        try? modelContext.save()
    }

    private func isTodayFocus(_ task: WorkTask) -> Bool {
        guard task.status.isActive else { return false }
        if task.isOverdue || task.status == .inProgress || task.status == .followUp {
            return true
        }
        let calendar = Calendar.current
        if let due = task.dueDate, calendar.isDateInToday(due) {
            return true
        }
        if let nextFollow = task.nextFollowUpAt, calendar.isDateInToday(nextFollow) {
            return true
        }
        if task.customFollowUpSchedules.contains(where: { !$0.isCompleted && calendar.isDateInToday($0.scheduledAt) }) {
            return true
        }
        return calendar.isDateInToday(task.createdAt)
    }

    private func deleteTask(_ task: WorkTask) {
        if duoSelectedTaskID == task.id {
            duoSelectedTaskID = nil
        }
        if selectedTaskForDetail?.id == task.id {
            selectedTaskForDetail = nil
        }
        for attachment in task.attachments {
            AttachmentStore.shared.deleteAttachment(attachment)
        }
        for log in task.logs {
            for attachment in log.attachments {
                AttachmentStore.shared.deleteAttachment(attachment)
            }
        }
        modelContext.delete(task)
        try? modelContext.save()

        let updatedTasks = (try? modelContext.fetch(FetchDescriptor<WorkTask>())) ?? []
        let routines = (try? modelContext.fetch(FetchDescriptor<RoutineReminderRule>())) ?? allRoutines
        Task { @MainActor in
            await notificationManager.syncAllNotifications(tasks: updatedTasks, routines: routines)
        }
    }
}

struct DuoOptionalAdaptiveContainer: ViewModifier {
    var enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.adaptiveScreenContainer()
        } else {
            content
        }
    }
}

// MARK: - Minimalist Color-Text Row (Default v3.0 Style)

struct MinimalTaskRow: View {
    @Bindable var task: WorkTask
    var isSelectedInDuo: Bool = false
    var onOpenDetail: () -> Void

    private var metadataParts: [String] {
        var parts: [String] = []
        if let nextReminder = task.upcomingReminderDates.first {
            parts.append(nextReminder.formatted(date: .abbreviated, time: .shortened))
        }
        let subs = task.subtasks
        if !subs.isEmpty {
            let done = subs.filter(\.isCompleted).count
            parts.append("\(done)/\(subs.count) 子步骤")
        }
        if !task.logs.isEmpty {
            parts.append("\(task.logs.count) 进展")
        }
        let totalAttachments = task.attachments.count + task.logs.reduce(0) { $0 + $1.attachments.count }
        if totalAttachments > 0 {
            parts.append("\(totalAttachments) 附件")
        }
        let trimmedCat = task.categoryTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCat.isEmpty {
            parts.append(trimmedCat)
        }
        return parts
    }

    var body: some View {
        Button(action: onOpenDetail) {
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(task.isOverdue ? TaskTagColor.coral.swiftUIColor : task.tagColor.swiftUIColor)
                    .frame(width: 8, height: 8)
                    .padding(.leading, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(task.tagColor.swiftUIColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    let summary = metadataParts.joined(separator: " · ")
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if task.isOverdue {
                    Text("已逾期")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(TaskTagColor.coral.swiftUIColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(TaskTagColor.coral.swiftUIColor.opacity(0.14))
                        )
                } else if task.progressFraction > 0 {
                    Text("\(Int((task.progressFraction * 100).rounded()))%")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(task.tagColor.swiftUIColor.opacity(0.85))
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelectedInDuo {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(task.tagColor.swiftUIColor.opacity(0.10))
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(task.tagColor.swiftUIColor)
                                .frame(width: 3)
                                .padding(.vertical, 6)
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Task Board Liquid Glass Card

struct FocusTaskGlassCard: View {
    @Bindable var task: WorkTask
    var isSelectedInDuo: Bool = false
    var onOpenDetail: () -> Void
    var onProgressAndFollowUp: () -> Void
    var onOutcomeDecision: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpenDetail) {
                VStack(alignment: .leading, spacing: 10) {
                    AdaptiveFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        TagColorBadge(categoryTag: task.categoryTag, tagColor: task.tagColor)
                        TaskStatusBadge(status: task.status)
                        TaskPriorityBadge(priority: task.priority)
                        if task.isOverdue {
                            Text("已逾期")
                                .font(.caption2.weight(.bold))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .foregroundStyle(.white)
                                .background(Capsule().fill(TaskTagColor.coral.gradient))
                        }
                    }

                    Text(task.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    if !task.taskDescription.isEmpty {
                        Text(task.taskDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    // Progress bar & counters
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 6)
                                Capsule()
                                    .fill(task.tagColor.gradient)
                                    .frame(width: max(8, geo.size.width * task.progressFraction), height: 6)
                            }
                        }
                        .frame(height: 6)

                        AdaptiveFlowLayout(horizontalSpacing: 10, verticalSpacing: 6) {
                            let subs = task.subtasks
                            if !subs.isEmpty {
                                let done = subs.filter(\.isCompleted).count
                                Label("\(done)/\(subs.count) 子步骤", systemImage: "checklist")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            let totalAttachments = task.attachments.count + task.logs.reduce(0) { $0 + $1.attachments.count }
                            if totalAttachments > 0 {
                                Label("\(totalAttachments) 附件", systemImage: "paperclip")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            let uncompletedSchedules = task.customFollowUpSchedules.filter { !$0.isCompleted }.count
                            if uncompletedSchedules > 0 {
                                Label("\(uncompletedSchedules) 复追提醒", systemImage: "bell.badge.fill")
                                    .font(.caption2)
                                    .foregroundStyle(TaskTagColor.violet.swiftUIColor)
                                    .lineLimit(1)
                            }

                            if let nextReminder = task.upcomingReminderDates.first {
                                HStack(spacing: 3) {
                                    Image(systemName: "clock")
                                    Text(nextReminder.formatted(date: .abbreviated, time: .shortened))
                                        .lineLimit(1)
                                }
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(task.tagColor.swiftUIColor)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)

            Divider()

            // Unified 2-Button Card Footer
            HStack(spacing: 10) {
                Button(action: onProgressAndFollowUp) {
                    Label("进展与复追", systemImage: "text.bubble.fill")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(TaskTagColor.sky.swiftUIColor)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(TaskTagColor.sky.swiftUIColor.opacity(0.13))
                        )
                }
                .buttonStyle(.borderless)

                Button(action: onOutcomeDecision) {
                    Label("结果与归档", systemImage: "flag.checkered")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(TaskTagColor.emerald.swiftUIColor)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(TaskTagColor.emerald.swiftUIColor.opacity(0.13))
                        )
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(16)
        .liquidGlassCard(tint: task.tagColor.swiftUIColor)
        .overlay {
            if isSelectedInDuo {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(task.tagColor.swiftUIColor.opacity(0.85), lineWidth: 2)
            }
        }
    }
}
