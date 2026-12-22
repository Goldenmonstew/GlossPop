import NaturalLanguage
import XCTest

@testable import GlossPop

/// Text with both Chinese or Japanese characters and Latin words: which of them it is written in, and so the
/// language it is translated from. The system's tagger and recogniser take part, so a few may change with macOS.
final class MixedTextTests: XCTestCase {
    private func language(_ text: String, _ first: String = "zh-Hans", _ second: String = "en") -> String {
        InputClassifier.classify(text, first: first, second: second).sourceCode
    }

    private func assertMost(_ texts: [String], are expected: Set<String>, file: StaticString = #filePath, line: UInt = #line) {
        for (first, second) in [("zh-Hans", "en"), ("en", "zh-Hans")] {
            let wrong = texts.filter { !expected.contains(language($0, first, second)) }
            XCTAssertLessThanOrEqual(wrong.count, texts.count / 40, "\(first): \(wrong)", file: file, line: line)
        }
    }

    func testChineseWithForeignWordsIsChinese() {
        assertMost([
            "我今天要开个 meeting", "用 Python 写个 script", "这个 PR 需要 review 一下", "T恤", "这个 bug 怎么 fix？", "欢迎使用 GlossPop 翻译软件!",
            "联系 support@example.com 获取帮助", "iPhone 15 Pro 多少钱？", "维生素C", "卡拉OK", "AA制", "苹果apple", "café 很好喝", "我用iPhone", "这个deadline太紧了",
            "他说 I love you 就走了", "他说“I love you”就走了。", "看完 Game of Thrones 感觉很一般", "The Beatles 的歌很好听", "of 和 from 有什么区别", "in 和 on 的区别",
            "the 是定冠词", "React Native 教程", "Visual Studio Code 插件", "Mac 版", "GitHub 仓库", "Vue 项目如何接入 TypeScript", "Python 如何调用 C++", "IT 行业",
            "US 签证", "SIM卡", "SIM 卡", "U盘", "X光", "B超", "K歌", "T 恤", "A股", "A 股市场", "I 型糖尿病", "iPhone壳", "App 版本", "MIT 大学",
            "请访问https://example.com/docs了解详情", "使用 https://example.com/page 下载", "打开 README.md 文件", "运行 `git pull` 之前先保存", "請幫我 check 一下 email",
            "我想買一個 iPhone", "這個 app 很好用", "发个 email 给我", "样品厚度为5 μm，σ值为2。", "PDF转Word", "Word和Excel", "A和B", "“foo”和“bar”", "x轴",
            "McDonald's 的汉堡很好吃", "需要 2µg 样品", "if 语句和 for", "Vitamin A 每天吃多少", "Type 值是 A", "ｉＰｈｏｎｅ很好用", "C 位", "CEO 说", "ＡＢＣ公司", "Ünal 说",
            "naïve 是什么意思", "“hedge”是什么意思？", "hedge是什么意思", "The Beatles 的歌很好听，比如 Yesterday", "Lord of the Rings 真的很好看，推荐看 IMAX",
            "of 和 from 有什么区别，比如 made of", "JavaScript 里 let 和 const 有什么区别，什么时候用 var", "Python 怎么用 in 判断元素是否在 list",
            "Go 语言里 for 循环怎么写，比如 for range", "“I love you”是什么意思？", "in time 和 on time 有什么区别？", "it's 和 its 怎么区分？", "I love you 是什么意思",
            "Taylor Swift 演唱会", "Open 按钮在哪里", "Cancel 按钮没反应", "OpenAI 人工智能", "Visual Studio Code 编辑器", "look forward to 后面接什么",
            "take off 有几种意思", "How are you 怎么回答", "Let it go 这首歌是谁唱的", "Harry Potter 电影", "Microsoft Word 文档", "New York 时间",
            "Do not disturb 模式怎么关", "Find My 不能用了", "Get Started 按钮点了没反应", "《The Great Gatsby》这本书讲了什么", "Attention Is All You Need 这篇论文",
            "用 make 还是 do 比较好", "make sense 是什么意思？", "I'm fine 和 I'm good 的区别", "What's up 应该怎么回", "Apple Watch 表带", "MacBook Air 充电器",
            "把 dark mode 打开", "今天的 stand-up 改到 3 点", "Q3 的 OKR 还没写完", "这家店的 brunch 不错，推荐 eggs benedict", "\"To be or not to be\" 出自哪里",
            "Wi-Fi 密码是多少", "Python 数据分析", "Type-C 接口", "5G 网络", "Vitamin C 泡腾片", "Excel 里 IF 函数怎么用", "SQL 的 LEFT JOIN 和 INNER JOIN 有什么区别",
            "用 let 声明变量，用 const 声明常量", "see you 和 goodbye 哪个更正式", "look 和 watch 有什么不同", "Watch 怎么连接 iPhone", "Help 菜单里有说明", "Is 和 are 的用法",
            "There is 句型", "be 动词", "have to 和 must 的区别", "明天下午的 presentation 你准备好了吗", "老板说 deadline 提前到周五", "他在 Google 做 software engineer",
            "这个 feature 下个 sprint 再做", "我刚刚 submit 了 paper", "导师让我改 introduction 部分", "Netflix 上有什么好看的剧", "Starbucks 新品测评", "我在 London 读 PhD",
            "伦敦的 Underground 今天又罢工了", "请把 PDF 发到我的 Gmail", "这件事 up to you", "感觉有点 awkward", "他这个人很 nice", "周末一起 brunch 吗", "记得带 ID 去 check in",
            "在 Mac 上怎么截图", "Windows 11 更新失败", "Chrome 插件推荐", "iOS 27 有哪些新功能", "Swift 的 optional 是什么", "git rebase 和 git merge 的区别",
            "npm install 报错", "docker compose 文件怎么写", "如何在 Python 中读取 CSV 文件", "function 关键字的作用", "return 语句", "Hello World 程序",
            "error: file not found 是什么原因", "as soon as possible 的缩写", "used to 和 be used to 的区别", "would 和 could 有什么不同", "break the ice 怎么用",
            "once in a blue moon 是什么意思", "I beg your pardon 是道歉吗", "How do you do 现在还有人说吗", "You are welcome 可以怎么说",
            "Merry Christmas 祝福语", "《Harry Potter》第三部", "小说 Pride and Prejudice 的作者是谁", "Taylor Swift 的新专辑", "看了 Avengers: Endgame 之后很感动",
            "DNA 双螺旋结构", "p 值小于 0.05", "使用 t 检验比较两组", "基于 Transformer 的大型语言模型（Large Language Model, LLM）在自然语言处理中表现出色。",
            "本文提出了一种新的 attention 机制，在 ImageNet 上取得了 state-of-the-art 的结果。", "他毕业于 University of Cambridge，现在在 Oxford 工作。", "NHS 预约流程",
            "Tesco 会员卡", "BBC 新闻", "Boxing Day 打折", "council tax 怎么交", "申请 National Insurance number", "GP 注册需要什么材料", "WhatsApp 群",
            "LinkedIn 简介怎么写", "cover letter 模板", "CV 和 resume 的区别", "A level 考试", "GCSE 成绩",
            "点击 this link 查看详情", "填写 this form 提交申请", "打开 my account", "this paper 提出了一种新方法，在多个数据集上取得了很好的结果。", "this morning 我收到了一封邮件",
            "the doctor 让我每天吃两次药", "my flight 晚点了两个小时", "L'Oréal 出了新款精华，用起来非常清爽。", "L'Occitane 护手霜推荐", "ES module 导入导出",
            "this course 的 workload 很大", "my supervisor 说下周开会", "the bus 又晚点了", "我的 landlord 涨房租了", "this week 作业好多", "my phone 没电了",
            "the lecture 取消了", "our group 一共五个人", "that restaurant 要提前预约", "make an appointment 用中文怎么说", "看完 the paper 再回复你",
            "我约了 the GP 明天上午", "your order 已发货", "我 supervisor 今天没来", "明天 9 点有个 group meeting", "记得 submit 你的 coursework", "这个 module 太难了",
            "图书馆 24 hours 开门", "他 literally 什么都没做", "我们 book 一个 table 吧", "Uber 比 taxi 便宜", "去 Lidl 买菜", "council tax 可以分期付吗",
            "我的 National Insurance number 丢了怎么办", "帮我看看这封 email 怎么回", "the weather 今天真好", "our landlord 不肯修暖气", "your parcel 已经到了",
            "my boss 又让我加班", "these files 都要删掉吗", "a lot of 人都这么说", "in general 我觉得还行", "by the way 你吃了吗", "as a result 我们输了",
            "on the other hand 价格也便宜", "first of all 要准备材料", "for example 苹果和香蕉", "the last bus 是几点", "cup of tea 是什么意思", "no worries 是什么意思",
            "Mind the gap 的意思", "open day 是哪天", "half term 放假吗", "bank holiday 有哪些", "check out 时间是几点", "sold out 了", "out of stock 是缺货吗",
            "两个 for 循环嵌套", "用 pip install 安装依赖", "run 一下 test", "merge 到 main 分支", "这个 API 返回 null", "我 love 这个 idea",
        ], are: ["zh", "zh-TW"])
    }

