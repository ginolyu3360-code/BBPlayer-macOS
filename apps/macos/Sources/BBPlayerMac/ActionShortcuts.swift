import SwiftUI

struct ActionShortcuts: View {
    let model: AppModel
    let select: (QuickAction.Target) -> Void
    @AppStorage(ActionHistory.key) private var data = Data()

    private func run(_ action: QuickAction) {
        var history = ActionHistory(data: data)
        history.record(action.id)
        data = history.data
        select(action.target)
    }

    var body: some View {
        let history = ActionHistory(data: data)
        let actions = QuickAction.results("", model: model, history: history)
        let pinned = actions.filter { history.pins.contains($0.id) }
        let recent = history.recent(from: actions)
        HStack(spacing: 6) {
            ForEach(pinned.prefix(3)) { action in
                Button { run(action) } label: { Image(systemName: action.symbol) }
                    .help(action.title).accessibilityLabel("快捷执行" + action.title)
            }
            Menu {
                if !pinned.isEmpty {
                    Section("固定命令") {
                        ForEach(pinned) { action in Button(action.title) { run(action) } }
                    }
                }
                Section("最近使用") {
                    if recent.isEmpty { Text("在命令面板执行后显示") }
                    ForEach(recent) { action in Button(action.title) { run(action) } }
                }
            } label: { Image(systemName: "clock.arrow.circlepath") }
            .menuIndicator(.hidden).fixedSize().help("固定与最近使用").accessibilityLabel("固定与最近使用")
        }
    }
}

struct ActionAliasEditor: View {
    let action: QuickAction
    @Binding var data: Data
    @Environment(\.dismiss) private var dismiss
    @State private var alias = ""

    var body: some View {
        let history = ActionHistory(data: data)
        let value = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = history.aliases?.contains { $0.key != action.id && $0.value.localizedCaseInsensitiveCompare(value) == .orderedSame } == true
        VStack(alignment: .leading, spacing: 12) {
            Text(action.title).font(.headline)
            TextField("命令别名，留空删除", text: $alias)
            if duplicate { Text("该别名已被使用").foregroundStyle(.red) }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存别名") {
                    var updated = ActionHistory(data: data)
                    var aliases = updated.aliases ?? [:]
                    aliases[action.id] = value.isEmpty ? nil : value
                    updated.aliases = aliases
                    data = updated.data
                    dismiss()
                }.disabled(duplicate || value.count > 32).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 310)
        .onAppear { alias = history.aliases?[action.id] ?? "" }
    }
}
