# 接力笔记（2026-12-13 深夜）

状态：单词查询可用；整句翻译已接好多家可切换的大模型服务，等用户填入 DeepSeek 密钥后做第一次真实调用。build/TransPerfect.app 正在运行，单测 25 个全绿。

已定结论：主入口「粘贴即查」（⌥A）；浮层是屏幕右上的窄侧栏；整句翻译走大模型（OpenAI 兼容接口），预设 DeepSeek（deepseek-flash，地址和模型名 2026-12-13 对过官方文档）和 OpenAI（模型名留空待填），Claude 暂不接；划词取词放第二步。设计见 DESIGN.md。

界面（2026-12-13 重做）：卡片式侧栏，宽 400，高度随内容伸缩；标题栏有快捷键提示、固定按钮（固定后点别处不收起）、关闭按钮；词典卡片分词性列释义，翻译卡片标题显示服务名和耗时，各带复制与朗读。全部用系统语义色，深浅色截图核对过。呼出快捷键可在菜单「设置快捷键…」里录制，录制弹窗没有实际按键验证过。

图标与管理窗口（2026-12-13）：图标由 scripts/make-icon.swift 生成到 Resources/AppIcon.icns，改图就改脚本重跑。管理窗口在 SettingsWindow.swift，三个标签页：通用（快捷键、自动朗读、口音、登录自启、打开应用时是否显示本窗口）、翻译服务（增删改服务、设密钥、切换当前使用）、关于（版本、词库条数、打开日志和数据目录）。启动应用、再次双击图标、菜单「设置…」都会打开它。三页在深色下按窗口截图核对过显示，里面的控件一个都没实际点过。

已在真机验证：词库 770238 条；侧栏显示单词结果与发音；用本机模拟服务（scripts/mock-llm.py）验证了应用发出的请求内容、流式逐段显示、401 的提示；默认配置下没设密钥时提示去菜单设置。

没验证的：
- DeepSeek 真实调用。预设里带了关闭思考的附加参数 `thinking: {type: disabled}`，取值是按文档里 enabled 的写法推的，没实测；如果返回 400，从 providers.json 里删掉 extraBody 再试。
- 设置密钥的弹窗、菜单里切换服务（没在屏幕上点过）。
- 管理窗口里的交互：改快捷键、增删服务、编辑后是否写回 providers.json、登录自启开关；浅色外观下的管理窗口也没截图看过。
- 真实按 ⌥A、剪贴板自动填入、打字停顿自动查、⌘回车重读。
- 各家真实的首字耗时和总耗时。日志里每次翻译都记 first_token_ms 和 latency_ms，用几天后按数据定默认服务。

遗留问题：免密钥网页接口在 .app 包内稳定 429、包外 200，根因未查清，现在只是菜单里一个标了「不稳定」的可选项。

构建：`TRANSPERFECT_SIGN_ID="SnapPerfect Local Signing" scripts/build.sh`。必须用固定签名，否则重新构建后钥匙串会把应用当成新应用。

自动化测试入口：`defaults write app.transperfect.TransPerfect debugTrigger -bool true` 后重启才注册，用完 `defaults delete`；调试通知的内容写 `__settings__:0/1/2` 可切到管理窗口对应标签页，配合 scripts/window-id.swift 拿窗口编号后按窗口截图；启动时可用环境变量 TRANSPERFECT_PROVIDERS、TRANSPERFECT_ENGINE 临时指定配置和服务，不动用户自己的设置。

关键文件：Sources/TransCore/LLMTranslate.swift（服务配置、请求、流式解析），Sources/TransPerfect/LookupViewModel.swift（查询与翻译流程），Keychain.swift，AppDelegate.swift（菜单与侧栏）。日志 ~/Library/Logs/TransPerfect/events.log。

下一步：用户设密钥后看日志确认真实调用；自用七天，2026-12-27 复盘。