    func testEnglishWithChineseWordsIsEnglish() {
        assertMost([
            "人工智能 is the future.", "画蛇添足 means overdoing it.", "天安门广场 is in Beijing.", "Alice loves 麻婆豆腐.", "John visited 天安门广场.",
            "Watch 甄嬛传 tonight.", "This is a long English sentence with one 中文 word", "I love 火锅", "I am 王小明", "I'm 张三丰", "This is 北京大学",
            "Where is 天安门广场?", "My name is 王伟", "What does 画蛇添足 mean?", "What does 塞翁失马焉知非福 mean?", "Someone wrote 祝你生日快乐 on the wall.",
            "Is 北京大学 good?", "He told me 我不知道你在说什么 and left.", "Please see the 附件 for details", "Learn the 汉字 for tree", "I'm 王小明",
            "How are you? 你好吗？", "say 你好 to her", "Let's 吃火锅", "Everybody knows the answer. 大家都知道答案是什么。", "Thank you 王老师",
            "The word 缘分 has no direct translation.", "We had 小笼包 for lunch.", "My teacher recommended 红楼梦.", "Have you read 三体?",
            "The character 好 is made of 女 and 子.", "I bought it on 淘宝.", "She lives in 朝阳区.", "The company 字节跳动 owns TikTok.", "Open the 设置 menu.",
            "孔子 was a philosopher.", "“关系” is an important concept in China.", "微信 is used by a billion people.", "李白 wrote many poems.",
            "北京 has a population of 21 million.", "The dish is called 麻婆豆腐.", "People say 加油 to cheer someone on.", "Meet me at 五道口 tomorrow.",
            "北京大学 was founded in 1898.", "New word: 躺平 means lying flat.", "Google acquired 某某公司 last year.",
            "The Great Wall (长城) is one of the most famous landmarks in China.", "President Xi (习近平) arrived in London on Tuesday.",
            "The concept of 面子 is hard to translate.", "I can't find the 设置 button in this app.", "She ordered 宫保鸡丁 and a beer.",
            "In Chinese, 你好 means hello.", "My Chinese name is 李明.", "We visited 故宫 yesterday.", "He always says 没关系 when I apologise.",
            "The restaurant 海底捞 opened a branch in London.", "You should try 北京烤鸭.", "Does anyone know what 内卷 means?", "Can you pass me the 酱油?",
            "I'm learning how to write 汉字.", "This book was written by 鲁迅.", "Our office is near 国贸.", "They serve 担担面 and 小笼包.",
            "Tencent, the owner of WeChat (微信), reported strong growth in the third quarter.", "The poem 静夜思 was written in the Tang dynasty.",
            "Remember to say 谢谢.", "Welcome to 上海", "An introduction to 书法", "The best 火锅 in town", "My mum's 红烧肉 is amazing.",
            "What's the difference between 的 and 得?", "How do I pronounce 觉得?", "The 春节 holiday lasts for a week.", "She replied with 哈哈哈.",
            "I bought two 粽子 for lunch.", "The film 霸王别姬 won the Palme d'Or in 1993.",
            "Do you speak 中文?", "Please reply in 中文.", "I am learning 中文.", "How do you say that in 中文?", "Is there a 中文 version?", "I need a 翻译.",
            "What is the 发音 of this?", "I am in London, 英国", "I was in the UK, 伦敦", "He is at Oxford, 英国", "My favourite 火锅", "The word 缘分",
            "An introduction to 书法", "Can you explain 语法?", "Is this 正宗?", "We speak 中文 at home.", "She teaches 中文 in Leeds.",
            "This tea is called 龙井.", "Can I pay with 支付宝?", "My wife is from 成都.", "We celebrate 中秋节 every year.", "Is 老干妈 available at Tesco?",
            "This is my friend 李雷.", "He told us about 高考.", "She cooked 番茄炒蛋 for dinner.", "The bakery sells 蛋挞 and 菠萝包.",
            "I'd like to learn about 茶道.", "Where can I buy 豆浆 in Leeds?", "Do people still use 粮票?", "The 高铁 from 北京 to 上海 takes four hours.",
            "She posted it on 小红书 last night.", "Please call me 小王.", "His surname is 欧阳.", "I grew up in 哈尔滨.",
            "There's a new 奶茶 shop near the station.", "What does the character 福 mean?", "They named their son 子涵.",
            "A bowl of 兰州拉面 costs £12.",
        ], are: ["en"])
    }

