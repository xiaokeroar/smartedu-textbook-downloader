#!/usr/bin/env node
/**
 * 国家中小学智慧教育平台 · 电子教材下载器
 *
 * 用法：粘贴教材详情页链接或 contentId，下载平台提供的官方 PDF 原文。
 * 依赖：Node.js 18 及以上版本，无需安装任何 npm 包。
 */

import { promises as fsp, existsSync, statSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline/promises';
import { pathToFileURL } from 'node:url';

export const VERSION = '1.3.0';

/** 默认保存到当前用户的标准下载目录。测试可传入 homeDir，避免写入真实用户目录。 */
export function getDefaultOutDir(homeDir = os.homedir()) {
  return path.join(homeDir, 'Downloads');
}

const METADATA_HOSTS = ['s-file-1', 's-file-2', 's-file-3'];
const METADATA_TIMEOUT_MS = 20_000;
const HEADER_TIMEOUT_MS = 30_000;
const IDLE_TIMEOUT_MS = 60_000;

const UUID_RE = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;
const UUID_EXACT_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const HEADERS = {
  'User-Agent':
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
  Referer: 'https://basic.smartedu.cn/',
};

export class DownloaderError extends Error {
  constructor(message) {
    super(message);
    this.name = 'DownloaderError';
  }
}

/* -------------------------------------------------------------------------- */
/* 输入解析                                                                    */
/* -------------------------------------------------------------------------- */

/**
 * 从详情页 URL、带 contentId 的 URL 或裸 contentId 中提取 contentId。
 * 支持从较长文本里直接复制出来的、含有零宽字符的链接。
 */
export function extractContentId(input) {
  const raw = String(input ?? '')
    .replace(/[\u200B-\u200D\uFEFF]/g, '')
    .trim();
  if (!raw) throw new DownloaderError('输入为空：请提供教材链接或 contentId。');

  if (UUID_EXACT_RE.test(raw)) return raw.toLowerCase();

  let fromUrl = null;
  try {
    const url = new URL(raw);
    fromUrl = url.searchParams.get('contentId');
  } catch {
    // 不是完整 URL，继续用正则在整个字符串里找 UUID。
  }
  if (fromUrl) {
    const value = fromUrl.replace(/[\u200B-\u200D\uFEFF]/g, '').trim();
    if (UUID_EXACT_RE.test(value)) return value.toLowerCase();
  }

  const match = raw.match(UUID_RE);
  if (match) return match[0].toLowerCase();

  throw new DownloaderError(
    `无法从输入中识别 contentId：${raw}\n请粘贴形如 https://basic.smartedu.cn/tchMaterial/detail?...contentId=... 的教材链接。`,
  );
}

/* -------------------------------------------------------------------------- */
/* 教材元数据                                                                  */
/* -------------------------------------------------------------------------- */

export function metadataUrls(contentId) {
  return METADATA_HOSTS.map(
    (host) =>
      `https://${host}.ykt.cbern.com.cn/zxx/ndrv2/resources/tch_material/details/${encodeURIComponent(contentId)}.json`,
  );
}

function describeError(error) {
  if (!error) return '未知错误';
  if (error.name === 'TimeoutError') return '请求超时';
  if (error.name === 'AbortError') return '请求被中止';
  const cause = error.cause;
  if (cause) {
    const code = cause.code || cause.name;
    if (code === 'ENOTFOUND') return '域名解析失败（请检查网络连接）';
    if (code === 'ECONNRESET') return '连接被重置';
    if (code === 'ETIMEDOUT') return '连接超时';
    if (code === 'CERT_HAS_EXPIRED' || code === 'UNABLE_TO_VERIFY_LEAF_SIGNATURE') {
      return `TLS 证书校验失败（${code}）`;
    }
    if (code) return `${error.message}（${code}）`;
  }
  return error.message || String(error);
}

async function discardBody(response) {
  try {
    await response.body?.cancel();
  } catch {
    // 丢弃失败也没有关系。
  }
}

/**
 * 查询教材元数据。s-file-1 不可用时自动尝试镜像 s-file-2 / s-file-3。
 */
export async function fetchMetadata(contentId, options = {}) {
  const fetchImpl = options.fetchImpl || fetch;
  const timeoutMs = options.timeoutMs || METADATA_TIMEOUT_MS;
  const failures = [];
  let onlyNotFound = true;

  for (const url of metadataUrls(contentId)) {
    const host = new URL(url).hostname;
    try {
      const response = await fetchImpl(url, {
        headers: { ...HEADERS, Accept: 'application/json' },
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (!response.ok) {
        await discardBody(response);
        failures.push(`${host}: HTTP ${response.status}`);
        if (response.status !== 404) onlyNotFound = false;
        continue;
      }
      let data;
      try {
        data = await response.json();
      } catch {
        failures.push(`${host}: 返回的不是有效 JSON`);
        onlyNotFound = false;
        continue;
      }
      if (!data || typeof data !== 'object' || !Array.isArray(data.ti_items)) {
        failures.push(`${host}: 返回数据中没有教材文件列表`);
        onlyNotFound = false;
        continue;
      }
      return data;
    } catch (error) {
      failures.push(`${host}: ${describeError(error)}`);
      onlyNotFound = false;
    }
  }

  if (onlyNotFound) {
    throw new DownloaderError(
      `未找到该教材（contentId：${contentId}）。请确认它是国家中小学智慧教育平台的「电子教材」链接。`,
    );
  }
  throw new DownloaderError(`获取教材信息失败：${failures.join('；')}`);
}

export function getTitle(meta) {
  const titles = meta?.global_title;
  if (titles && typeof titles === 'object') {
    for (const key of ['zh-CN', 'zh-Hans', 'zh', 'en-US']) {
      if (typeof titles[key] === 'string' && titles[key].trim()) return titles[key].trim();
    }
    for (const value of Object.values(titles)) {
      if (typeof value === 'string' && value.trim()) return value.trim();
    }
  }
  if (typeof meta?.title === 'string' && meta.title.trim()) return meta.title.trim();
  return meta?.id || '未命名教材';
}

function looksLikePdf(item) {
  if (!item || typeof item !== 'object') return false;
  if (String(item.ti_format || '').toLowerCase() === 'pdf') return true;
  const storages = Array.isArray(item.ti_storages) ? item.ti_storages : [];
  return storages.some((url) => /\.pdf(?:$|[?#])/i.test(String(url)));
}

/**
 * 在 ti_items 里找到原始 PDF（ti_file_flag 为 "source" 的那一条）。
 */
export function pickSourceItem(meta) {
  const items = Array.isArray(meta?.ti_items) ? meta.ti_items : [];
  const pdfItems = items.filter(looksLikePdf);
  return (
    pdfItems.find((item) => item.ti_file_flag === 'source') ||
    pdfItems.find((item) => item.ti_is_source_file === true) ||
    pdfItems.find((item) => item.ti_file_flag !== 'thumbnail') ||
    null
  );
}

function requirementNumber(item, name) {
  const requirements = item?.custom_properties?.requirements;
  if (!Array.isArray(requirements)) return null;
  const found = requirements.find((r) => r && r.name === name);
  const value = Number(found?.value);
  return Number.isFinite(value) && value > 0 ? value : null;
}

export function summarizeMetadata(meta) {
  const item = pickSourceItem(meta);
  const provider = Array.isArray(meta?.provider_list)
    ? meta.provider_list
        .map((p) => (typeof p === 'string' ? p : p?.name))
        .filter(Boolean)
        .join('、')
    : '';
  const tags = Array.isArray(meta?.tag_list)
    ? [...new Set(meta.tag_list.map((t) => t?.tag_name).filter(Boolean))]
    : [];
  let pages = requirementNumber(item, 'pagesize');
  if (!pages) {
    for (const candidate of Array.isArray(meta?.ti_items) ? meta.ti_items : []) {
      pages = requirementNumber(candidate, 'pagesize');
      if (pages) break;
    }
  }
  const size = Number(item?.ti_size ?? meta?.size ?? 0) || 0;
  return {
    id: meta?.id || meta?.global_resource_id || '',
    title: getTitle(meta),
    provider,
    tags,
    size,
    pages,
    updateTime: meta?.update_time || null,
  };
}

/* -------------------------------------------------------------------------- */
/* 下载地址与文件名                                                            */
/* -------------------------------------------------------------------------- */

/**
 * 元数据里的 ti_storages 指向 -private 的主机（需要登录，会返回 401）。
 * 去掉 "-private" 后就是同一份文件的公开 CDN 地址，可直接下载。
 */
export function toPublicMirrorUrl(rawUrl) {
  const url = new URL(rawUrl);
  if (url.hostname.includes('-private.')) {
    url.hostname = url.hostname.replace(/-private\./g, '.');
  }
  return url.href;
}

/**
 * 生成按优先级排序的候选下载地址（公开 CDN，r1/r2/r3 互为镜像）。
 */
export function buildDownloadCandidates(meta, preferredMirror = null) {
  const item = pickSourceItem(meta);
  if (!item) {
    throw new DownloaderError('该资源没有提供可下载的 PDF 原文（可能只有在线阅读版本）。');
  }
  const storages = Array.isArray(item.ti_storages)
    ? item.ti_storages.filter((url) => typeof url === 'string' && /^https?:\/\//i.test(url))
    : [];
  if (!storages.length) throw new DownloaderError('教材条目里没有可用的下载地址。');

  const entries = [];
  const seen = new Set();
  for (const raw of storages) {
    let url = raw;
    try {
      url = toPublicMirrorUrl(raw);
    } catch {
      // 非法 URL 留给 fetch 去报错，或者被后续候选替代。
    }
    if (seen.has(url)) continue;
    seen.add(url);
    let host = '';
    try {
      host = new URL(url).hostname.toLowerCase();
    } catch {
      // 忽略，稍后作为最后候选。
    }
    const match = host.match(/^r([123])-/);
    entries.push({ url, node: match ? Number(match[1]) : 99 });
  }

  const preferred = preferredMirror ? Number(preferredMirror) : null;
  const order = preferred ? [preferred, ...[1, 2, 3].filter((n) => n !== preferred), 99] : [1, 2, 3, 99];
  entries.sort((a, b) => order.indexOf(a.node) - order.indexOf(b.node));

  return { item, urls: entries.map((e) => e.url) };
}

/**
 * 生成适合 Windows / macOS / Linux 的文件名（去掉非法字符与保留设备名）。
 */
export function sanitizeFilename(name, fallback = '未命名教材') {
  let result = String(name ?? '').normalize('NFC');
  result = result
    .replace(/[<>:"\/\\|?*\u0000-\u001F\u007F]/g, '_')
    .replace(/\s+/g, ' ')
    .trim()
    .replace(/[. ]+$/g, '');
  if (/^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$/i.test(result)) result = `_${result}`;
  const chars = Array.from(result);
  if (chars.length > 100) {
    result = chars
      .slice(0, 100)
      .join('')
      .replace(/[. ]+$/g, '');
  }
  return result || fallback;
}

export function formatBytes(bytes) {
  const value = Number(bytes);
  if (!Number.isFinite(value) || value <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  const index = Math.min(units.length - 1, Math.floor(Math.log(value) / Math.log(1024)));
  const number = value / 1024 ** index;
  return `${number.toFixed(index === 0 ? 0 : 2)} ${units[index]}`;
}

function formatDuration(seconds) {
  if (seconds < 60) return `${seconds.toFixed(1)} 秒`;
  const minutes = Math.floor(seconds / 60);
  const rest = Math.round(seconds - minutes * 60);
  return `${minutes} 分 ${rest} 秒`;
}

/* -------------------------------------------------------------------------- */
/* 下载                                                                        */
/* -------------------------------------------------------------------------- */

class Progress {
  constructor(stream, quiet) {
    this.stream = stream;
    this.quiet = quiet;
    this.started = Date.now();
    this.lastRender = 0;
    this.dirty = false;
  }

  update(downloaded, total) {
    if (this.quiet || !this.stream.isTTY) return;
    const now = Date.now();
    if (now - this.lastRender < 100) return;
    this.lastRender = now;
    const percent = total > 0 ? Math.min(100, (downloaded / total) * 100) : 0;
    const seconds = Math.max((now - this.started) / 1000, 0.001);
    const line =
      `  下载中 ${percent.toFixed(1).padStart(5)}%  ` +
      `${formatBytes(downloaded)} / ${total > 0 ? formatBytes(total) : '未知大小'}  ` +
      `${formatBytes(downloaded / seconds)}/s`;
    this.stream.write(`\r\x1b[K${line}`);
    this.dirty = true;
  }

  clear() {
    if (!this.quiet && this.stream.isTTY && this.dirty) {
      this.stream.write('\r\x1b[K');
      this.dirty = false;
    }
  }

  finish(bytes, seconds) {
    this.clear();
    if (this.quiet) return;
    const safeSeconds = Math.max(seconds, 0.001);
    this.stream.write(
      `  下载完成：${formatBytes(bytes)}，用时 ${formatDuration(seconds)}（平均 ${formatBytes(bytes / safeSeconds)}/s）\n`,
    );
  }
}

async function safeUnlink(filePath) {
  try {
    await fsp.unlink(filePath);
  } catch {
    // 文件不存在或已被删除，忽略。
  }
}

async function attemptDownload(fetchImpl, url, tmpPath, expectedSize, onProgress) {
  const controller = new AbortController();
  let headerTimedOut = false;
  const headerTimer = setTimeout(() => {
    headerTimedOut = true;
    controller.abort();
  }, HEADER_TIMEOUT_MS);

  let response;
  try {
    response = await fetchImpl(url, {
      headers: HEADERS,
      signal: controller.signal,
      redirect: 'follow',
    });
  } catch (error) {
    clearTimeout(headerTimer);
    throw new DownloaderError(
      headerTimedOut ? `连接超时（${HEADER_TIMEOUT_MS / 1000} 秒没有响应）` : `无法连接：${describeError(error)}`,
    );
  }
  clearTimeout(headerTimer);

  if (!response.ok) {
    await discardBody(response);
    throw new DownloaderError(`HTTP ${response.status}`);
  }

  const contentType = String(response.headers.get('content-type') || '').toLowerCase();
  if (contentType.includes('text/html') || contentType.includes('application/xml')) {
    await discardBody(response);
    throw new DownloaderError(`服务器返回了网页而不是 PDF（Content-Type: ${contentType}）`);
  }

  const contentLength = Number(response.headers.get('content-length')) || 0;
  const encoding = String(response.headers.get('content-encoding') || '').toLowerCase();
  if (expectedSize > 0) {
    expectedSize = Number(expectedSize);
  } else if (!encoding || encoding === 'identity') {
    expectedSize = contentLength;
  } else {
    expectedSize = 0;
  }

  let handle;
  try {
    handle = await fsp.open(tmpPath, 'w');
  } catch (error) {
    await discardBody(response);
    const wrapped = new DownloaderError(`无法写入文件：${describeError(error)}`);
    wrapped.fatal = true;
    throw wrapped;
  }

  let downloaded = 0;
  let head = Buffer.alloc(0);
  let idleTimer = null;
  let idleTimedOut = false;
  const armIdleTimer = () => {
    if (idleTimer) clearTimeout(idleTimer);
    idleTimer = setTimeout(() => {
      idleTimedOut = true;
      controller.abort();
    }, IDLE_TIMEOUT_MS);
  };

  try {
    if (!response.body) throw new Error('响应没有内容');
    armIdleTimer();
    for await (const chunk of response.body) {
      armIdleTimer();
      const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      if (head.length < 5) {
        head = Buffer.concat([head, buffer.subarray(0, 5 - head.length)]);
        if (head.length === 5 && head.toString('latin1') !== '%PDF-') {
          throw new Error('返回的数据不是 PDF 文件（文件头校验失败）');
        }
      }
      if (buffer.length) {
        await handle.write(buffer);
        downloaded += buffer.length;
        onProgress?.(downloaded, expectedSize);
      }
    }
    if (idleTimer) clearTimeout(idleTimer);
  } catch (error) {
    if (idleTimer) clearTimeout(idleTimer);
    await handle.close().catch(() => {});
    await safeUnlink(tmpPath);
    throw new DownloaderError(
      idleTimedOut ? `下载超时（${IDLE_TIMEOUT_MS / 1000} 秒没有新数据）` : `下载中断：${describeError(error)}`,
    );
  }

  await handle.close().catch(() => {});
  if (downloaded < 5 || head.length < 5 || head.toString('latin1') !== '%PDF-') {
    await safeUnlink(tmpPath);
    throw new DownloaderError('返回的数据不是有效的 PDF 文件');
  }
  if (expectedSize > 0 && downloaded !== expectedSize) {
    await safeUnlink(tmpPath);
    throw new DownloaderError(`下载大小不符：期望 ${expectedSize} 字节，实际 ${downloaded} 字节`);
  }
  return { bytes: downloaded, url };
}

/**
 * 依次尝试候选节点，下载成功后原子替换到目标路径。
 */
export async function downloadWithFallback(candidates, targetPath, options = {}) {
  const fetchImpl = options.fetchImpl || fetch;
  const stdout = options.stdout || process.stdout;
  const quiet = Boolean(options.quiet);
  const force = Boolean(options.force);
  const expectedSize = Number(options.expectedSize) || 0;

  await fsp.mkdir(path.dirname(path.resolve(targetPath)), { recursive: true });
  const tmpPath = `${targetPath}.part`;
  await safeUnlink(tmpPath);
  let lastError = null;

  for (let index = 0; index < candidates.length; index++) {
    let host = candidates[index];
    try {
      host = new URL(candidates[index]).hostname;
    } catch {
      // 保留原值用于提示。
    }
    if (!quiet) stdout.write(`  下载节点 ${index + 1}/${candidates.length}：${host}\n`);

    const started = Date.now();
    const progress = new Progress(stdout, quiet);
    let result;
    try {
      result = await attemptDownload(fetchImpl, candidates[index], tmpPath, expectedSize, (downloaded, total) =>
        progress.update(downloaded, total),
      );
    } catch (error) {
      progress.clear();
      lastError = error;
      await safeUnlink(tmpPath);
      if (error?.fatal) throw error;
      if (!quiet) {
        stdout.write(
          `  节点不可用：${error.message}${index < candidates.length - 1 ? '，自动切换下一个节点…' : ''}\n`,
        );
      }
      continue;
    }

    try {
      if (force) await fsp.rm(targetPath, { force: true });
      await fsp.rename(tmpPath, targetPath);
    } catch (error) {
      progress.clear();
      await safeUnlink(tmpPath);
      const wrapped = new DownloaderError(`无法保存文件：${describeError(error)}`);
      wrapped.fatal = true;
      throw wrapped;
    }
    progress.finish(result.bytes, (Date.now() - started) / 1000);
    return { bytes: result.bytes, url: result.url, host: host };
  }

  throw new DownloaderError(
    `所有下载节点都失败了（共尝试 ${candidates.length} 个），最后错误：${describeError(lastError)}`,
  );
}

/* -------------------------------------------------------------------------- */
/* 命令行                                                                      */
/* -------------------------------------------------------------------------- */

export const HELP = `教材下载器 v${VERSION}
从国家中小学智慧教育平台（basic.smartedu.cn）下载「电子教材」的官方 PDF 原文。

用法：
  node textbook-downloader.mjs [选项] <链接或 contentId>...
  node textbook-downloader.mjs              不带参数时进入交互模式

选项：
  -d, --dir <目录>      保存到指定目录（默认：当前用户的「下载」文件夹）
  -o, --output <文件名> 指定单本教材的保存文件名（可省略 .pdf 后缀；相对默认或指定目录）
  -f, --force           已存在时重新下载并覆盖
  -i, --info            只显示教材信息，不下载
      --mirror <1-3>    优先使用的 CDN 节点（失败时仍会自动切换）
  -q, --quiet           安静模式（不显示下载进度）
  -h, --help            显示本帮助
  -v, --version         显示版本号

示例：
  node textbook-downloader.mjs "https://basic.smartedu.cn/tchMaterial/detail?...contentId=..."
  node textbook-downloader.mjs 81264e9e-22bc-4289-8389-13b40433b5ba
  node textbook-downloader.mjs <链接> -d "D:\\电子课本"
  node textbook-downloader.mjs <链接> -o "八年级上册数学.pdf" --force

也可以直接双击「教材下载器.cmd」，粘贴链接后回车。
`;

export function parseArgs(argv) {
  const options = {
    inputs: [],
    dir: null,
    output: null,
    force: false,
    info: false,
    quiet: false,
    mirror: null,
    help: false,
    version: false,
  };
  const args = [...argv];
  const takeValue = (index, name) => {
    const value = args[index + 1];
    if (value === undefined || value === '') throw new DownloaderError(`选项 ${name} 缺少参数。`);
    return value;
  };

  for (let index = 0; index < args.length; index++) {
    const arg = args[index];
    if (arg === '--') {
      options.inputs.push(...args.slice(index + 1));
      break;
    }
    if (arg === '-h' || arg === '--help') options.help = true;
    else if (arg === '-v' || arg === '--version') options.version = true;
    else if (arg === '-f' || arg === '--force') options.force = true;
    else if (arg === '-i' || arg === '--info') options.info = true;
    else if (arg === '-q' || arg === '--quiet') options.quiet = true;
    else if (arg === '-d' || arg === '--dir' || arg === '--out-dir') {
      options.dir = takeValue(index, arg);
      index++;
    } else if (arg === '-o' || arg === '--output') {
      options.output = takeValue(index, arg);
      index++;
    } else if (arg === '--mirror') {
      const value = takeValue(index, arg);
      if (!/^[123]$/.test(value)) throw new DownloaderError('--mirror 只能是 1、2 或 3。');
      options.mirror = Number(value);
      index++;
    } else if (arg.startsWith('--dir=')) {
      options.dir = arg.slice('--dir='.length) || null;
      if (!options.dir) throw new DownloaderError('选项 --dir 缺少参数。');
    } else if (arg.startsWith('--output=')) {
      options.output = arg.slice('--output='.length) || null;
      if (!options.output) throw new DownloaderError('选项 --output 缺少参数。');
    } else if (arg.startsWith('--mirror=')) {
      const value = arg.slice('--mirror='.length);
      if (!/^[123]$/.test(value)) throw new DownloaderError('--mirror 只能是 1、2 或 3。');
      options.mirror = Number(value);
    } else if (arg.startsWith('-') && arg !== '-') {
      throw new DownloaderError(`未知选项：${arg}\n运行 node textbook-downloader.mjs --help 查看用法。`);
    } else {
      options.inputs.push(arg);
    }
  }

  return options;
}

function printSummary(summary, stdout) {
  const lines = ['', `《${summary.title}》`];
  if (summary.provider) lines.push(`  出版：${summary.provider}`);
  const spec = [];
  if (summary.pages) spec.push(`${summary.pages} 页`);
  if (summary.size) spec.push(formatBytes(summary.size));
  if (spec.length) lines.push(`  规格：${spec.join('，')}`);
  if (summary.tags.length) lines.push(`  标签：${summary.tags.join(' / ')}`);
  lines.push(`  contentId：${summary.id}`);
  stdout.write(`${lines.join('\n')}\n`);
}

async function processOne(input, options, fetchImpl, stdout) {
  const contentId = extractContentId(input);
  if (!options.quiet) stdout.write(`\n正在查询教材信息（${contentId}）…\n`);

  const meta = await fetchMetadata(contentId, { fetchImpl });
  const summary = summarizeMetadata(meta);
  printSummary(summary, stdout);

  if (options.info) return { status: 'info' };

  const { item, urls } = buildDownloadCandidates(meta, options.mirror);
  if (!urls.length) throw new DownloaderError('教材条目里没有可用的下载地址。');
  const expectedSize = Number(item.ti_size) || 0;
  const baseName = sanitizeFilename(summary.title);
  const outDir = options.outDir;
  const explicitOut = options.explicitOut;

  let target = explicitOut || path.join(outDir, `${baseName}.pdf`);

  if (existsSync(target) && !options.force) {
    let info = null;
    try {
      info = statSync(target);
    } catch {
      // 无法读取时按不存在处理。
    }
    if (info?.isFile() && explicitOut) {
      stdout.write(`  已存在，跳过：${target}\n  提示：加 --force 可重新下载并覆盖。\n`);
      return { status: 'skipped', target };
    }
    if (info?.isFile() && (expectedSize === 0 || info.size === expectedSize)) {
      stdout.write(`  已存在且大小一致，跳过：${target}\n  提示：加 --force 可重新下载并覆盖。\n`);
      return { status: 'skipped', target };
    }
    if (info && !info.isFile()) {
      throw new DownloaderError(`目标路径已存在但不是文件：${target}`);
    }
    if (info?.isFile()) {
      // 同名但大小不同：可能是一本不同的教材，自动换一个不冲突的文件名。
      let alternate = null;
      for (let n = 2; n <= 999; n++) {
        const candidate = path.join(outDir, `${baseName} (${n}).pdf`);
        if (!existsSync(candidate)) {
          alternate = candidate;
          break;
        }
        try {
          const candidateInfo = statSync(candidate);
          if (candidateInfo.isFile() && (expectedSize === 0 || candidateInfo.size === expectedSize)) {
            stdout.write(`  已存在且大小一致，跳过：${candidate}\n  提示：加 --force 可重新下载并覆盖。\n`);
            return { status: 'skipped', target: candidate };
          }
        } catch {
          // 继续尝试下一个名字。
        }
      }
      if (!alternate) throw new DownloaderError(`无法为《${summary.title}》生成不重复的文件名。`);
      target = alternate;
    }
  }

  await fsp.mkdir(path.dirname(target), { recursive: true });
  if (!options.quiet) stdout.write(`\n  保存到：${target}\n`);
  await downloadWithFallback(urls, target, {
    fetchImpl,
    stdout,
    quiet: options.quiet,
    force: options.force,
    expectedSize,
  });
  return { status: 'downloaded', target };
}

/**
 * CLI 主入口。导出是为了方便测试，也可以作为模块调用。
 */
export async function main(argv = process.argv.slice(2), deps = {}) {
  const fetchImpl = deps.fetchImpl || fetch;
  const stdout = deps.stdout || process.stdout;
  const stderr = deps.stderr || process.stderr;
  const stdin = deps.stdin || process.stdin;
  const cwd = deps.cwd || process.cwd();

  let options;
  try {
    options = parseArgs(argv);
  } catch (error) {
    stderr.write(`错误：${error.message}\n`);
    return 2;
  }

  if (options.help) {
    stdout.write(HELP);
    return 0;
  }
  if (options.version) {
    stdout.write(`教材下载器 v${VERSION}\n`);
    return 0;
  }

  const inputs = options.inputs;
  if (inputs.length === 0) {
    stdout.write(`\n教材下载器 v${VERSION} · 国家中小学智慧教育平台电子教材\n`);
    stdout.write('请粘贴教材页面的链接或 contentId，然后按回车。\n\n');
    const rl = readline.createInterface({ input: stdin, output: stdout });
    try {
      const answer = (await rl.question('链接 > ')).trim();
      if (answer) inputs.push(answer);
    } catch {
      // stdin 被关闭（例如管道里没有输入），按未输入处理。
    } finally {
      rl.close();
    }
    if (inputs.length === 0) {
      stdout.write('\n未输入链接，已退出。\n');
      return 0;
    }
  }

  if (options.output && inputs.length > 1) {
    stderr.write('错误：--output 一次只能指定一本教材；下载多本时请改用 --dir。\n');
    return 2;
  }

  const outDir = options.dir ? path.resolve(cwd, options.dir) : getDefaultOutDir(deps.homeDir);
  let explicitOut = null;
  if (options.output) {
    // 相对文件名放进保存目录（--dir，或默认的系统下载目录）；绝对路径则按原样使用。
    explicitOut = path.resolve(outDir, options.output);
    if (!/\.pdf$/i.test(explicitOut)) explicitOut += '.pdf';
  }

  const stats = { downloaded: 0, skipped: 0, info: 0, failed: 0 };
  for (let index = 0; index < inputs.length; index++) {
    if (inputs.length > 1) stdout.write(`\n[${index + 1}/${inputs.length}]\n`);
    try {
      const result = await processOne(
        inputs[index],
        {
          outDir,
          explicitOut,
          force: options.force,
          info: options.info,
          quiet: options.quiet,
          mirror: options.mirror,
        },
        fetchImpl,
        stdout,
      );
      stats[result.status]++;
    } catch (error) {
      stats.failed++;
      stderr.write(`\n错误：${error?.message || String(error)}\n`);
    }
  }

  if (inputs.length > 1) {
    const parts = [];
    if (stats.downloaded) parts.push(`下载 ${stats.downloaded} 本`);
    if (stats.skipped) parts.push(`跳过 ${stats.skipped} 本`);
    if (stats.info) parts.push(`查看 ${stats.info} 本`);
    if (stats.failed) parts.push(`失败 ${stats.failed} 本`);
    stdout.write(`\n处理完毕：${parts.join('，')}。\n`);
  }
  return stats.failed > 0 ? 1 : 0;
}

const invokedPath = process.argv[1] ? pathToFileURL(path.resolve(process.argv[1])).href : '';
if (invokedPath && import.meta.url === invokedPath) {
  main()
    .then((code) => {
      process.exitCode = code;
    })
    .catch((error) => {
      process.stderr.write(`错误：${error?.stack || error}\n`);
      process.exitCode = 1;
    });
}
