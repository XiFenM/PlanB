# 小红书关注列表与收藏数据导出任务

> 本文档用于在远程服务器上指导 Claude Code 完成小红书个人数据导出与整理任务。
> 架构：**远程服务器跑 Claude Code + Playwright CLI / xiaohongshu-cli，通过 SSH 反向隧道连接本地 Chrome**。

---

## 任务目标

把用户在小红书上的两部分数据导出并用 LLM 整理成本地知识库：

1. **完整关注列表**（约 N 个博主，小红书网页端 UI 已锁，必须走接口）
2. **完整收藏笔记**（标题/正文/作者/链接/图片 URL/收藏时间）

最终交付物：**结构化的 Markdown/JSON 文件**，可导入 Obsidian 或作为后续 LLM 分类的输入。

---

## 核心背景与约束

### 平台现状

- **小红书网页版"我的 → 关注"已经不可点击**，无法通过 UI 看到完整关注列表（平台有意阉割，防批量取关）
- **接口 `/api/sns/web/v1/user/followings` 仍然可用**——给 App、第三方客户端、公开主页服务，平台无法关闭
- **网页版收藏夹可以看到**，但受虚拟滚动 + 接口限流限制，需要脚本化抓取
- 风控维度：签名算法（`x-s` / `x-t` / `x-s-common` / `xsec_token`）、设备指纹、行为频率、IP 信誉

### 技术约束

- 必须使用**真实 Chrome profile + 已登录状态**（我已通过 SSH 反向隧道把本地 Chrome 的 9222 端口映射到服务器 `localhost:9222`）
- **不能用服务器无头 Chrome 直接登录小红书**——IDC IP 会触发验证码和限流
- 请求频率必须节制（高斯抖动延迟 1-2 秒/次），触发风控的代价很高
- 只读操作（读取关注列表/收藏）比写操作风险低一个量级，但仍需克制

---

## 可选工具对比

| 工具 | 优势 | 劣势 | 选型建议 |
|---|---|---|---|
| **`jackwener/xiaohongshu-cli`** | Python CLI，自带 `SKILL.md` for AI agent；反检测做得好（高斯抖动、指纹一致性、验证码冷却）；结构化 YAML/JSON 输出 | 目前未暴露 `followings` 命令，需自己加；stars 少、较新 | ⭐ **首选**，需要扩展一个命令 |
| **`cv-cat/Spider_XHS`** | 成熟；已封装完整 PC API 包括用户关系；签名 JS 每月更新 | 不为 AI agent 设计，需要写胶水代码 | ⭐ 备选 |
| **`NanmiCoder/MediaCrawler`** | ~30k stars 共识之选；Playwright 方案风险最低；自己抓已登录 Chrome | 原作者历史上删过库；收藏爬取要配置 | ⭐ 备选（适合收藏抓取） |
| **Playwright CLI 直接抓网页** | 最通用；零依赖小红书逆向 | 需要自己处理滚动加载、元素定位 | 保底方案 |

---

## 执行计划

### 阶段 1：环境准备

```bash
# 1. 确认 SSH 反向隧道已建立（本地 Chrome 9222 已映射到服务器）
curl http://localhost:9222/json/version
# 应返回 Chrome 版本信息

# 2. 安装 xiaohongshu-cli
uv tool install xiaohongshu-cli
# 或: pipx install xiaohongshu-cli

# 3. 验证登录状态（cookie 应该已从本地 scp 过来）
# 如果是全新服务器，需要先在本地机器上跑 `xhs login` 生成
# ~/.xiaohongshu-cli/cookies.json，然后 scp 到服务器同路径
xhs whoami
# 应返回自己的昵称、粉丝数、获赞数等

# 4. 记录 user_id（后续接口调用需要）
xhs whoami --json > ~/me.json
```

### 阶段 2：扩展 xiaohongshu-cli，添加 `followings` 命令

xiaohongshu-cli 目前有 `follow`/`unfollow`/`favorites`，但**没有列出"我自己的关注列表"的命令**。需要添加。