    func testJapaneseWithForeignWordsIsJapanese() {
        assertMost([
            "iPhone 発売", "WiFi接続", "Web会議", "このAPIを使う", "iPhoneの使い方", "GitHubのアカウント", "SwiftUIでUIを作る", "Tシャツ", "OKです", "ABCマート", "株式会社ABC", "JR東京",
            "ABC株式会社", "Web図書館", "東京 Tower", "“I love you”はどういう意味ですか", "I love you はどういう意味ですか", "Python 入門書を読む", "Pythonでファイルを読み込む方法",
            "Macの設定を変更する", "TOEICの点数が上がった", "YouTubeで動画を見る", "Wi-Fiに接続できません", "LINEのアカウント", "make sense はどういう意味？",
        ], are: ["ja"])
        assertMost([
            "ラーメン is delicious.", "I love ラーメン", "This is a ラーメン shop", "Meet me at 渋谷 station tonight.", "The word おもてなし means hospitality.",
            "She works at トヨタ.", "I'm reading a book by 村上春樹.",
        ], are: ["en"])
    }

    func testOtherLanguagesWithChineseWordsAreLeftToTheRecogniser() {
        for (text, expected) in [("Je suis 王小明", "fr"), ("J'habite à 北京.", "fr"), ("Ich liebe 火锅.", "de"), ("Ich wohne in 上海.", "de")] {
            XCTAssertEqual(language(text), expected, text)
        }
    }

