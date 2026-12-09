import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class PanelState: ObservableObject {
    @Published var query = ""
    @Published var literalSearch = false
    @Published var canAutoPaste = false
    @Published var needsPasteAccess = false
    @Published var selectedID: UUID?
    @Published var message: String?

    let history: ClipboardHistory

    init(history: ClipboardHistory) {
        self.history = history
    }

    var filteredItems: [HistoryItem] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return keyword.isEmpty ? history.items : history.items.filter { $0.matches(keyword) }
    }

    var usesCommandForNumbers: Bool { literalSearch || !query.isEmpty }

    func reset() {
        query = ""
        literalSearch = false
        selectedID = history.items.first?.id
        message = nil
    }

    func moveSelection(by distance: Int) {
        let items = filteredItems
        guard !items.isEmpty else { return }
        let index = items.firstIndex { $0.id == selectedID }
        let next = index.map { min(max($0 + distance, 0), items.count - 1) }
        selectedID = items[next ?? (distance > 0 ? 0 : items.count - 1)].id
    }
}

struct SearchField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.identifier = .init("historySearch")
        field.placeholderString = "搜索历史记录"
        field.setAccessibilityLabel("搜索历史记录")
        field.toolTip = "点击或按 ⌘F 搜索"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.delegate = context.coordinator
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.sendsActionOnEndEditing = false
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

struct HistoryView: View {
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var state: PanelState
    let openPasteSettings: () -> Void
    let copy: (HistoryItem) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredID: UUID?

    private let tint = Color(red: 0.25, green: 0.57, blue: 0.43)

    private var surface: Color {
        colorScheme == .dark ? Color(red: 0.100, green: 0.118, blue: 0.114)
            : Color(red: 0.974, green: 0.976, blue: 0.960)
    }

    private var accentInk: Color {
        colorScheme == .dark ? Color(red: 0.59, green: 0.88, blue: 0.73)
            : Color(red: 0.16, green: 0.39, blue: 0.29)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 22)
                .padding(.top, 22)
                .padding(.bottom, 16)
            searchBar
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
            HStack {
                Text(state.query.isEmpty ? "最近复制" : "搜索结果")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("\(state.filteredItems.count) 项")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .contentTransition(.numericText())
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            list
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(.primary.opacity(0.11), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onChange(of: state.query) { _, _ in
            state.selectedID = state.filteredItems.first?.id
            state.message = nil
        }
        .onChange(of: history.items.map(\.id)) { _, _ in
            if !state.filteredItems.contains(where: { $0.id == state.selectedID }) {
                state.selectedID = state.filteredItems.first?.id
            }
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "clipboard")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(accentInk)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            Text("剪贴板历史")
                .font(.system(size: 21, weight: .semibold))
            Spacer()
            if history.paused {
                Label("已暂停记录", systemImage: "pause.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            key("⌘ ⇧ V")
                .accessibilityLabel("全局快捷键 Command Shift V")
        }
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            SearchField(text: $state.query)
                .frame(height: 23)
            if !state.query.isEmpty {
                Button {
                    state.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 39)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(.primary.opacity(0.065), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var list: some View {
        let items = state.filteredItems
        if items.isEmpty {
            VStack(spacing: 9) {
                Image(systemName: state.query.isEmpty ? "clipboard" : "magnifyingglass")
                    .font(.system(size: 25, weight: .light))
                    .foregroundStyle(accentInk)
                    .accessibilityHidden(true)
                Text(state.query.isEmpty ? "暂无复制记录" : "没有匹配的记录")
                    .font(.system(size: 14, weight: .medium))
                Text(state.query.isEmpty ? "复制文本、图片或文件即可开始" : "试试其他关键词")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            row(item, number: index < 9 ? index + 1 : nil)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 1)
                }
                .onChange(of: state.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func row(_ item: HistoryItem, number: Int?) -> some View {
        let selected = state.selectedID == item.id
        let shortcut = number.map { "\(state.usesCommandForNumbers ? "⌘" : "")\($0)" }

        return Button {
            copy(item)
        } label: {
            HStack(spacing: 11) {
                thumbnail(for: item)
                Text(item.label)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(item.date.formatted(
                    .relative(presentation: .named, unitsStyle: .abbreviated).locale(Locale(identifier: "zh_CN"))
                ))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                Group {
                    if let shortcut { key(shortcut) }
                    else { Color.clear.frame(height: 19) }
                }
                .frame(width: 29, alignment: .trailing)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 9)
            .frame(height: 49)
            .background(
                selected ? tint.opacity(0.14) : .primary.opacity(hoveredID == item.id ? 0.055 : 0),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(tint.opacity(selected ? 0.34 : 0), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if item.kind == .image {
                Button("图片另存为…") { exportImage(item) }
            }
            Button("删除此条", role: .destructive) { history.remove(item) }
        }
        .accessibilityHint("点击复制到剪贴板")
        .accessibilityValue(shortcut.map {
            state.canAutoPaste ? "按 \($0) 粘贴" : "按 \($0) 复制"
        } ?? "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .onHover { inside in
            if inside { hoveredID = item.id }
            else if hoveredID == item.id { hoveredID = nil }
        }
    }

    private func exportImage(_ item: HistoryItem) {
        guard let image = item.representations.first?.first, let type = UTType(image.type) else { return }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [type]
        dialog.nameFieldStringValue = "剪贴板图片." + (type.preferredFilenameExtension ?? "img")
        NSApp.activate()
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do {
            try image.data.write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func thumbnail(for item: HistoryItem) -> some View {
        Group {
            if let data = item.imageData, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: item.kind.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(accentInk)
            }
        }
        .frame(width: 32, height: 32)
        .background(tint.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .accessibilityHidden(true)
    }

    private var footer: some View {
        HStack(spacing: 13) {
            if let message = state.message {
                Text(message)
                    .foregroundStyle(.red)
            } else {
                hint("↑ ↓", "选择")
                hint("↩", state.canAutoPaste ? "粘贴" : "复制")
                if !state.filteredItems.isEmpty {
                    hint(state.usesCommandForNumbers ? "⌘1–9" : "1–9",
                         state.canAutoPaste ? "直接粘贴" : "复制对应项")
                }
            }
            Spacer()
            if state.needsPasteAccess {
                Button("授权自动粘贴", action: openPasteSettings)
                    .buttonStyle(.plain)
                    .foregroundStyle(accentInk)
                    .help("打开系统设置的辅助功能权限")
            }
            hint("esc", "关闭")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 22)
        .frame(height: 43)
        .background(alignment: .top) {
            Rectangle()
                .fill(.primary.opacity(0.1))
                .frame(height: 1)
        }
    }

    private func hint(_ shortcut: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            key(shortcut)
            Text(label)
        }
    }

    private func key(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .frame(height: 19)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
    }
}