**给 Claude Code 的指令：**

> 把 `xiaohongshu-cli` 仓库 clone 到工作目录，参照 `xhs_cli/commands/social.py` 里 `follow`/`unfollow` 的写法，添加一个新命令 `xhs followings`：
>
> - 调用小红书接口 `/api/sns/web/v1/user/followings`
> - 请求参数：`user_id`（当前登录用户，从 `xhs whoami` 获取）、`num=30`（每页数量）、`cursor`（翻页游标，首次为空）
> - 循环翻页直到 `has_more=false`
> - 每次请求之间保持高斯抖动延迟（复用 client.py 里现有的延迟逻辑）
> - 输出 YAML 格式，结构：
>
>   ```yaml
>   ok: true
>   schema_version: "1"
>   data:
>     total: 128
>     users:
>       - user_id: xxx
>         nickname: xxx
>         desc: xxx
>         red_id: xxx
>         avatar: https://...
>         fstatus: both / follows
>   ```
>
> - 遇到 HTTP 461/471（验证码）要立刻停下报错，不能盲目重试
> - 遇到 session 过期自动尝试从浏览器刷新 cookie
> - 在 `xhs_cli/cli.py` 注册新命令
> - 写一个简单的单元测试（mock client）

**执行方式：**

```bash
git clone git@github.com:jackwener/xiaohongshu-cli.git
cd xiaohongshu-cli
uv sync
# Claude Code 在这里修改代码
uv run pytest tests/ -v  # 跑测试
uv run xhs followings --yaml > ~/followings.yml  # 实际拉取
```

### 阶段 3：抓取收藏笔记列表

xiaohongshu-cli **已有 `xhs favorites` 命令**，可以直接用。

```bash
# 拉取自己的收藏（自动识别当前用户）
xhs favorites --json > ~/favorites-list.json
```

但 `favorites` 命令返回的通常只是**笔记的元信息列表**（note_id + xsec_token），要拿每条笔记的完整内容（正文/图片/作者），需要循环调用 `xhs read`：

**给 Claude Code 的指令：**

> 写一个 Python 脚本 `enrich_favorites.py`：
>
> 1. 读取 `~/favorites-list.json`
> 2. 对每条笔记调用 `xhs read <note_id> --xsec-token <token> --json`
> 3. 每条之间 sleep 2-5 秒（随机）
> 4. 把完整笔记内容存成 JSONL（每行一条），字段包括：
>    - note_id
>    - title
>    - content（正文）
>    - author (nickname + user_id)
>    - type (image/video)
>    - image_urls / video_url
>    - publish_time
>    - collect_time（收藏时间，如果能拿到）
>    - topics / tags
>    - likes_count / comments_count
>    - source_url
> 5. 支持断点续传：遇到已抓过的 note_id 跳过；遇到 "内容不存在" 标记 `deleted: true` 但继续
> 6. 遇到验证码错误立刻停下，不要继续

### 阶段 4：LLM 整理与归档

数据拿到后交给 Claude Code 本身做整理：

**给 Claude Code 的指令：**

> 读取 `~/followings.yml` 和 `~/favorites.jsonl`，生成两份 Markdown 文件：
>
> **1. `followings-review.md`** —— 关注列表年度大扫除
>
> - 按内容领域自动聚类（美妆/美食/旅行/科技/母婴/健身/穿搭/职场/...）
> - 每个博主一行：昵称 + 简介 + 主要领域标签 + 建议（保留/考虑取关/不确定）
> - "考虑取关"的判断依据：个人简介空白、领域与用户当前兴趣明显不符（基于收藏内容推断用户兴趣）、同主题下已有更优博主
> - 最后附一段总结：**用户关注了多少博主、分布在哪些领域、与兴趣偏离最多的是哪部分**
>
> **2. `favorites-digest.md`** —— 收藏知识库
>
> - 按主题聚类生成小节
> - 每个主题下每条收藏：`## [笔记标题](source_url)`
>   - 作者：xxx
>   - 摘要：一句话总结（LLM 基于正文生成）
>   - 关键信息：如果是教程则列步骤要点，如果是推荐则列推荐物品
>   - 收藏时间
> - 主题顺序按**数量多→少**排列（反映用户真实兴趣重心）
> - 开头写一段"**你收藏的故事**"：从时间跨度、主题演变讲出用户收藏行为的变化轨迹

