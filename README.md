# 教材下载器（Windows + Linux 双版本）

用于获取国家中小学智慧教育平台（[basic.smartedu.cn](https://basic.smartedu.cn/)）公开提供的电子教材 PDF 原文。仓库同时包含两套独立实现，按平台选用即可；两版功能一致，互不依赖，无需同时安装两套依赖。

## 版本选择

| 平台 | 入口 | 依赖 | 版本 |
| --- | --- | --- | --- |
| Linux（命令行） | `./textbook-downloader.sh`（兼容别名 `./textbook-downloader`） | POSIX `sh` + `curl` + `awk` | v1.0.1 |
| Windows（也支持 macOS/Linux 命令行） | 双击 `教材下载器.cmd`，或 `node textbook-downloader.mjs` | Node.js 18.17 或更高版本 | v1.0.1 |

## 功能（两版通用）

- 支持教材详情页链接、含 `contentId` 的链接，以及单独的 `contentId`。
- 在三个公开 CDN 镜像之间自动失败切换。
- 先写入 `.part` 临时文件，校验 PDF 文件头与文件大小后，再重命名为 `.pdf`。
- 文件名为教材书名；同名且大小一致的文件自动跳过，同名但大小不同则另存为 `书名 (2).pdf` 等名称；支持 `--force` 覆盖。
- 支持一次下载多本教材、交互式输入，以及查看教材信息但不下载。

## 选项（两版通用）

| 选项 | 说明 |
| --- | --- |
| `-d, --dir <目录>` | 指定保存目录；未指定时使用系统下载目录 |
| `-o, --output <文件名>` | 指定单本教材的文件名，可省略 `.pdf`；相对路径以保存目录为基准 |
| `-f, --force` | 文件已存在时重新下载并覆盖 |
| `-i, --info` | 仅查询并显示书名、出版社、页数、大小和标签 |
| `--mirror <1-3>` | 优先使用的 CDN 节点；失败后仍会自动切换其他节点 |
| `-q, --quiet` | 安静模式，不显示下载进度 |
| `-h, --help` | 显示帮助 |
| `-v, --version` | 显示版本号 |

## Linux 纯 shell 版

### 环境要求

- Linux 系统，具备 POSIX `sh`（`/bin/sh` 即可，bash 不是必需的）。
- `curl`。
- `awk`（`gawk` 或 `mawk` 均可）。
- 基础命令行工具：`sed`、`grep`、`tr`、`wc`、`mktemp`、`head`、`mv`、`rm`、`mkdir`、`dirname` 等。

### 快速开始

1. 下载本仓库源码（或解压 Release 源码包）并进入项目目录。
2. 运行命令行脚本：

```sh
chmod +x textbook-downloader.sh textbook-downloader test.sh
./textbook-downloader.sh --help
./textbook-downloader.sh "<教材链接或 contentId>"
```

3. 也可以不带参数运行 `./textbook-downloader.sh` 进入交互模式，粘贴教材链接或 `contentId` 后按回车。

默认保存目录为 `~/Downloads`（不存在时自动创建）；需要保存到其他位置时使用 `--dir`。

> 仓库同时保留了无扩展名的 `textbook-downloader`（内容与 `textbook-downloader.sh` 相同、同为纯 shell 脚本），旧的 `./textbook-downloader` 命令仍可用。

#### 加入 PATH（可选）

脚本支持通过软链接调用，可把它放到用户命令目录：

```sh
mkdir -p ~/.local/bin
ln -sf "$(pwd)/textbook-downloader.sh" ~/.local/bin/textbook-downloader.sh
# 确认 ~/.local/bin 已在 PATH 中后：
textbook-downloader.sh --version
# 若想使用不带扩展名的命令：
ln -sf "$(pwd)/textbook-downloader.sh" ~/.local/bin/textbook-downloader
```

### 命令行用法

```sh
# 下载到默认下载目录（~/Downloads）
./textbook-downloader.sh "<教材链接或 contentId>"

# 仅查看教材信息，不下载
./textbook-downloader.sh --info "<教材链接>"

# 保存到指定目录
./textbook-downloader.sh "<教材链接>" --dir ~/电子课本

# 指定文件名
./textbook-downloader.sh "<教材链接>" --output "八年级上册数学.pdf"

# 一次下载多本
./textbook-downloader.sh "<链接1>" "<链接2>" --dir ~/电子课本

# 已存在时强制重新下载并覆盖
./textbook-downloader.sh "<教材链接>" --force
```

### 行为说明

- 未指定 `--dir` 时，无论从哪个目录运行，均保存到当前用户的 `~/Downloads`。
- `--dir` 的相对路径以当前目录为基准；`--output` 的相对文件名以最终保存目录为基准，绝对路径按原样使用。
- 自动命名时，目标文件已存在且大小一致则跳过；同名但大小不同则依次尝试 `书名 (2).pdf` 等名称。
- 下载过程先写入 `.part` 临时文件，校验成功后再重命名为 `.pdf`；失败或中断不会留下不完整的目标文件。
- 文件名清理会替换跨平台非法字符，并按 UTF-8 字符安全截断（最长 100 个字符、240 字节）。
- 仅支持平台元数据中提供 PDF 原文的电子教材。若教材只有图片版或在线阅读版，会返回明确错误。
- 依赖环境中的 `awk` 支持字符与字节处理；脚本显式使用 `LC_ALL=C` 解析 JSON 和清理文件名。

### 开发与测试

测试会模拟网络，不依赖外部网络。在源码目录执行：

```sh
sh test.sh
```

测试覆盖链接解析、文件名清理、JSON 解析、镜像排序与切换、参数解析、默认下载目录、交互输入、多教材汇总以及完整下载流程等 116 项断言。

## Windows Node.js 版

### 环境要求

- Node.js 18.17 或更高版本，且 `node` 已加入 `PATH`。
- Windows、macOS 或 Linux。Windows 提供双击入口 `教材下载器.cmd`。

### 快速开始

1. 在本仓库的 Releases 页面下载最新源码包并解压。
2. 确认命令行可执行 `node --version`，输出版本不低于 `v18.17.0`。
3. 双击 `教材下载器.cmd`，或直接运行 `node textbook-downloader.mjs`。
4. 粘贴教材链接或 `contentId`，按回车。下载完成后会显示文件的完整保存路径。

默认保存目录为当前用户的系统下载文件夹：Windows 通常位于当前用户主目录下的 `Downloads` 文件夹（即系统“下载”位置），macOS/Linux 通常为 `~/Downloads`。需要保存到其他位置时使用 `--dir`。

### 命令行用法

```powershell
# 下载到默认下载目录
node textbook-downloader.mjs "<教材链接或 contentId>"

# 仅查看教材信息，不下载
node textbook-downloader.mjs --info "<教材链接>"

# 保存到指定目录
node textbook-downloader.mjs "<教材链接>" --dir "<目录>"

# 指定文件名
node textbook-downloader.mjs "<教材链接>" --output "<文件名>"

# 一次下载多本
node textbook-downloader.mjs "<链接1>" "<链接2>" --dir "<目录>"
```

### 行为说明

- 未指定 `--dir` 时，无论从哪个目录运行，均保存到当前用户的系统下载目录。
- 自动命名时，目标文件已存在且大小一致则跳过；同名但大小不同则依次尝试 `书名 (2).pdf` 等名称。
- 下载过程先写入 `.part` 临时文件，校验成功后再重命名为 `.pdf`，失败不会留下不完整的目标文件。
- 仅支持平台元数据中提供 PDF 原文的电子教材。若教材只有图片版或在线阅读版，会返回明确错误。

### 开发与测试

需要 Node.js 18.17 或更高版本。在源码目录执行：

```powershell
node test.mjs
```

测试覆盖链接解析、文件名清理、镜像切换、参数解析、默认下载目录及完整下载流程，不依赖外部网络。

## 许可与声明

本仓库未附带开源许可证，默认保留所有权利。教材内容版权归原出版者所有；本工具仅提供下载便利，不存储或分发教材内容，请用于个人学习，勿用于批量转载或商业分发。