    /// Translated into the language it was already in before.
    func testTheTargetIsTheReadersOtherLanguage() {
        for text in ["我今天要开个 meeting", "make sense 是什么意思？", "look forward to 后面接什么", "T恤", "Harry Potter 电影"] {
            for (first, second) in [("en", "zh-Hans"), ("zh-Hans", "en")] {
                let classified = InputClassifier.classify(text, first: first, second: second)
                XCTAssertTrue(classified.confident, text)
                XCTAssertEqual(TargetLanguage.resolve(source: classified.source, first: first, second: second),
                               Locale.Language(identifier: "en"), text)
            }
        }
        for text in ["人工智能 is the future.", "Alice loves 麻婆豆腐.", "天安门广场 is in Beijing."] {
            let classified = InputClassifier.classify(text, first: "en", second: "zh-Hans")
            XCTAssertTrue(classified.confident, text)
            XCTAssertEqual(TargetLanguage.resolve(source: classified.source, first: "en", second: "zh-Hans"), Locale.Language(identifier: "zh-Hans"), text)
        }
    }

    func testChineseKeepsTheScriptItIsWrittenIn() {
        for text in ["請幫我 check 一下 email", "我想買一個 iPhone"] { XCTAssertEqual(language(text), "zh-TW", text) }
        // Script-neutral text is in the reader's own script, and Simplified for a reader of no Chinese.
        XCTAssertEqual(language("T恤", "zh-Hant", "en"), "zh-TW")
        XCTAssertEqual(language("T恤", "en", "fr"), "zh")
    }

    func testCharactersBothLanguagesHaveGoToTheReadersUnlessTheRecogniserIsCertain() {
        XCTAssertEqual(language("K歌"), "zh")
        XCTAssertEqual(language("K歌", "ja", "en"), "ja")
        XCTAssertEqual(language("JR東京"), "ja")
        XCTAssertEqual(language("OpenAI 人工智能", "ja", "en"), "zh")
        // The middle dot of Chinese names is in the same block as kana, but is none.
        XCTAssertEqual(language("哈利・波特 Potter"), "zh")
    }

    func testWhatIsQuotedDoesNotCountUnlessItIsAll() {
        XCTAssertEqual(language("He asked me “你吃饭了吗？” again."), "en")
        XCTAssertEqual(language("“I love you”是什么意思？"), "zh")
        XCTAssertEqual(language("“我今天要开个 meeting”"), "zh")
        // A label is no sentence.
        XCTAssertEqual(language("title: \"确定要删除这些文件吗？\""), "zh")
        XCTAssertEqual(language("先运行 `brew install the-tool` 再试"), "zh")
    }

    func testAnEnglishNoteWithAChineseGlossIsEnglish() {
        for text in [
            "'an arm and a leg' = very expensive/贵得离谱; hyperbolic idiom.",
            "Archaic purpose clause with a bare temporal relative, as they were flagged; render 以免…当天下午.",
        ] {
            XCTAssertEqual(language(text), "en", text)
        }
    }

    /// Everything else is left to the recogniser.
    func testOnlyMixedTextIsJudged() {
        for text in [
            "", "12345", "The quick brown fox", "serendipity", "Je ne sais pas.", "Schadenfreude", "东京", "東京", "株式会社", "人工智能",
            "这个方案的可行性还有待进一步研究。", "今日はいい天気ですね。", "안녕하세요", "이 API를 사용하세요", "iPhone 사용법", "韓國 여행 API",
            "Привет", "Это 中文 API", "σ值为2", "5 μm", "👍🏽",
        ] {
            XCTAssertNil(InputClassifier.detectionOfMixedText(text, recognised: nil, userLanguages: [.simplifiedChinese, .english]), text)
        }
    }

    func testALongPassageIsJudgedQuickly() {
        let text = String(repeating: "我们用 Transformer 做 baseline，然后 fine-tune 一个更大的 model，最后 report 结果。", count: 400)
        let start = ContinuousClock.now
        XCTAssertEqual(language(text), "zh")
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
    }
}