---

## 风险控制与避坑清单

### 必须做的

- ✅ **先跑 `xhs whoami` 确认登录态正常**，任何异常立刻停
- ✅ **请求之间保持 1-2 秒的随机延迟**（xiaohongshu-cli 默认开启，别关）
- ✅ **一次性跑完，不要每天重复跑**——关注列表变化少，收藏抓一次够用
- ✅ **cookie 从本地 Chrome 提取后 scp 到服务器**，不要在服务器上登录
- ✅ **遇到验证码（HTTP 461/471）立刻停下**，去本地浏览器手动完成验证后再跑

### 不要做的

- ❌ 不要用 `--concurrency` 并发拉取，哪怕工具支持
- ❌ 不要在服务器上的无头 Chrome 里登录小红书（IDC IP 风险极高）
- ❌ 不要循环测试，每次调整后只跑一次小样本（如 `--page 1` 只拉第一页验证）
- ❌ 不要在同一账号同时开着网页版小红书 + 跑 CLI（cookie 会互相踢）
- ❌ 不要把 cookies.json 提交到 Git（加 `.gitignore`）

### 遇到问题的处理

| 错误 | 原因 | 处理 |
|---|---|---|
| `NoCookieError: No 'a1' cookie found` | cookie 没同步过来 | 本地 `xhs login` 后 scp 到服务器 |
| `NeedVerifyError: Captcha required` | 触发验证码 | **停止脚本**，本地浏览器打开 xiaohongshu.com 完成验证，再重新 scp cookie |
| `IpBlockedError: IP blocked` | 服务器 IP 被拉黑 | 换服务器节点，或改成本地跑 |
| `SessionExpiredError` | cookie 过期 | 本地 `xhs login` 刷新，重新 scp |
| 接口返回空 `users: []` 但 `has_more: true` | 翻页游标失效 | 停下来检查 cursor 参数是否正确传递 |

---

## 可选的后续步骤

如果数据拿到后效果好，可以考虑：

1. **抓其他平台**：`jackwener/twitter-cli`、`jackwener/bilibili-cli`（同作者系列）、`MediaCrawler`（抖音/B站/微博/知乎）
2. **建立本地知识库**：把所有平台数据汇总到 Obsidian 或本地 SQLite，做全文搜索
3. **定期增量同步**：每周/每月跑一次差异同步（对比 `user_id` 集合），而不是全量重抓
4. **兴趣变迁分析**：时间序列分析收藏主题的变化，看自己关注点如何迁移

---

## 成功判定标准

- [ ] `xhs followings` 命令跑通并输出完整关注列表（数量与 App 里显示的一致）
- [ ] 收藏笔记 JSONL 条数 ≈ App 显示的收藏数（扣除已删除内容）
- [ ] 两份 Markdown 归档生成，人肉快速 review 合理
- [ ] 全程未触发验证码 / 账号未出现异常提示
- [ ] 整个过程在 1 小时内完成（关注和收藏各千级数量的情况下）

---

## 附录：关键参考

- xiaohongshu-cli: <https://github.com/jackwener/xiaohongshu-cli>
- Spider_XHS (备选): <https://github.com/cv-cat/Spider_XHS>
- MediaCrawler (备选): <https://github.com/NanmiCoder/MediaCrawler>
- 小红书关注列表接口：`GET /api/sns/web/v1/user/followings?user_id=xxx&num=30&cursor=`
- 小红书笔记详情接口：`GET /api/sns/web/v1/feed`（POST，body 含 `source_note_id` 和 `xsec_token`）
