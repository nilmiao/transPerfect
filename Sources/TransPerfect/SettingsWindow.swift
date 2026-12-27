import AppKit
import ServiceManagement
import SwiftUI
import TransCore

/// 管理窗口的数据。所有设置的真身在 UserDefaults、providers.json 和钥匙串里，这里只是读出来给界面用、改了写回去。
@MainActor
final class SettingsModel: ObservableObject {
    @Published var autoSpeak = Settings.autoSpeak { didSet { Settings.autoSpeak = autoSpeak } }
    @Published var accent = Settings.accent { didSet { Settings.accent = accent } }
    @Published var showOnLaunch = Settings.showSettingsOnLaunch { didSet { Settings.showSettingsOnLaunch = showOnLaunch } }
    // 只有用户在界面上改了才写回；reload 读进来的值不回写（否则测试用的临时指定会被存成正式设置）
    @Published var engine = Settings.engine { didSet { if engine != oldValue && !loading { Settings.engine = engine } } }
    @Published var providers: [LLMProvider] = []
    @Published var selectedID: String?
    @Published var hotkeyDisplay = Settings.hotkey.display
    @Published var hotkeyWorking = true
    @Published var launchAtLogin = false
    @Published var keyStatus: [String: Keychain.Status] = [:]
    @Published var notice: String?
    /// 当前标签页：0 通用，1 翻译服务，2 关于
    @Published var tab = 0

    let dictionaryCount: Int
    var changeHotkey: () -> Void = {}
    var editKey: (String) -> Void = { _ in }
    private var loading = false

    init(dictionaryCount: Int) {
        self.dictionaryCount = dictionaryCount
        reload()
    }

