import SwiftUI
import UniformTypeIdentifiers
import MeetingScribeCore

struct KnowledgeWorkspace: View {
    @ObservedObject var session: MeetingSession
    @State private var importing = false
    @State private var replacingID: UUID?
    @State private var removing: KnowledgeDocument?
    @State private var query = ""
    @State private var projectName = ""
    @State private var selectedFolderID: UUID?
    @State private var addingProject = false
    @State private var dropTargeted = false
    @State private var scopeSavedFeedback = false

    private var folderTitle: String {
        if let selectedFolderID,
           let project = session.knowledgeProjects.first(where: { $0.id == selectedFolderID }) {
            return project.name
        }
        return "全部资料"
    }

    private var visibleDocuments: [KnowledgeDocument] {
        session.knowledgeDocuments.filter { doc in
            if let selectedFolderID, doc.projectID != selectedFolderID { return false }
            return query.isEmpty || doc.title.localizedCaseInsensitiveContains(query)
        }
    }

    private var drawerDocuments: [KnowledgeDocument] {
        session.knowledgeDocuments.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
    }

    private var currentMeetingTitle: String {
        if let active = session.record { return active.title }
        let trimmed = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "新会议" : trimmed
    }

    /// Width reserved for the right-hand "link to current meeting" drawer.
    private static let associationDrawerWidth: CGFloat = 308

