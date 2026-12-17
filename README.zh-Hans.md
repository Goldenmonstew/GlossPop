# GlossPop

[English](README.md) | **简体中文**

**macOS 划词翻译。** 在任何 App 里选中文字,按一个快捷键,得到一份**既是翻译、又是词典、还是语法老师**的 LLM 结果——流式呈现在光标旁的浮窗里,**默认不碰你的剪贴板**,**绝不抢焦点**。

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black?logo=apple) ![Universal](https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-blue) ![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL--3.0-green) [![Latest release](https://img.shields.io/github/v/release/Goldenmonstew/GlossPop)](https://github.com/Goldenmonstew/GlossPop/releases/latest) ![Downloads](https://img.shields.io/github/downloads/Goldenmonstew/GlossPop/total)

<p align="center">
  <a href="https://github.com/Goldenmonstew/GlossPop/releases/latest"><b>⬇️&nbsp;&nbsp;下载 GlossPop</b></a> — 免费,苹果公证,自动更新
</p>

<p align="center">
  <img src="docs/card.png" width="440" alt="GlossPop 光标旁卡片:「会议」的双语词典词条,义项加粗、例句弱化显示">
</p>

界面跟随系统语言——简体中文、繁體中文、English、日本語、한국어、Français、Deutsch、Español、Русский。

## 它有什么不一样

多数划词翻译要么脆弱(常驻事件监听拖慢系统、污染剪贴板),要么只会糊一段干巴巴的译文。GlossPop **能看懂你选的是什么**,而且足够可靠:

- 🧠 **按内容自适应。** 选单词/短语 → 完整**词典**词条(发音、词性义项、例句、近义词、习语);选句子 → **翻译 + 解析**(主谓宾、语法点,以及习语或难词的注释——全部用**你的母语**解释,而非原文语言);整段则保留译文和注释、略去逐句主谓宾;普通短语 → 干净的流式翻译。
- 🔑 **用你自己的模型。** 翻译跑在你选择的 LLM 上——**自带密钥**接 OpenAI 或 Anthropic 兼容端点(云端、中转、本地 **Ollama** / **LM Studio**),支持的设备上也可用端上 **Apple Foundation Models**。句子还可以**完全在本机**即时翻译,先于模型出结果,或者干脆不用模型。
- 🔊 **能读出来。** 单词的英式与美式发音、整句朗读、点句中任意一个词听发音——全部离线,用的是 Mac 上已有的语音。
- 🔒 **零副作用。** 辅助功能优先取词——无常驻 `CGEventTap`,默认不碰剪贴板,焦点永远留在你的 App。浮窗角标如实标注你的文字去了哪里。

<p align="center">
  <img src="docs/sentence-card.png" width="440" alt="GlossPop 句子卡片:中文译文,主谓宾保留英文原词,语法点,以及解释习语 “call it a day” 的注释——整段解析都用读者的母语书写">
</p>

## 安装

1. 从 [**Releases**](https://github.com/Goldenmonstew/GlossPop/releases/latest) 页面下载最新的 **`GlossPop-x.y.z.dmg`**(苹果公证)。
2. 打开 DMG,把 **GlossPop** 拖进 **Applications**。
3. 启动——菜单栏出现 💬 图标。首次划词翻译时按提示授予**辅助功能**权限(系统设置 ▸ 隐私与安全性 ▸ 辅助功能 ▸ 勾选 GlossPop),这是它不碰剪贴板就能读取选区的方式。

更新经 [Sparkle](https://sparkle-project.org) 自动推送(也可菜单 ▸ 检查更新…)。

## 使用

- 在任意 App 选中文字 → 按 **⌃⌘T** → 浮窗在光标旁弹出。
- 按 **⌃⌘L**，或在菜单栏菜单中选择**查词…**，可以直接输入单词或句子，不必先选中。两个方向都能查：输入单词显示词典词条；输入母语句子显示译文，配置了模型时还会给出两三种其他说法，并说明各自的语气和适用场合。按**回车**查询，按 **Esc** 或点击别处关闭。
- 查母语单词时，卡片上的**比较用词**会让你的模型说明该选哪个译法：各自形容什么、有什么区别，并各给一个例句。只有点按后才会发送这个词。
- 输入时，查词窗口会补全单词和短语，并纠正拼错的词。候选来自 Mac 自带的词典和拼写检查，输入内容不会发往任何地方。用 **↑**、**↓** 选择。输入框为空，或光标在末尾时按 **↓**，会列出最近查过的内容：本次启动后的记录（只存在内存里），以及你开启的翻译历史。
- 按 **⌃⌘X**，或在菜单中选择**识别屏幕文字…**，然后框选图片、扫描版 PDF 等无法选中的内容。识别出的文字会出现在查词窗口里，可以修改，并附上译文。识别在本机完成，截图随即删除。首次使用时 macOS 会要求**屏幕录制**权限，GlossPop 的其他功能都不需要它。
- 按 **Esc** 或点击别处关闭;源 App 的选区保持原样。
- 从菜单栏图标打开**设置…**,修改快捷键,选择语言、词典模式和翻译引擎。
- 英文单词或短语卡片（包括 *give up* 这类短语动词，以及系统词典里没有的词）上的 ↗ 按钮会在浏览器中打开剑桥词典的对应词条。
- 系统词典把一个词收在另一词形下时（*ordering* 收在 *order* 下，*colors* 收在 *colour* 下），卡片仍以你选中的词为词头、按原词朗读，并把词条显示为“→ order”。词典模式为“离线优先，查不到的词用 AI”时，还会让 AI 词典解释这个词形本身。

## 生词本（v1.1）

- 使用结果卡片上的操作按钮**复制结果**，或把单词、短语收藏到生词本。
- 从菜单栏打开**生词本**，可搜索已收藏内容、按语言组合筛选，也可删除单条记录或清空全部内容。
- 可将生词本中的全部内容导出为 CSV 或兼容 Anki 的 UTF-8 文本。CSV 采用带字节顺序标记（BOM）的 UTF-8 编码，电子表格应用可正确打开。CSV 用于外部使用，不是无损备份，GlossPop 目前也不支持将其重新导入。

## 发音（v1.3）

- **单词卡片**同时显示英式和美式音标，各带一个朗读按钮，也可以只显示你选的一种口音。读音随词性变化的词（*record*、*present*、*content*……）会把每种读音分开列出。音标取自 macOS 系统词典，按学习词典的写法显示（/hedʒ/、/ˈwɔːtər/）。词典收在原形下的规则变形（*hedging* 收在 *hedge* 下），能可靠推算时会显示它自己的音标。朗读按钮按音标读词头，所以 *Ibiza*、*Nehru* 这类外来词和人名按词典读，而不是按拼写猜。英文文本里的菜名、品牌名和人名（*paella*、*Merriam*、*biryani*）按英语朗读和翻译。
- **句子卡片**一出现就可以从底部的喇叭朗读原文，不必等译文出来，并在朗读时逐词高亮。点原文中任意一个词可单独听它的发音（文本不超过 240 个词时）。英文多音词会在上下文足以判断时，按它在句中的词性来读。原文超过三行时，译文上方只显示前两行，点末尾的箭头可展开全文。
- 设置 ▸ *发音* 可选择单词卡片显示哪种口音（英式、美式或两者）和朗读速度，并可开启单词或句子的自动朗读。只显示一种口音时，所有英文都用这种口音朗读；两者都显示时，由*英语口音*决定朗读用哪一种。
- 朗读使用 Mac 上已安装的语音，因此离线可用，凡是有系统语音的语言都支持。音质更好的语音可在“系统设置”中下载。

## 不依赖云端模型翻译句子（v1.3）

设置 ▸ *句子* ▸ **句子翻译** 决定句子由谁来翻译：

- **优先即时翻译**（默认）——本机译文立刻出现，你的模型给出的译文追上后再替换它，并补上解析。
- **仅使用模型**——句子直接交给你的模型，与之前一样。
- **仅离线翻译**——句子只在本机翻译，不会发往任何地方；只有在查词窗口输入句子后点按**其他说法**，才会把这一句发给你的模型。

**即时翻译引擎** 选择本机翻译引擎：

- **macOS**——苹果系统自带的翻译（需要 macOS 26 或更高版本）。所需语言请在“系统设置 ▸ 通用 ▸ 语言与地区 ▸ 翻译语言”中下载。
- **本地模型**——腾讯的 [Hy-MT2 1.8B](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) 翻译模型（Apache-2.0），通过 [llama.cpp](https://github.com/ggml-org/llama.cpp) 运行，习语明显译得更好。在 Apple 芯片的 Mac 上，到设置里点**下载（1.13 GB）**即可：GlossPop 从 Hugging Face 下载官方 GGUF，失败时改从 ModelScope 下载；中断后可以续传，使用前校验 SHA-256，文件存放在它的 Application Support 文件夹（**删除…**可以移除）。应用内自带固定版本、Metal 加速的 `llama-server`，无需另外安装。Intel Mac，或者想换用其他 GGUF 或服务器时，先安装 llama.cpp（`brew install llama.cpp`），再用**选择…**选中文件。GlossPop 只在需要翻译句子时才启动 `llama-server`，空闲十分钟后让它卸载模型，退出应用时将其关闭。模型加载后约占 1.5 GB 内存，在 Apple 芯片上翻译一句话大约一秒。它支持三十多种语言，无需下载系统语言包。

句子解析（主谓宾、语法点）仍需要通用模型；本机翻译只给出译文。**句法分析**开关决定是否解析；句子设为仅离线翻译时，它和自定义提示词都不显示。

## 自带模型(BYOK)

<p align="center">
  <img src="docs/settings.png" width="420" alt="GlossPop 设置：服务商、模型、推理强度与模型兼容性检查">
</p>

设置 ▸ *翻译模型*（顶部一行说明模型当前用在哪里：句子翻译、AI 词典，或只在点按「用 AI 解释一次」时使用）:

1. **服务商 / 端点** — 选择 OpenAI 或 Anthropic Messages 服务商，也可配置自定义中转或本地端点。阿里云百炼分别提供内置的 **OpenAI 兼容**与 **Anthropic 兼容**预设；如需使用业务空间专属 API Host，请选择**自定义 / 中转**，并填写该 Host 及匹配的 API 格式和路径。
2. **API 密钥** — 只存在 macOS **钥匙串**里，别处不留，且按端点(协议、主机与端口；同一主机的 `http://` 与 `https://` 不共用密钥)分别保存：密钥只会发往填写它时所对应的端点，切换服务商时显示的是该服务商自己的密钥。自定义中转支持 Bearer、`x-api-key` 或不认证，不支持服务商专有的 OAuth 与请求签名方式。选择**自动**时，OpenAI 使用 Bearer，Anthropic 使用 `x-api-key`，`localhost` 不发送 API Key。
3. **模型** — 手动输入模型 ID；端点提供 `/v1/models` 时也可拉取列表。阿里云百炼的 Anthropic 端点不提供模型列表，需手动输入模型 ID。**检查兼容性**会用 GlossPop 的内置样例文本与内置提示词,走真实的流式翻译、AI 词典和句子解析链路,检查输出语言并显示各阶段耗时。自定义提示词既不会发送,也不会参与评估。
4. 改动即时生效——对新云端服务的首次检查只发送明确披露的内置样例文本与内置提示词,同时也是今后发送选中文本的一次性确认。每个确认过的服务都会被记住,切换回来无需再次检查。确认之前,你的选中文本不会发往该服务;拉取模型列表会带着为该端点填写的 API 密钥访问端点,但不发送任何文本。

端点是云端/中转时,浮窗底部会标注**「云」**,让你始终知道文字离开了本机;回环地址(`localhost`)标注**「本机」**。界面已本地化为简体中文、繁體中文、English、日本語、한국어、Français、Deutsch、Español、Русский,跟随系统语言。

## 隐私

- **默认零剪贴板**,词/短语路径可完全离线(macOS 系统词典)。在你配置并通过**检查兼容性**确认之前,你的选中文本绝不会发往云端;检查本身不会读取选区、剪贴板、历史记录或生词本,只发送明确披露的内置样例文本与内置提示词,自定义提示词不会发送或参与评估。拉取模型列表会带着为该端点填写的 API 密钥访问端点,但不发送任何文本。如果端点重定向到其他地址(不同的主机、端口或协议),GlossPop 会拒绝跟随,你的密钥和文本都不会发往该地址。
- **本机功能不出本机。** 发音、macOS 即时引擎和本地翻译模型都不经过网络。本地模型的 `llama-server` 只监听回环地址，并由每次启动随机生成的密钥保护。只有在你点**下载**时，GlossPop 才从 Hugging Face 或 ModelScope 下载翻译模型，请求里不含你的任何文本或设置。它从不下载可执行代码：`llama-server` 随签名后的应用一起提供。
- **剑桥词典链接。** 只有在你点按 ↗ 按钮时，浏览器才会在 dictionary.cambridge.org 上打开该词条；GlossPop 本身不会访问该网站。
- 可选的「合成复制」兜底(针对 Safari/Electron 等不暴露选区的 App)**默认关闭**;开启时也会立即恢复你原来的剪贴板。
- 默认情况下，选中内容不会被存储或记录。若开启**翻译历史**，选中内容及已有结果会以明文保存在本机；明确收藏单词或短语时，该词语及其词典结果也会写入本机生词本。
- 生词本中的有效记录以明文形式仅存于本机，可逐条删除、全部清空或随时导出。若 GlossPop 在恢复时保留了损坏的词库文件，会显示备份位置，供你在访达中检查或删除。

## 从源码构建

需要 Xcode 26+ 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)(`brew install xcodegen`)。

```bash
make llama-server   # 可选：构建随应用附带的固定版本 llama.cpp 服务器（Apple 芯片，需要 cmake）
make build          # xcodegen generate + xcodebuild
make run            # 构建并启动
make test           # 单元测试
```

不运行 `make llama-server` 时，构建出的应用不带内置服务器，本地引擎会改用 Homebrew 安装的 `llama-server`。

维护者发布流水线(Developer ID 签名 → 公证 → DMG → Sparkle appcast)见 [`scripts/release.sh`](scripts/release.sh)。

## 参与贡献

欢迎 Issue 和 PR——见 [CONTRIBUTING.md](CONTRIBUTING.md)。macOS 15+,通用二进制(Apple Silicon + Intel),Swift 6(严格并发)。

## 许可证

[AGPL-3.0-or-later](LICENSE)。© 2026 wanruncong。应用内附带 llama.cpp 的 `llama-server`（MIT），其许可声明位于 `GlossPop.app/Contents/Resources/Licenses/llama.cpp`。