    /// 从磁盘和系统重新读一遍（窗口显示时、菜单里改过设置后调用）。
    func reload() {
        loading = true
        defer { loading = false }
        autoSpeak = Settings.autoSpeak
        accent = Settings.accent
        showOnLaunch = Settings.showSettingsOnLaunch
        engine = Settings.engine
        hotkeyDisplay = Settings.hotkey.display
        let loaded = ProviderStore.load(from: Paths.providersFile)
        providers = loaded.providers
        notice = loaded.problem
        if selectedID == nil || !providers.contains(where: { $0.id == selectedID }) { selectedID = providers.first?.id }
        refreshKeys()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func refreshKeys() {
        keyStatus = Dictionary(providers.map { ($0.id, Keychain.status(for: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// 服务列表在界面里被改动后写回文件。
    func providersEdited() {
        guard !loading else { return }
        if !ProviderStore.save(providers, to: Paths.providersFile) { notice = "服务配置没有保存成功" }
    }

    func addProvider() {
        let p = LLMProvider(id: ProviderStore.newID(existing: providers), name: "新服务", baseURL: "https://", model: "")
        providers.append(p)
        selectedID = p.id
        providersEdited()
        refreshKeys()
    }

    func removeSelected() {
        guard let id = selectedID, let index = providers.firstIndex(where: { $0.id == id }) else { return }
        let confirm = NSAlert()
        confirm.messageText = "删除「\(providers[index].name)」？"
        confirm.informativeText = "它的接口地址、模型名会从配置里移除，保存在钥匙串里的密钥也会一起删掉，不能恢复。"
        confirm.addButton(withTitle: "删除")
        confirm.addButton(withTitle: "取消")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        providers.remove(at: index)
        Keychain.delete(id) // 服务删了，它的密钥也不留
        if engine == id { engine = providers.first?.id ?? Settings.engineSystem }
        selectedID = providers.first?.id
        providersEdited()
        refreshKeys()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            notice = nil
        } catch {
            notice = "没能\(on ? "开启" : "关闭")登录时自动启动：\(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// 整句翻译可选的全部去向：各家服务，加两个固定项。
    var engineChoices: [(id: String, title: String)] {
        providers.map { ($0.id, $0.model.isEmpty ? "\($0.name)（未填模型名）" : "\($0.name) · \($0.model)") }
            + [(Settings.engineSystem, "系统自带翻译（离线，需下载语言包）"), (Settings.engineWeb, "免密钥网页接口（不稳定）")]
    }
}

// MARK: 界面

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $model.tab) {
                GeneralTab(model: model).tabItem { Label("通用", systemImage: "gearshape") }.tag(0)
                ServicesTab(model: model).tabItem { Label("翻译服务", systemImage: "sparkles") }.tag(1)
                AboutTab(model: model).tabItem { Label("关于", systemImage: "info.circle") }.tag(2)
            }
            .padding(.top, 8)
            if let notice = model.notice {
                Divider()
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
        .frame(width: 600, height: 440)
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("呼出") {
                LabeledContent("快捷键") {
                    HStack(spacing: 10) {
                        Text(model.hotkeyDisplay)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        if !model.hotkeyWorking {
                            Text("被别的应用占用，未生效").font(.system(size: 11)).foregroundStyle(.orange)
                        }
                        Button("更改…") { model.changeHotkey() }
                    }
                }
                Text("复制英文后按快捷键，侧栏会自动填入并查询；再按一次收起。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Section("发音") {
                Toggle("查到单词后自动朗读一遍", isOn: $model.autoSpeak)
                Picker("默认口音", selection: $model.accent) {
                    Text("美音").tag(Accent.us)
                    Text("英音").tag(Accent.uk)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
            }
            Section("启动") {
                Toggle("登录这台 Mac 时自动启动", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                Toggle("打开应用时显示这个窗口", isOn: $model.showOnLaunch)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ServicesTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("整句翻译使用").font(.system(size: 13))
                Picker("", selection: $model.engine) {
                    ForEach(model.engineChoices, id: \.id) { choice in
                        Text(choice.title).tag(choice.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 340)
                Spacer()
            }
            Text("单词始终查本地词库，不联网。句子发给下面选中的服务翻译，失败时如果系统语言包已装好会自动改用系统翻译。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    List(selection: $model.selectedID) {
                        ForEach(model.providers, id: \.id) { p in
                            HStack(spacing: 6) {
                                Image(systemName: model.engine == p.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(model.engine == p.id ? Color.accentColor : Color.secondary.opacity(0.5))
                                    .font(.system(size: 11))
                                Text(p.name.isEmpty ? "未命名" : p.name).lineLimit(1)
                            }
                            .tag(Optional(p.id))
                        }
                    }
                    .listStyle(.bordered)
                    HStack(spacing: 0) {
                        Button { model.addProvider() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                        Button { model.removeSelected() } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                            .disabled(model.selectedID == nil)
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
                }
                .frame(width: 170)

                if let index = model.providers.firstIndex(where: { $0.id == model.selectedID }) {
                    ProviderDetail(model: model, provider: $model.providers[index])
                } else {
                    Text("左边选一家，或点加号添加").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(16)
        .onChange(of: model.providers) { old, new in
            model.providersEdited()
            if old.map(\.normalizedOrigin) != new.map(\.normalizedOrigin) { model.refreshKeys() }
        }
    }
}

private struct ProviderDetail: View {
    @ObservedObject var model: SettingsModel
    @Binding var provider: LLMProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("名称", text: $provider.name, prompt: "菜单里显示的名字")
            field("接口地址", text: $provider.baseURL, prompt: "https://…（不含 /chat/completions）")
            field("模型", text: $provider.model, prompt: "这家服务的模型名")
            HStack(spacing: 10) {
                Text("密钥").frame(width: 62, alignment: .trailing).foregroundStyle(.secondary)
                let status = model.keyStatus[provider.id] ?? .missing
                if provider.isLocal && status == .missing {
                    Text("本机服务，不需要密钥").foregroundStyle(.secondary)
                } else {
                    Label(keyLabel(status), systemImage: status == .ready ? "checkmark.seal.fill" : "exclamationmark.circle")
                        .foregroundStyle(status == .ready ? Color.green : Color.orange)
                    Button(status == .missing ? "设置…" : "更换…") { model.editKey(provider.id) }
                }
                Spacer()
            }
            .font(.system(size: 13))
            if LLMTranslate.endpoint(for: provider) == nil {
                Text("接口地址必须以 https:// 开头（本机地址除外），否则密钥会在网络上明文传输。")
                    .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if provider.extraBody != nil {
                Text("这家服务带有附加请求参数，在配置文件里可以看到和修改。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                Button("设为当前使用") { model.engine = provider.id }.disabled(model.engine == provider.id)
                Spacer()
                Button("打开配置文件") { NSWorkspace.shared.open(Paths.providersFile) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func keyLabel(_ status: Keychain.Status) -> String {
        switch status {
        case .missing: return "还没设置"
        case .ready: return "已保存在钥匙串"
        case .needsConfirmation: return "请确认接口地址并重新保存密钥"
        case .unavailable: return "无法读取钥匙串"
        }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 62, alignment: .trailing).foregroundStyle(.secondary)
            TextField("", text: text, prompt: Text(prompt)).textFieldStyle(.roundedBorder)
        }
        .font(.system(size: 13))
    }
}

private struct AboutTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("TransPerfect").font(.system(size: 20, weight: .semibold))
            Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版")")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text(model.dictionaryCount > 0 ? "本地词库 \(model.dictionaryCount) 条（ECDICT）" : "本地词库未安装，运行 scripts/fetch-dict.sh")
                .font(.system(size: 12)).foregroundStyle(model.dictionaryCount > 0 ? Color.secondary : Color.orange)
            HStack(spacing: 10) {
                Button("打开日志") { NSWorkspace.shared.open(Paths.logFile) }
                Button("打开数据目录") { NSWorkspace.shared.open(Paths.supportDir) }
            }
            .padding(.top, 4)
            Spacer()
        }
        .padding(.top, 28)
        .frame(maxWidth: .infinity)
    }
}

// MARK: 窗口

/// 第一下点击就生效（窗口不是活动窗口时，默认第一下只用来激活）。
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model: SettingsModel
    private var window: NSWindow?

    init(model: SettingsModel) { self.model = model }

    var isVisible: Bool { window?.isVisible == true }

    /// `activate` 为 false 时只显示不抢焦点（应用被后台拉起时用）。
    func show(activate: Bool) {
        model.reload()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 440),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "TransPerfect"
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = FirstMouseHostingView(rootView: SettingsView(model: model)) // 首次显示时才创建
            w.center()
            window = w
        }
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
        window?.orderFrontRegardless() // 后台应用的窗口容易被前台应用盖住
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.reload() // 期间可能在菜单或配置文件里改过
    }
}
