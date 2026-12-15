# 教材下载器（smartedu-textbook-downloader）

把国家中小学智慧教育平台（basic.smartedu.cn）的**电子教材详情页链接**粘贴进来，就能下载该教材的官方 PDF 原文。

- Windows 双击即用：`教材下载器.cmd`
- 零依赖，只需要 Node.js 18 或更高版本
- 自动切换 r1 / r2 / r3 三个 CDN 镜像，校验 PDF 文件头与文件大小
- 版本：v1.0.0

## 快速开始

1. 安装 [Node.js](https://nodejs.org/) 18 或更高版本（Windows 安装包默认会把它加入 PATH）。
2. 从本仓库的 Releases 页面下载 `smartedu-textbook-downloader-v1.0.0.zip` 并解压（或直接使用源码目录）。
3. 双击解压目录里的 `教材下载器.cmd`。
4. 粘贴教材链接（或只粘贴 `contentId`），按回车。
5. 下载完成后，PDF 保存在 `教材下载\` 文件夹里，文件名取自教材书名。

例如这本八年级上册数学教材：

```
https://basic.smartedu.cn/tchMaterial/detail?contentType=assets_document&contentId=81264e9e-22bc-4289-8389-13b40433b5ba&catalogType=tchMaterial&subCatalog=tchMaterial
```

也可以从任意包含 `contentId=...` 参数的国家中小学智慧教育平台链接中提取。只粘贴 `81264e9e-22bc-4289-8389-13b40433b5ba` 这样的裸 contentId 也可以。

> 启动器使用 PATH 里的 `node`；如果找不到，会提示先安装 Node.js 18 或更高版本。

## 命令行用法

在源码目录下执行（PowerShell 示例）：

```powershell
# 下载；默认保存到当前目录的「教材下载」文件夹
node "textbook-downloader.mjs" "<教材链接或 contentId>"

# 查看教材信息，不下载
node "textbook-downloader.mjs" --info "<教材链接>"

# 保存到指定目录
node "textbook-downloader.mjs" "<教材链接>" --dir "D:\电子课本"

# 指定文件名（可省略 .pdf）；与 --dir 同用时放进该目录
node "textbook-downloader.mjs" "<教材链接>" --dir "D:\电子课本" --output "八上数学.pdf"

# 一本已经下载过：重新下载并覆盖
node "textbook-downloader.mjs" "<教材链接>" --force

# 一次下载多本
node "textbook-downloader.mjs" "<链接1>" "<链接2>" "<contentId3>" --dir "D:\电子课本"
```

### 选项

| 选项 | 说明 |
| --- | --- |
| `-d, --dir <目录>` | 保存目录，默认 `./教材下载` |
| `-o, --output <文件名>` | 指定单本教材的保存文件名（自动补 `.pdf`）；与 `--dir` 同用时相对该目录保存；多本时请用 `--dir` |
| `-f, --force` | 文件已存在时重新下载并覆盖 |
| `-i, --info` | 只查询并显示书名、出版社、页数、大小、标签，不下载 |
| `--mirror <1-3>` | 优先使用的 CDN 节点 r1 / r2 / r3；它失败后仍会自动切换其它节点 |
| `-q, --quiet` | 不显示下载进度节点提示 |
| `-h, --help` | 帮助 |
| `-v, --version` | 版本号 |

## 它做了什么

1. 从链接的 `contentId` 参数（或裸 contentId）取出教材 ID。
2. 请求平台的教材元数据 JSON（`s-file-1/2/3.ykt.cbern.com.cn` 三个镜像任一可用即可）：

   ```
   https://s-file-1.ykt.cbern.com.cn/zxx/ndrv2/resources/tch_material/details/<contentId>.json
   ```

3. 在元数据的 `ti_items` 里找到 `ti_file_flag` 为 `source` 的 PDF 条目。
4. 该条目的 `ti_storages` 指向 `r1-ndr-private...` 等需要登录的主机（实测返回 401）。去掉主机名里的 `-private` 后就是公开 CDN 地址，三个节点 r1/r2/r3 互为镜像。
5. 流式下载到 `<文件名>.part`，校验文件头 `%PDF-` 和文件大小，再原子重命名为 `.pdf`；某个节点出现 401/403/404/5xx、超时、断流或返回网页时，自动换下一个节点。
6. 文件名取自 `global_title.zh-CN`，并清理 Windows/macOS/Linux 不允许的字符。

### 下载行为

- 自动命名时目标位置已有同名文件且大小一致：**跳过**，不会重复下载。
- 自动命名时同名但大小不同：改存为 `书名 (2).pdf`，避免覆盖另一本书；用 `--output` 手动指定的文件已存在时直接跳过。
- 加 `--force`：重新下载并覆盖。
- 网络请求超时：连接 30 秒，下载过程中 60 秒没有新数据即判定失败并切换节点。
- 下载过程中在终端显示进度（已下载大小、百分比、速度）。

## 实测（v1.0.0，2026-12-15）

用本工具重新下载上面那本《义务教育教科书·数学八年级上册（人教版）》：

- 182 页，16,124,406 字节（约 15.38 MB）
- 三节点（r1/r2/r3）的 `Content-Length` 均为 16,124,406，文件头均为 `%PDF-1.7`
- 下载结果与官方原文件逐字节相同，SHA-256 为 `4712C71AF5FD36987CE57D7CDE99C744E12763A9AFD839DACBAA8D3F58F08672`
- 同一文件再次下载会被识别为已存在并跳过
- Windows 的 `教材下载器.cmd` 实际走通 `--info`、交互式粘贴、真实下载和报错提示

## 限制

- 目前面向 `tchMaterial` 的**电子教材文档**，且要求元数据里有可下载的 PDF 原文。如果某本教材只有图片版/在线阅读版，会给出明确错误。
- 平台的接口、CDN 主机名或是否需要登录以后可能变化。如果失效，按上面「它做了什么」的步骤检查元数据即可。
- 教材版权归原出版者所有。本工具只用于下载平台上公开提供的电子教材，方便个人学习使用；不要用于批量转载或商业分发。

## 文件

| 文件 | 用途 |
| --- | --- |
| `textbook-downloader.mjs` | 全部实现（Node.js ESM，零依赖） |
| `教材下载器.cmd` | Windows 双击入口（可交互粘贴链接；纯 ASCII、CRLF） |
| `test.mjs` | 单元测试 + 使用模拟网络测试完整下载流程 |
| `package.json` | 包信息与 `npm test` 脚本 |
| `.gitignore` | 忽略下载的教材、分片和本地测试产物 |

仓库只包含本工具自身的源码、测试与通用说明，不包含个人信息、本机路径、账号令牌或教材内容。目录名、脚本名使用 ASCII 字符，避免 `cmd.exe` 在中文代码页下解析批处理路径时出现编码问题；启动器文件名保留中文，可正常双击。

## 开发与测试

需要 Node.js 18.17 或更高版本，无第三方依赖。在源码目录下执行：

```powershell
node test.mjs
```

也可以 `npm test`。测试覆盖：链接解析、书名清理、镜像改写与排序、参数解析、`--dir` + `--output` 组合，以及一次会从失败的 r1 自动切换到 r2 的完整模拟下载；全部不需要联网。

## 许可与声明

本仓库未附带开源许可证，默认保留所有权利。教材内容版权归原出版者所有；本工具只提供下载便利，不存储或分发任何教材内容。
