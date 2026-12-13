# TransPerfect

macOS 菜单栏查词翻译小工具。按快捷键（默认 ⌥A）呼出屏幕右上角的窄侧栏，贴入英文即查：单词走本地词库，离线秒出释义和美音、英音发音；整句交给大模型流式翻译。

## 功能

- 粘贴即查：复制英文后按快捷键，侧栏自动填入并查询。
- 单词：本地 ECDICT 词库（约 77 万条），按词性列出释义、词形变化，点喇叭朗读。
- 整句：OpenAI 兼容接口，预设 DeepSeek 与 OpenAI，可自行添加，多家之间随时切换。
- 管理窗口：快捷键、发音、登录自启、翻译服务与密钥。
- 密钥只存在本机钥匙串，不写入任何配置文件。

## 构建

需要 macOS 15 以上和 Swift 6 工具链。

```bash
scripts/build.sh               # 编译、打包 build/TransPerfect.app 并自检
scripts/fetch-dict.sh          # 下载 ECDICT 并导入本地 SQLite（需先 build）
scripts/build.sh --install     # 构建后安装到 /Applications
scripts/build.sh --test        # 跑单元测试
```

设置环境变量 `TRANSPERFECT_SIGN_ID` 为本机代码签名证书名，可让重新构建后钥匙串授权不失效；不设则用临时签名。

## 说明

词库数据来自 [ECDICT](https://github.com/skywind3000/ECDICT)（MIT），不随仓库分发，由脚本下载。界面思路参考了 [Easydict](https://github.com/tisfeng/easydict)，未使用其代码。设计细节见 [DESIGN.md](DESIGN.md)。