    var body: some View {
        // Hand both columns a concrete width. Leaving `mainKnowledgeColumn` with
        // `.frame(maxWidth: .infinity)` as a flexible HStack sibling next to the
        // fixed-width drawer makes SwiftUI re-measure the whole column during the
        // stack layout pass, which turns switching to this tab into a ~0.5s hitch.
        GeometryReader { geometry in
            let mainWidth = max(0, geometry.size.width - Self.associationDrawerWidth - 1)
            HStack(spacing: 0) {
                mainKnowledgeColumn
                    .frame(width: mainWidth, height: geometry.size.height)
                Divider()
                rightAssociationDrawer
                    .frame(width: Self.associationDrawerWidth, height: geometry.size.height)
            }
        }
        .background(MeetingTheme.paper)
        .task { await session.refreshKnowledge() }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [.pdf, .plainText, UTType(filenameExtension: "md") ?? .text],
            allowsMultipleSelection: replacingID == nil
        ) { result in
            switch result {
            case .success(let urls):
                let replaceTarget = replacingID
                Task {
                    await session.importKnowledge(urls, replacing: replaceTarget)
                    if replaceTarget == nil, let selectedFolderID {
                        for doc in session.knowledgeDocuments where urls.map(\.lastPathComponent).contains(doc.title) && doc.projectID == nil {
                            await session.assignKnowledge(doc.id, projectID: selectedFolderID)
                        }
                    }
                }
            case .failure: break
            }
        }
        .confirmationDialog(
            "移除“\(removing?.title ?? "")”？历史引用会保留当时的版本，后续会议不再检索它。",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
        ) {
            Button("移除资料", role: .destructive) {
                if let id = removing?.id { Task { await session.removeKnowledge(id) } }
                removing = nil
            }
            Button("取消", role: .cancel) { removing = nil }
        }
    }

    private var mainKnowledgeColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .frame(width: 44, height: 44)
                    .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("知识库").font(.system(size: 24, weight: .semibold))
                    Text("让建议有据可查。").font(.callout).foregroundStyle(.secondary)
                }
                Button {
                    replacingID = nil
                    importing = true
                } label: {
                    Label("导入资料", systemImage: "plus")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .disabled(!session.importingNames.isEmpty)
                .padding(.leading, 10)
                Spacer()
            }

            if !session.importingNames.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在处理：\(session.importingNames.joined(separator: "、"))")
                        .font(.callout)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 9))
            }

            HStack(alignment: .top, spacing: 18) {
                projectColumn
                    .frame(width: 158)

                VStack(alignment: .leading, spacing: 14) {
                    documentTableCard
                    dropZone
                    mascotHint
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var projectColumn: some View {
        let counts = Dictionary(grouping: session.knowledgeDocuments.compactMap(\.projectID), by: { $0 }).mapValues(\.count)
        return VStack(alignment: .leading, spacing: 6) {
            folderButton(id: nil, title: "全部资料", count: session.knowledgeDocuments.count)
            ForEach(session.knowledgeProjects) { project in
                folderButton(id: project.id, title: project.name, count: counts[project.id] ?? 0)
            }
            Divider().padding(.vertical, 6)
            if addingProject {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("新项目名称", text: $projectName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { createProject() }
                    HStack(spacing: 6) {
                        Button("创建") { createProject() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("取消") { addingProject = false; projectName = "" }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            } else {
                Button {
                    addingProject = true
                } label: {
                    Label("新建项目", systemImage: "plus")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private func folderButton(id: UUID?, title: String, count: Int) -> some View {
        let selected = selectedFolderID == id
        return Button {
            selectedFolderID = id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? MeetingTheme.teal : .secondary)
                Text(title)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? MeetingTheme.tealTint : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var documentTableCard: some View {
        let visibleDocuments = self.visibleDocuments
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MeetingTheme.apricot)
                Text(folderTitle)
                    .font(.system(size: 17, weight: .semibold))
                if let selectedFolderID {
                    let projectScoped = session.selectedKnowledgeProjectIDs.contains(selectedFolderID)
                    Button {
                        if projectScoped {
                            session.selectedKnowledgeProjectIDs.remove(selectedFolderID)
                        } else {
                            session.selectedKnowledgeProjectIDs.insert(selectedFolderID)
                        }
                    } label: {
                        Text(projectScoped ? "已整组关联" : "整组关联")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(projectScoped ? MeetingTheme.teal : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(projectScoped ? MeetingTheme.tealTint : Color.black.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Menu {
                    Button("勾选当前列表可检索资料") {
                        for doc in visibleDocuments where doc.status == .ready {
                            session.selectedDocumentIDs.insert(doc.id)
                        }
                    }
                    Button("取消勾选当前列表") {
                        for doc in visibleDocuments {
                            session.selectedDocumentIDs.remove(doc.id)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .padding(6)
                        .background(Color.black.opacity(0.04), in: Circle())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            HStack(spacing: 12) {
                Text("资料").frame(maxWidth: .infinity, alignment: .leading)
                Text("状态").frame(width: 148, alignment: .leading)
                Text("版本").frame(width: 66, alignment: .leading)
                Spacer().frame(width: 24)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.02))

            Divider()

            if visibleDocuments.isEmpty {
                ContentUnavailableView(
                    "还没有参考资料",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("导入 PDF、Markdown 或 TXT，让秘书回答有据可查。")
                )
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visibleDocuments.enumerated()), id: \.element.id) { index, doc in
                            if index > 0 { Divider().padding(.horizontal, 16) }
                            documentRow(doc)
                        }
                    }
                }
            }
        }
        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MeetingTheme.cardBorder, lineWidth: 1))
    }

    private func documentRow(_ doc: KnowledgeDocument) -> some View {
        let checked = session.selectedDocumentIDs.contains(doc.id)
        return HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { checked },
                set: { selected in
                    if selected { session.selectedDocumentIDs.insert(doc.id) }
                    else { session.selectedDocumentIDs.remove(doc.id) }
                }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(doc.status != .ready)
            .accessibilityLabel("本次会议引用：\(doc.title)")

            fileTypeIcon(for: doc.title)

            VStack(alignment: .leading, spacing: 2) {
                Text(doc.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Text("\(doc.passages.count) 段原文\(doc.sourceMeetingID == nil ? "" : " · 会议纪要")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let issue = doc.issue {
                    Text(issue)
                        .font(.caption2)
                        .foregroundStyle(MeetingTheme.apricot)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            statusCell(for: doc)
                .frame(width: 148, alignment: .leading)

            Text("v\(doc.version)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)

            Menu {
                Button(doc.status == .failed ? "重新选择并重试" : "更新版本") {
                    replacingID = doc.id
                    importing = true
                }
                Menu("分配到项目") {
                    Button("未分项目") {
                        Task { await session.assignKnowledge(doc.id, projectID: nil) }
                    }
                    ForEach(session.knowledgeProjects) { project in
                        Button(project.name) {
                            Task { await session.assignKnowledge(doc.id, projectID: project.id) }
                        }
                    }
                }
                Divider()
                Button("移除资料", role: .destructive) { removing = doc }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func statusCell(for doc: KnowledgeDocument) -> some View {
        switch doc.status {
        case .ready:
            Label("可检索", systemImage: "checkmark")
                .font(.caption.weight(.medium))
                .foregroundStyle(MeetingTheme.teal)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(MeetingTheme.tealTint, in: Capsule())
        case .processing:
            VStack(alignment: .leading, spacing: 4) {
                Text("正在整理…").font(.caption)
                ProgressView().controlSize(.small)
            }
        case .failed:
            HStack(spacing: 6) {
                Label("导入失败", systemImage: "exclamationmark.circle")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color(red: 0.78, green: 0.28, blue: 0.24))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.red.opacity(0.08), in: Capsule())
                Button {
                    replacingID = doc.id
                    importing = true
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(MeetingTheme.cardBackground, in: Capsule())
                        .overlay(Capsule().stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        case .removed:
            Text("已移除").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func fileTypeIcon(for title: String) -> some View {
        let lower = title.lowercased()
        let label: String
        let tint: Color
        if lower.hasSuffix(".pdf") {
            label = "PDF"; tint = Color(red: 0.84, green: 0.28, blue: 0.24)
        } else if lower.hasSuffix(".md") || lower.hasSuffix(".markdown") {
            label = "MD"; tint = Color(red: 0.16, green: 0.45, blue: 0.80)
        } else {
            label = "TXT"; tint = .secondary
        }
        return Text(label)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 28, height: 32)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint.opacity(0.18), lineWidth: 0.75))
    }

    private var dropZone: some View {
        Button {
            replacingID = nil
            importing = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.up.to.line.compact")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(MeetingTheme.teal)
                    .frame(width: 34, height: 34)
                    .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text("拖入文件，或点击导入")
                        .font(.system(size: 14, weight: .semibold))
                    Text("支持 PDF · Markdown · TXT（只检索本次勾选的资料；移除后历史引用仍保留原版本）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(dropTargeted ? MeetingTheme.tealTint.opacity(0.6) : MeetingTheme.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .foregroundStyle(dropTargeted ? MeetingTheme.teal : MeetingTheme.teal.opacity(0.32))
            )
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleFileDrop(providers)
        }
    }

    private var mascotHint: some View {
        HStack(spacing: 10) {
            SecretaryImage().frame(width: 58, height: 44)
            Text("资料准备好，我就能一起参考。")
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(MeetingTheme.apricotTint, in: Capsule())
            Spacer()
        }
    }

    private var rightAssociationDrawer: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("关联到当前会议", systemImage: "link")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(MeetingTheme.teal)

            Label(currentMeetingTitle, systemImage: "calendar")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MeetingTheme.teal)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(MeetingTheme.tealTint, in: RoundedRectangle(cornerRadius: 8))

            Text("本次回答可使用的资料")
                .font(.system(size: 13.5, weight: .semibold))

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(drawerDocuments) { doc in
                        let checked = session.selectedDocumentIDs.contains(doc.id)
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { checked },
                                set: { selected in
                                    if selected { session.selectedDocumentIDs.insert(doc.id) }
                                    else { session.selectedDocumentIDs.remove(doc.id) }
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .disabled(doc.status != .ready)

                            fileTypeIcon(for: doc.title)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(doc.status == .ready ? .primary : .secondary)
                                    .lineLimit(1)
                                Text(doc.status == .ready
                                     ? "v\(doc.version) · \(doc.passages.count) 段"
                                     : doc.status == .processing ? "正在整理… 完成后可选" : "导入失败 · 请先重试")
                                    .font(.caption2)
                                    .foregroundStyle(doc.status == .failed ? MeetingTheme.apricot : .secondary)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("只检索本次选中的资料（当前已选 \(session.selectedKnowledgeDocumentCount) 份）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索资料", text: $query)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MeetingTheme.cardBorder, lineWidth: 1))

            HStack(spacing: 10) {
                Button {
                    Task {
                        await session.knowledgeScopeChanged()
                        scopeSavedFeedback = true
                    }
                } label: {
                    Text(scopeSavedFeedback ? "已同步关联" : "保存关联")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(MeetingTheme.teal, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)

                Button {
                    query = ""
                    scopeSavedFeedback = false
                } label: {
                    Text("清空筛选")
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(MeetingTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(MeetingTheme.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .background(MeetingTheme.assistantSurface)
    }

    private func createProject() {
        let trimmed = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task {
            await session.createProject(trimmed)
            projectName = ""
            addingProject = false
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !validProviders.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            for provider in validProviders {
                if let url = await loadDroppedURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                await session.importKnowledge(urls)
            }
        }
        return true
    }

    private func loadDroppedURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
