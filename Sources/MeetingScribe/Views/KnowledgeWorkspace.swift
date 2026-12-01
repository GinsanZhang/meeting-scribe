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

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text("知识库").font(.system(size: 25, weight: .semibold))
                    Text("选定本次会议的参考资料，让建议有据可查。").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("导入资料", systemImage: "plus") { replacingID = nil; importing = true }
                    .buttonStyle(.borderedProminent).disabled(!session.importingNames.isEmpty)
            }
            HStack {
                Menu("参考项目 · 已选 \(session.selectedKnowledgeProjectIDs.count) 个") {
                    Button("清除项目选择") { session.selectedKnowledgeProjectIDs = [] }
                    ForEach(session.knowledgeProjects) { project in
                        Toggle(project.name, isOn: Binding(get: { session.selectedKnowledgeProjectIDs.contains(project.id) }, set: { selected in
                            if selected { session.selectedKnowledgeProjectIDs.insert(project.id) } else { session.selectedKnowledgeProjectIDs.remove(project.id) }
                        }))
                    }
                }
                TextField("新项目名称", text: $projectName).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                Button("新建项目") { Task { await session.createProject(projectName); projectName = "" } }.disabled(projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                TextField("搜索资料名称", text: $query).textFieldStyle(.roundedBorder)
                Text("本次参考 \(session.selectedKnowledgeDocumentCount) 份").font(.callout).foregroundStyle(.teal)
            }
            Text("PDF（可提取文本）、Markdown、TXT · 只检索本次勾选的资料；移除资料后，历史引用仍保留原版本说明。")
                .font(.caption).foregroundStyle(.secondary)
            if !session.importingNames.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("正在处理：\(session.importingNames.joined(separator: "、"))").font(.callout) }
            }
            if session.knowledgeDocuments.isEmpty {
                ContentUnavailableView("还没有参考资料", systemImage: "doc.text.magnifyingglass", description: Text("先导入你希望秘书参考的会议材料。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(session.knowledgeDocuments.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { doc in
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: "doc.text").font(.title2).foregroundStyle(.teal).frame(width: 30).padding(.top, 4)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(doc.title).font(.system(size: 15, weight: .semibold))
                                    Text("v\(doc.version) · \(doc.status == .ready ? "可检索" : doc.status == .processing ? "处理中" : "处理失败")")
                                        .font(.caption).foregroundStyle(doc.status == .failed ? .orange : .secondary)
                                    if let issue = doc.issue { Text(issue).font(.caption).foregroundStyle(.orange) }
                                    Picker("项目", selection: Binding(get: { doc.projectID }, set: { id in Task { await session.assignKnowledge(doc.id, projectID: id) } })) {
                                        Text("未分项目").tag(nil as UUID?)
                                        ForEach(session.knowledgeProjects) { project in Text(project.name).tag(Optional(project.id)) }
                                    }.frame(maxWidth: 250)
                                    HStack {
                                        Button(doc.status == .failed ? "重新选择并重试" : "更新版本") { replacingID = doc.id; importing = true }
                                        Button("移除资料") { removing = doc }
                                    }.buttonStyle(.link).font(.caption)
                                }
                                Spacer()
                                Toggle("本次会议引用", isOn: Binding(get: { session.selectedDocumentIDs.contains(doc.id) }, set: { selected in
                                    if selected { session.selectedDocumentIDs.insert(doc.id) } else { session.selectedDocumentIDs.remove(doc.id) }
                                }))
                                .toggleStyle(.checkbox).disabled(doc.status != .ready)
                            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
        }.padding(30)
        .task { await session.refreshKnowledge() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .plainText, UTType(filenameExtension: "md") ?? .text], allowsMultipleSelection: replacingID == nil) { result in
            switch result {
            case .success(let urls): Task { await session.importKnowledge(urls, replacing: replacingID) }
            case .failure: break // Cancelling the system picker changes nothing.
            }
        }
        .confirmationDialog("移除“\(removing?.title ?? "")”？历史引用会保留当时的版本，后续会议不再检索它。", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("移除资料", role: .destructive) { if let id = removing?.id { Task { await session.removeKnowledge(id) } }; removing = nil }
            Button("取消", role: .cancel) { removing = nil }
        }
    }
}
